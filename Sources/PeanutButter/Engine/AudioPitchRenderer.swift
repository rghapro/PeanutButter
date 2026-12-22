import Foundation
import AVFoundation
import Accelerate
import CRubberBand

/// Offline High-Speed Audio Pitch Renderer powered by Rubber Band R3 ("Finer" multi-resolution engine).
/// Renders offline with zero real-time AudioUnit CPU overhead during live playback.
public enum AudioPitchRenderer {
    
    private final class ProgressCallbackBox {
        let handler: (Double) -> Bool
        var wasCancelled: Bool = false

        init(_ handler: @escaping (Double) -> Bool) {
            self.handler = handler
        }
    }

    /// Pre-renders an audio buffer pitch-shifted by integer semitones (-12 to +12) and/or time-stretched by `tempoScale` (`targetBPM / originalBPM`), with optional formant preservation/shift.
    public static func renderPitchShiftedBuffer(
        sourceBuffer: AVAudioPCMBuffer,
        semitones: Int,
        tonalityLimitHz: Double = 8000.0,
        formantSemitones: Double = 0.0,
        compensateFormants: Bool = false,
        tempoScale: Double = 1.0,
        onProgressAndShouldContinue: ((Double) -> Bool)? = nil
    ) throws -> AVAudioPCMBuffer {
        try renderPitchShiftedBuffer(
            sourceBuffer: sourceBuffer,
            semitones: Double(semitones),
            tonalityLimitHz: tonalityLimitHz,
            formantSemitones: formantSemitones,
            compensateFormants: compensateFormants,
            tempoScale: tempoScale,
            onProgressAndShouldContinue: onProgressAndShouldContinue
        )
    }
    
    /// Pre-renders an audio buffer pitch-shifted by arbitrary semitones and/or time-stretched by `tempoScale` (`targetBPM / originalBPM`), with optional formant preservation/shift.
    public static func renderPitchShiftedBuffer(
        sourceBuffer: AVAudioPCMBuffer,
        semitones: Double,
        tonalityLimitHz: Double = 8000.0,
        formantSemitones: Double = 0.0,
        compensateFormants: Bool = false,
        tempoScale: Double = 1.0,
        onProgressAndShouldContinue: ((Double) -> Bool)? = nil
    ) throws -> AVAudioPCMBuffer {
        let safeTempoScale = (tempoScale.isFinite && tempoScale > 0.0) ? max(0.1, min(4.0, tempoScale)) : 1.0
        guard abs(semitones) > 1e-6 || abs(formantSemitones) > 1e-6 || abs(safeTempoScale - 1.0) > 1e-6 else {
            if let cb = onProgressAndShouldContinue, !cb(1.0) {
                throw CancellationError()
            }
            return sourceBuffer
        }
        
        let totalFrames = Int(sourceBuffer.frameLength)
        guard totalFrames > 0 else { return sourceBuffer }
        
        // Ensure standard non-interleaved Float32 PCM format before passing channel pointers to C++
        let expandedSource = CompactPCMBuffer.expandToFloat32(sourceBuffer)
        let workingBuffer: AVAudioPCMBuffer
        if expandedSource.format.commonFormat == .pcmFormatFloat32 && !expandedSource.format.isInterleaved,
           expandedSource.floatChannelData != nil {
            workingBuffer = expandedSource
        } else {
            guard let targetFormat = AVAudioFormat(
                standardFormatWithSampleRate: expandedSource.format.sampleRate,
                channels: expandedSource.format.channelCount
            ),
                  let converter = AVAudioConverter(from: expandedSource.format, to: targetFormat),
                  let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: expandedSource.frameLength) else {
                throw NSError(
                    domain: "PlaybackPitch",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Unsupported PCM format for pitch transposition"]
                )
            }
            var convError: NSError?
            var consumed = false
            converter.convert(to: converted, error: &convError) { _, outStatus in
                if consumed {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return sourceBuffer
            }
            if let convError = convError {
                throw convError
            }
            workingBuffer = converted
        }
        
        let format = workingBuffer.format
        let channels = Int(format.channelCount)
        let frameCount = Int(workingBuffer.frameLength)
        guard channels > 0, frameCount > 0, let srcChannelData = workingBuffer.floatChannelData else {
            return sourceBuffer
        }
        
        let outputFrameCount = abs(safeTempoScale - 1.0) > 1e-6
            ? max(1, Int((Double(frameCount) / safeTempoScale).rounded()))
            : frameCount
        
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(outputFrameCount)),
              let dstChannelData = outputBuffer.floatChannelData else {
            throw NSError(
                domain: "PlaybackPitch",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to allocate output buffer"]
            )
        }
        outputBuffer.frameLength = AVAudioFrameCount(outputFrameCount)
        for ch in 0..<channels {
            memset(dstChannelData[ch], 0, outputFrameCount * MemoryLayout<Float>.size)
        }

