import Foundation
import AVFoundation
import Accelerate
import ObjectiveC

public enum AudioBufferMemoryMode: String, CaseIterable, Codable, Sendable {
    case automatic = "Automatic"
    case compact16Bit = "Compact (16-bit)"
    case full32BitFloat = "Full (32-bit Float)"

    public static let menuOrder: [AudioBufferMemoryMode] = [.automatic, .full32BitFloat, .compact16Bit]

    public var displayName: String {
        switch self {
        case .automatic:
            return "Automatic"
        case .full32BitFloat:
            return "Full"
        case .compact16Bit:
            return "Compact"
        }
    }

    /// 18 GiB threshold so 8 GB and 16 GB Macs use Compact 16-bit automatically,
    /// while 24 GB / 32 GB+ Macs stay on Full 32-bit Float.
    public static let defaultAutoCompactThresholdBytes: UInt64 = 18 * 1_073_741_824

    public func shouldUseCompactInt16(physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Bool {
        switch self {
        case .automatic:
            return physicalMemoryBytes <= Self.defaultAutoCompactThresholdBytes
        case .compact16Bit:
            return true
        case .full32BitFloat:
            return false
        }
    }

    public func resolvedSummary(physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory) -> String {
        let gb = max(1, Int((Double(physicalMemoryBytes) / 1_073_741_824.0).rounded()))
        switch self {
        case .automatic:
            if shouldUseCompactInt16(physicalMemoryBytes: physicalMemoryBytes) {
                return "Auto: Compact 16-bit (\(gb) GB RAM)"
            } else {
                return "Auto: 32-bit Float (\(gb) GB RAM)"
            }
        case .compact16Bit:
            return "Compact 16-bit (~50% less RAM)"
        case .full32BitFloat:
            return "Full 32-bit Float"
        }
    }
}

public enum CompactPCMBuffer {
    private nonisolated(unsafe) static var peakScaleKey: UInt8 = 0

    public static func isCompactInt16(_ buffer: AVAudioPCMBuffer) -> Bool {
        buffer.format.commonFormat == .pcmFormatInt16 && buffer.int16ChannelData != nil
    }

    public static func peakScale(for buffer: AVAudioPCMBuffer) -> Float {
        guard isCompactInt16(buffer) else { return 1.0 }
        if let num = objc_getAssociatedObject(buffer, &peakScaleKey) as? NSNumber {
            let v = num.floatValue
            return v > 0 ? v : 1.0
        }
        return 1.0
    }

    public static func byteSize(of buffer: AVAudioPCMBuffer) -> Int64 {
        let bytesPerSample: Int64 = isCompactInt16(buffer) ? 2 : Int64(MemoryLayout<Float>.size)
        return Int64(buffer.frameLength) * Int64(max(1, buffer.format.channelCount)) * bytesPerSample
    }

    public static func compressToCompactInt16(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        if source.frameLength <= 100 || isCompactInt16(source) {
            return source
        }
        guard let srcChannels = source.floatChannelData else {
            return source
        }

        let frameCount = Int(source.frameLength)
        let chCount = Int(source.format.channelCount)
        guard chCount > 0, frameCount > 0 else { return source }

        var maxPeak: Float = 0.0
        for ch in 0..<chCount {
            var chPeak: Float = 0.0
            vDSP_maxmgv(srcChannels[ch], 1, &chPeak, vDSP_Length(frameCount))
            if chPeak > maxPeak {
                maxPeak = chPeak
            }
        }

        let peakScale: Float = (maxPeak > 1e-6) ? (maxPeak / 0.999) : 1.0
        var normGain: Float = (maxPeak > 1e-6) ? (32767.0 * 0.999 / maxPeak) : 0.0

        guard let dstFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: source.format.sampleRate,
            channels: source.format.channelCount,
            interleaved: false
        ),
        let dstBuffer = AVAudioPCMBuffer(pcmFormat: dstFormat, frameCapacity: source.frameLength),
        let dstChannels = dstBuffer.int16ChannelData else {
            return source
        }
        dstBuffer.frameLength = source.frameLength

        let chunkSize = 4096
        var scratch = [Float](repeating: 0.0, count: chunkSize)
        var minVal: Float = -32767.0
        var maxVal: Float = 32767.0

        for ch in 0..<chCount {
            // Reset deterministic PRNG per channel so bit-identical dual-mono channels (L == R)
            // receive identical TPDF dither and preserve AudioPitchRenderer's memcmp == 0 mono fast path.
            var rngState: UInt32 = 0x1234_5678
            @inline(__always)
            func nextUniform() -> Float {
                rngState ^= rngState << 13
                rngState ^= rngState >> 17
                rngState ^= rngState << 5
                return Float(rngState & 0x00FF_FFFF) / 16777216.0
            }

            let src = srcChannels[ch]
            let dst = dstChannels[ch]
            var offset = 0
            while offset < frameCount {
                let count = min(chunkSize, frameCount - offset)
                scratch.withUnsafeMutableBufferPointer { buf in
                    guard let base = buf.baseAddress else { return }
                    vDSP_vsmul(src.advanced(by: offset), 1, &normGain, base, 1, vDSP_Length(count))
                    if maxPeak > 1e-6 {
                        for i in 0..<count {
                            // Light TPDF dither (±1.0 LSB in Int16 domain)
                            base[i] += (nextUniform() - nextUniform()) * 0.5
                        }
                    }
                    vDSP_vclip(base, 1, &minVal, &maxVal, base, 1, vDSP_Length(count))
                    vDSP_vfix16(base, 1, dst.advanced(by: offset), 1, vDSP_Length(count))
                }
                offset += count
            }
        }

        PlaybackFileManager.clearLosslessProvenance(on: dstBuffer)
        objc_setAssociatedObject(
            dstBuffer,
            &peakScaleKey,
            NSNumber(value: peakScale),
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
        return dstBuffer
    }

    public static func expandToFloat32(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        if source.floatChannelData != nil {
            return source
        }
        guard isCompactInt16(source),
              let srcChannels = source.int16ChannelData else {
            return source
        }

        let frameCount = Int(source.frameLength)
        let chCount = Int(source.format.channelCount)
        let scale = peakScale(for: source)
        var gain = scale / 32767.0

        guard let dstFormat = AVAudioFormat(
            standardFormatWithSampleRate: source.format.sampleRate,
            channels: source.format.channelCount
        ),
        let dstBuffer = AVAudioPCMBuffer(pcmFormat: dstFormat, frameCapacity: source.frameLength),
        let dstChannels = dstBuffer.floatChannelData else {
            return source
        }
        dstBuffer.frameLength = source.frameLength

        for ch in 0..<chCount {
            let src = srcChannels[ch]
            let dst = dstChannels[ch]
            vDSP_vflt16(src, 1, dst, 1, vDSP_Length(frameCount))
            vDSP_vsmul(dst, 1, &gain, dst, 1, vDSP_Length(frameCount))
        }
        return dstBuffer
    }
}
