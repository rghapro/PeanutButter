import Testing
import Foundation
import AVFoundation
@testable import PeanutButter

@Suite("Compact PCM Buffer & RAM Storage", .serialized)
struct CompactPCMBufferTests {

    private func makeTestFloatBuffer(
        amplitude: Float,
        frequency: Float = 440.0,
        frameCount: AVAudioFrameCount = 2048,
        sampleRate: Double = 48_000.0
    ) throws -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let buf = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buf.frameLength = frameCount
        let ch0 = try #require(buf.floatChannelData?[0])
        let ch1 = try #require(buf.floatChannelData?[1])
        let inc = 2.0 * Float.pi * frequency / Float(sampleRate)
        for i in 0..<Int(frameCount) {
            ch0[i] = amplitude * sin(inc * Float(i))
            ch1[i] = amplitude * cos(inc * Float(i))
        }
        return buf
    }

    @Test
    func memoryModeAutoSelectsByPhysicalRAM() {
        let gib: UInt64 = 1_073_741_824

        #expect(AudioBufferMemoryMode.automatic.shouldUseCompactInt16(physicalMemoryBytes: 8 * gib) == true)
        #expect(AudioBufferMemoryMode.automatic.shouldUseCompactInt16(physicalMemoryBytes: 16 * gib) == true)
        #expect(AudioBufferMemoryMode.automatic.shouldUseCompactInt16(physicalMemoryBytes: 24 * gib) == false)
        #expect(AudioBufferMemoryMode.automatic.shouldUseCompactInt16(physicalMemoryBytes: 32 * gib) == false)
        #expect(AudioBufferMemoryMode.automatic.shouldUseCompactInt16(physicalMemoryBytes: 64 * gib) == false)

        #expect(AudioBufferMemoryMode.compact16Bit.shouldUseCompactInt16(physicalMemoryBytes: 64 * gib) == true)
        #expect(AudioBufferMemoryMode.full32BitFloat.shouldUseCompactInt16(physicalMemoryBytes: 8 * gib) == false)
    }

    @Test
    func compactInt16HalvesByteSizeAndPreservesHotAndQuietStemsAccurately() throws {
        // Hot stem (> 0 dBFS, peak 1.5) and quiet stem (-34 dBFS, peak 0.02)
        for amp in [Float(1.5), Float(0.02)] {
            let src = try makeTestFloatBuffer(amplitude: amp, frameCount: 4096)
            let compact = CompactPCMBuffer.compressToCompactInt16(src)

            #expect(CompactPCMBuffer.isCompactInt16(compact))
            #expect(CompactPCMBuffer.byteSize(of: compact) == CompactPCMBuffer.byteSize(of: src) / 2)

            let expanded = CompactPCMBuffer.expandToFloat32(compact)
            let src0 = try #require(src.floatChannelData?[0])
            let exp0 = try #require(expanded.floatChannelData?[0])
            let src1 = try #require(src.floatChannelData?[1])
            let exp1 = try #require(expanded.floatChannelData?[1])

            var maxErr: Float = 0.0
            for i in 0..<Int(src.frameLength) {
                maxErr = max(maxErr, abs(src0[i] - exp0[i]), abs(src1[i] - exp1[i]))
            }
            let tolerance: Float = amp * 0.002 + 1e-5
            #expect(maxErr < tolerance)
        }
    }

    @Test
    func realTimeMixEngineStateRendersCompactInt16IdenticallyToFloat32() throws {
        let frames: AVAudioFrameCount = 512
        let src = try makeTestFloatBuffer(amplitude: 0.75, frameCount: frames)
        let compact = CompactPCMBuffer.compressToCompactInt16(src)

        let outFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000.0, channels: 2)!
        let outFloatBuf = try #require(AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: frames))
        let outInt16Buf = try #require(AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: frames))
        outFloatBuf.frameLength = frames
        outInt16Buf.frameLength = frames

        let trackId = UUID()
        let slice = RenderTimelineSlice(timelineStartFrame: 0, timelineEndFrame: Int64(frames), sourceStartFrame: 0)

        // 1. Render Float32 path
        let stateFloat = RealTimeMixEngineState()
        let fData = try #require(src.floatChannelData)
        stateFloat.configure(
            sampleRate: 48_000.0,
            totalDuration: 1.0,
            slices: [slice],
            tracks: [
                RenderTrackEntry(
                    trackId: trackId,
                    leftPtr: UnsafePointer(fData[0]),
                    rightPtr: UnsafePointer(fData[1]),
                    frameLength: Int64(frames),
                    gainL: 0.8,
                    gainR: 0.6,
                    isClickOrGuide: false,
                    isTimelineAligned: false,
                    outChannelL: 0,
                    outChannelR: 1
                )
            ],
            retainedBuffers: [src],
            loopActive: false,
            loopIsSingle: false,
            loopStart: 0.0,
            loopEnd: 0.0,
            masterGain: 1.0,
            singleLoopRemaining: 0
        )
        stateFloat.setPlayhead(seconds: 0.0)
        stateFloat.setPlaying(true)
        var isSilenceFloat: ObjCBool = false
        let statusFloat = stateFloat.render(isSilence: &isSilenceFloat, frameCount: Int(frames), audioBufferList: outFloatBuf.mutableAudioBufferList)
        #expect(statusFloat == noErr)

        // 2. Render Compact Int16 path
        let stateInt16 = RealTimeMixEngineState()
        let iData = try #require(compact.int16ChannelData)
        stateInt16.configure(
            sampleRate: 48_000.0,
            totalDuration: 1.0,
            slices: [slice],
            tracks: [
                RenderTrackEntry(
                    trackId: trackId,
                    leftPtr: RealTimeMixEngineState.emptyFloatPtr,
                    rightPtr: RealTimeMixEngineState.emptyFloatPtr,
                    leftInt16Ptr: UnsafePointer(iData[0]),
                    rightInt16Ptr: UnsafePointer(iData[1]),
                    int16Scale: CompactPCMBuffer.peakScale(for: compact) / 32767.0,
                    frameLength: Int64(frames),
                    gainL: 0.8,
                    gainR: 0.6,
                    isClickOrGuide: false,
                    isTimelineAligned: false,
                    outChannelL: 0,
                    outChannelR: 1
                )
            ],
            retainedBuffers: [compact],
            loopActive: false,
            loopIsSingle: false,
            loopStart: 0.0,
            loopEnd: 0.0,
            masterGain: 1.0,
            singleLoopRemaining: 0
        )
        stateInt16.setPlayhead(seconds: 0.0)
        stateInt16.setPlaying(true)
        var isSilenceInt16: ObjCBool = false
        let statusInt16 = stateInt16.render(isSilence: &isSilenceInt16, frameCount: Int(frames), audioBufferList: outInt16Buf.mutableAudioBufferList)
        #expect(statusInt16 == noErr)

        let outF0 = try #require(outFloatBuf.floatChannelData?[0])
        let outI0 = try #require(outInt16Buf.floatChannelData?[0])
        let outF1 = try #require(outFloatBuf.floatChannelData?[1])
        let outI1 = try #require(outInt16Buf.floatChannelData?[1])

        var maxDiff: Float = 0.0
        for i in 0..<Int(frames) {
            maxDiff = max(maxDiff, abs(outF0[i] - outI0[i]), abs(outF1[i] - outI1[i]))
        }
        #expect(maxDiff < 1e-3)
    }

    @Test
    func extractPeaksWorksOnCompactInt16Buffers() throws {
        let src = try makeTestFloatBuffer(amplitude: 0.6, frameCount: 4000)
        let compact = CompactPCMBuffer.compressToCompactInt16(src)

        let floatPeaks = PlaybackFileManager.extractPeaks(from: src, samplesCount: 100)
        let int16Peaks = PlaybackFileManager.extractPeaks(from: compact, samplesCount: 100)

        #expect(floatPeaks.count == 100)
        #expect(int16Peaks.count == 100)
        var maxDiff: Float = 0.0
        for i in 0..<100 {
            maxDiff = max(maxDiff, abs(floatPeaks[i] - int16Peaks[i]))
        }
        #expect(maxDiff < 2e-3)
    }

    @Test
    func writeWAVBufferAndWritePCMBufferHandleCompactInt16Buffers() throws {
        let src = try makeTestFloatBuffer(amplitude: 0.5, frameCount: 1024)
        let compact = CompactPCMBuffer.compressToCompactInt16(src)
        #expect(compact.format.commonFormat == .pcmFormatInt16)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CompactPCMWriteTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let wavURL = tempDir.appendingPathComponent("test_24bit.wav")
        let pcmURL = tempDir.appendingPathComponent("test_16bit.wav")

        try PlaybackFileManager.shared.writeWAVBuffer(compact, to: wavURL)
        try PlaybackFileManager.shared.writePCMBuffer(compact, to: pcmURL)

        let readWav = try PlaybackFileManager.shared.readPCMBuffer(from: wavURL)
        let readPcm = try PlaybackFileManager.shared.readPCMBuffer(from: pcmURL)

        #expect(readWav.frameLength == 1024)
        #expect(readPcm.frameLength == 1024)

        let srcCh0 = try #require(src.floatChannelData?[0])
        let wavCh0 = try #require(readWav.floatChannelData?[0])
        let pcmCh0 = try #require(readPcm.floatChannelData?[0])

        var maxWavDiff: Float = 0.0
        var maxPcmDiff: Float = 0.0
        for i in 0..<1024 {
            maxWavDiff = max(maxWavDiff, abs(srcCh0[i] - wavCh0[i]))
            maxPcmDiff = max(maxPcmDiff, abs(srcCh0[i] - pcmCh0[i]))
        }
        #expect(maxWavDiff < 1e-3)
        #expect(maxPcmDiff < 1e-3)
    }
}