        // Lossless silence trimming (-100 dB threshold + 0.25s lead / 0.50s trail safety padding)
        let silenceThreshold: Float = 1e-5
        let blockSize = 512
        let blockCount = (frameCount + blockSize - 1) / blockSize

        func blockExceedsThreshold(_ blockIdx: Int) -> Bool {
            let start = blockIdx * blockSize
            let count = min(blockSize, frameCount - start)
            guard count > 0 else { return false }
            for ch in 0..<channels {
                var peak: Float = 0.0
                vDSP_maxmgv(srcChannelData[ch].advanced(by: start), 1, &peak, vDSP_Length(count))
                if peak > silenceThreshold {
                    return true
                }
            }
            return false
        }

        var firstActiveBlock: Int? = nil
        for b in 0..<blockCount {
            if blockExceedsThreshold(b) {
                firstActiveBlock = b
                break
            }
        }
        guard let firstB = firstActiveBlock else {
            if let cb = onProgressAndShouldContinue, !cb(1.0) {
                throw CancellationError()
            }
            return outputBuffer
        }

        var lastActiveBlock = firstB
        for b in stride(from: blockCount - 1, through: firstB, by: -1) {
            if blockExceedsThreshold(b) {
                lastActiveBlock = b
                break
            }
        }

        let leadPad = Int(0.25 * format.sampleRate)
        let trailPad = Int(0.50 * format.sampleRate)
        let activeStart = max(0, firstB * blockSize - leadPad)
        let activeEnd = min(frameCount, (lastActiveBlock + 1) * blockSize + trailPad)
        let activeInFrames = max(1, activeEnd - activeStart)

        let outStart = min(outputFrameCount - 1, max(0, Int((Double(activeStart) / safeTempoScale).rounded())))
        let outEnd = min(outputFrameCount, max(outStart + 1, Int((Double(activeEnd) / safeTempoScale).rounded())))
        let activeOutFrames = outEnd - outStart

        // Mono stem fast path: when L == R, process 1 channel in Rubber Band R3 and mirror to R
        let isMono = (channels == 2) && memcmp(
            srcChannelData[0].advanced(by: activeStart),
            srcChannelData[1].advanced(by: activeStart),
            activeInFrames * MemoryLayout<Float>.size
        ) == 0
        let processChannels = isMono ? 1 : channels

        var inputPtrs = [UnsafePointer<Float>?](repeating: nil, count: processChannels)
        var outputPtrs = [UnsafeMutablePointer<Float>?](repeating: nil, count: processChannels)
        for ch in 0..<processChannels {
            inputPtrs[ch] = UnsafePointer(srcChannelData[ch].advanced(by: activeStart))
            outputPtrs[ch] = dstChannelData[ch].advanced(by: outStart)
        }
        
        let progressBox = onProgressAndShouldContinue.map(ProgressCallbackBox.init)
        let success: Bool
        if let box = progressBox {
            let trampoline: rubberband_progress_fn = { context, completed, total in
                guard let context = context else { return true }
                let cbBox = Unmanaged<ProgressCallbackBox>.fromOpaque(context).takeUnretainedValue()
                let frac = total > 0 ? min(1.0, max(0.0, Double(completed) / Double(total))) : 1.0
                if !cbBox.handler(frac) {
                    cbBox.wasCancelled = true
                    return false
                }
                return true
            }
            success = withExtendedLifetime(box) {
                let rawCtx = Unmanaged.passUnretained(box).toOpaque()
                return inputPtrs.withUnsafeBufferPointer { inBuf in
                    outputPtrs.withUnsafeMutableBufferPointer { outBuf in
                        rubberband_r3_process_exact_with_progress(
                            inBuf.baseAddress,
                            activeInFrames,
                            outBuf.baseAddress,
                            activeOutFrames,
                            Int32(processChannels),
                            format.sampleRate,
                            semitones,
                            formantSemitones,
                            compensateFormants,
                            trampoline,
                            rawCtx
                        )
                    }
                }
            }
        } else {
            success = inputPtrs.withUnsafeBufferPointer { inBuf in
                outputPtrs.withUnsafeMutableBufferPointer { outBuf in
                    rubberband_r3_process_exact(
                        inBuf.baseAddress,
                        activeInFrames,
                        outBuf.baseAddress,
                        activeOutFrames,
                        Int32(processChannels),
                        format.sampleRate,
                        semitones,
                        formantSemitones,
                        compensateFormants
                    )
                }
            }
        }

        if progressBox?.wasCancelled == true {
            throw CancellationError()
        }

        if success && isMono {
            memcpy(
                dstChannelData[1].advanced(by: outStart),
                dstChannelData[0].advanced(by: outStart),
                activeOutFrames * MemoryLayout<Float>.size
            )
        }
        
        guard success else {
            throw NSError(
                domain: "PlaybackPitch",
                code: -3,
                userInfo: [NSLocalizedDescriptionKey: "Rubber Band R3 failed to render pitch-shifted buffer"]
            )
        }
        
        return outputBuffer
    }

    /// Renders piecewise pitch-shifted segments across `[startTime, endTime)` in source timeline coordinates,
    /// stitching boundaries with a short 30 ms cosine crossfade so mid-song key changes are click-free.
    public static func renderPiecewisePitchShiftedBuffer(
        sourceBuffer: AVAudioPCMBuffer,
        segments: [(startTime: TimeInterval, endTime: TimeInterval, semitones: Int)],
        tonalityLimitHz: Double = 8000.0,
        compensateFormants: Bool = false,
        tempoScale: Double = 1.0,
        onProgressAndShouldContinue: ((Double) -> Bool)? = nil
    ) throws -> AVAudioPCMBuffer {
        let totalFrames = Int(sourceBuffer.frameLength)
        let sampleRate = sourceBuffer.format.sampleRate
        guard totalFrames > 0, sampleRate > 0, !segments.isEmpty else {
            if let cb = onProgressAndShouldContinue, !cb(1.0) {
                throw CancellationError()
            }
            return sourceBuffer
        }

        if segments.count == 1 {
            return try renderPitchShiftedBuffer(
                sourceBuffer: sourceBuffer,
                semitones: segments[0].semitones,
                tonalityLimitHz: tonalityLimitHz,
                formantSemitones: 0.0,
                compensateFormants: compensateFormants,
                tempoScale: tempoScale,
                onProgressAndShouldContinue: onProgressAndShouldContinue
            )
        }

        // Ensure standard Float32 non-interleaved format
        let expandedSource = CompactPCMBuffer.expandToFloat32(sourceBuffer)
        let workingBuffer: AVAudioPCMBuffer
        if expandedSource.format.commonFormat == .pcmFormatFloat32 && !expandedSource.format.isInterleaved,
           expandedSource.floatChannelData != nil {
            workingBuffer = expandedSource
        } else {
            guard let targetFormat = AVAudioFormat(
                standardFormatWithSampleRate: sampleRate,
                channels: expandedSource.format.channelCount
            ),
                  let converter = AVAudioConverter(from: expandedSource.format, to: targetFormat),
                  let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: expandedSource.frameLength) else {
                throw NSError(
                    domain: "PlaybackPitch",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Unsupported PCM format for piecewise pitch transposition"]
                )
            }
            var convError: NSError?
            var consumed = false
            converter.convert(to: converted, error: &convError) { _, outStatus in
                if consumed {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return sourceBuffer
            }
            if let convError = convError {
                throw convError
            }
            workingBuffer = converted
        }

        let format = workingBuffer.format
        let channels = Int(format.channelCount)
        guard channels > 0, let srcData = workingBuffer.floatChannelData else {
            return sourceBuffer
        }

        let safeTempoScale = (tempoScale.isFinite && tempoScale > 0.0) ? max(0.1, min(4.0, tempoScale)) : 1.0
        let totalOutFrames = abs(safeTempoScale - 1.0) > 1e-6
            ? max(1, Int((Double(totalFrames) / safeTempoScale).rounded()))
            : totalFrames
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(totalOutFrames)),
              let dstData = outputBuffer.floatChannelData else {
            throw NSError(
                domain: "PlaybackPitch",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to allocate piecewise output buffer"]
            )
        }
        outputBuffer.frameLength = AVAudioFrameCount(totalOutFrames)
        for ch in 0..<channels {
            memset(dstData[ch], 0, totalOutFrames * MemoryLayout<Float>.size)
        }

        let overlapMarginIn = min(Int(0.030 * sampleRate), 2048)
        let overlapMarginOut = min(Int((Double(overlapMarginIn) / safeTempoScale).rounded()), 2048)

        let segmentsTotalFrames: Double = {
            var sum = 0
            for (idx, seg) in segments.enumerated() {
                let isFirst = (idx == 0)
                let isLast = (idx == segments.count - 1)
                let nomInStart = max(0, min(totalFrames, Int((seg.startTime * sampleRate).rounded())))
                let nomInEnd = isLast ? totalFrames : max(nomInStart + 1, min(totalFrames, Int((seg.endTime * sampleRate).rounded())))
                let sliceInStart = isFirst ? 0 : max(0, nomInStart - overlapMarginIn)
                let sliceInEnd = isLast ? totalFrames : min(totalFrames, nomInEnd + overlapMarginIn)
                sum += max(1, sliceInEnd - sliceInStart)
            }
            return Double(max(1, sum))
        }()
        var completedSegmentFrames: Double = 0.0

        var prevOutEnd = 0
        for (idx, seg) in segments.enumerated() {
            if let cb = onProgressAndShouldContinue, !cb(completedSegmentFrames / segmentsTotalFrames) {
                throw CancellationError()
            }
            let isFirst = (idx == 0)
            let isLast = (idx == segments.count - 1)

            let nomInStart = max(0, min(totalFrames, Int((seg.startTime * sampleRate).rounded())))
            let nomInEnd = isLast ? totalFrames : max(nomInStart + 1, min(totalFrames, Int((seg.endTime * sampleRate).rounded())))

            let sliceInStart = isFirst ? 0 : max(0, nomInStart - overlapMarginIn)
            let sliceInEnd = isLast ? totalFrames : min(totalFrames, nomInEnd + overlapMarginIn)
            let sliceInLen = max(1, sliceInEnd - sliceInStart)

            guard let sliceBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sliceInLen)),
                  let sliceData = sliceBuf.floatChannelData else { continue }
            sliceBuf.frameLength = AVAudioFrameCount(sliceInLen)
            for ch in 0..<channels {
                memcpy(sliceData[ch], srcData[ch].advanced(by: sliceInStart), sliceInLen * MemoryLayout<Float>.size)
            }

            let baseFrames = completedSegmentFrames
            let segFrames = Double(sliceInLen)
            let segProgress: ((Double) -> Bool)? = onProgressAndShouldContinue.map { parent in
                { frac in
                    let clamped = min(1.0, max(0.0, frac))
                    return parent(min(1.0, (baseFrames + clamped * segFrames) / segmentsTotalFrames))
                }
            }

            let renderedSlice: AVAudioPCMBuffer
            if seg.semitones == 0 && abs(safeTempoScale - 1.0) <= 1e-6 {
                renderedSlice = sliceBuf
                if let cb = segProgress, !cb(1.0) {
                    throw CancellationError()
                }
            } else {
                renderedSlice = try renderPitchShiftedBuffer(
                    sourceBuffer: sliceBuf,
                    semitones: seg.semitones,
                    tonalityLimitHz: tonalityLimitHz,
                    formantSemitones: 0.0,
                    compensateFormants: compensateFormants && seg.semitones != 0,
                    tempoScale: safeTempoScale,
                    onProgressAndShouldContinue: segProgress
                )
            }
            completedSegmentFrames += segFrames

            guard let renData = renderedSlice.floatChannelData else { continue }
            let renLen = Int(renderedSlice.frameLength)
            let outWriteStart = isFirst ? 0 : max(0, prevOutEnd - overlapMarginOut)
            let actualCrossfade = isFirst ? 0 : max(0, min(prevOutEnd - outWriteStart, renLen))
            let nomOutEnd = isLast
                ? totalOutFrames
                : max(outWriteStart + actualCrossfade, min(totalOutFrames, Int((seg.endTime * sampleRate / safeTempoScale).rounded()) + overlapMarginOut))
            let maxCopy = min(renLen, totalOutFrames - outWriteStart)

            let crossfadeCount = (actualCrossfade > 1) ? min(actualCrossfade, maxCopy) : 0
            if crossfadeCount > 0 {
                var fadeInWeights = [Float](repeating: 0.0, count: crossfadeCount)
                var fadeOutWeights = [Float](repeating: 0.0, count: crossfadeCount)
                let invDenom = Float.pi / Float(actualCrossfade - 1)
                for i in 0..<crossfadeCount {
                    let fadeIn = 0.5 * (1.0 - cos(Float(i) * invDenom))
                    fadeInWeights[i] = fadeIn
                    fadeOutWeights[i] = 1.0 - fadeIn
                }
                var fadedOld = [Float](repeating: 0.0, count: crossfadeCount)
                var fadedNew = [Float](repeating: 0.0, count: crossfadeCount)
                for ch in 0..<channels {
                    let dstPtr = dstData[ch].advanced(by: outWriteStart)
                    let srcPtr = renData[ch]
                    vDSP_vmul(dstPtr, 1, fadeOutWeights, 1, &fadedOld, 1, vDSP_Length(crossfadeCount))
                    vDSP_vmul(srcPtr, 1, fadeInWeights, 1, &fadedNew, 1, vDSP_Length(crossfadeCount))
                    vDSP_vadd(fadedOld, 1, fadedNew, 1, dstPtr, 1, vDSP_Length(crossfadeCount))
                }
            }
            let tailCount = maxCopy - crossfadeCount
            if tailCount > 0 {
                let byteCount = tailCount * MemoryLayout<Float>.size
                for ch in 0..<channels {
                    memcpy(
                        dstData[ch].advanced(by: outWriteStart + crossfadeCount),
                        renData[ch].advanced(by: crossfadeCount),
                        byteCount
                    )
                }
            }
            prevOutEnd = min(totalOutFrames, min(outWriteStart + maxCopy, nomOutEnd))
        }

        return outputBuffer
    }
}
