import Foundation
import AVFoundation
import Combine
import CoreAudio
import Accelerate
import AppKit
import QuartzCore
import SwiftUI
import os

@MainActor
extension MultitrackAudioEngine {
    func cachedTransformedBuffers(for song: Song) -> [UUID: AVAudioPCMBuffer]? {
        let needsTransform = song.needsAudioTransform
        guard needsTransform,
              let entry = songTransposedBuffersCache[song.id],
              entry.semitones == song.transposeSemitones,
              entry.preserveVocalFormants == song.preserveVocalFormants,
              entry.bpmHundredths == PlaybackFileManager.cacheBPMHundredths(song.bpm),
              entry.keyChangeSignature == song.pitchKeyChangeSignature,
              !entry.buffers.isEmpty,
              entry.buffers.values.allSatisfy({ $0.frameLength > 100 }) else {
            return nil
        }
        return entry.buffers
    }
    
    func shouldRenderTransformedTrack(_ track: StemTrack, for song: Song, tempoShifted: Bool) -> Bool {
        if !Self.isClickOrGuideTrack(track) {
            return true
        }
        guard tempoShifted else { return false }
        let isGenClick = Self.isClickTrack(track) && song.clickSource == .generated
        let isGenGuide = Self.isGuideTrack(track) && song.guideSource == .generated
        return !isGenClick && !isGenGuide
    }
    
    struct SendablePCMBufferRef: @unchecked Sendable {
        let buffer: AVAudioPCMBuffer
        init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    }
    
    /// Helper to identify Click or Guide tracks that should never be pitch-transposed
    public nonisolated static func isClickOrGuideTrack(_ track: StemTrack) -> Bool {
        return track.role == .click || track.role == .guide ||
            track.assignedBusName.lowercased() == "click" || track.assignedBusName.lowercased() == "guide" ||
            track.name.lowercased().contains("click") || track.name.lowercased().contains("guide") ||
            track.name.lowercased().contains("cue") || track.name.lowercased().contains("metronome") ||
            track.name.lowercased().contains("tick") || track.name.lowercased().contains("count")
    }

    /// Helper to identify Vocal / BGV / Choir tracks eligible for vocal formant preservation
    public nonisolated static func isVocalTrack(_ track: StemTrack) -> Bool {
        guard !isClickOrGuideTrack(track) else { return false }
        return StemCategory.category(for: track.name, role: track.role) == .vocals ||
            track.assignedBusName.lowercased() == "vocals"
    }
    
    // MARK: - Setlist & Session Management
    
    public func selectSongInSetlist(at index: Int, updateUndoBaseline: Bool = true) {
        guard index >= 0 && index < currentSetlist.songs.count else { return }
        if index == currentSongIndex && currentSetlist.songs[index].id == currentSong.id && !tracks.isEmpty {
            return
        }
        cancelSongAnnouncement()
        if !isArmingAutoLinkDelay {
            cancelPendingAutoLinkDelay()
        }
        
        // Cache current song's waveform image & buffers cleanly (with any automated parameters restored to baseline)
        if !currentSong.title.isEmpty {
            if !currentSong.automationPoints.isEmpty {
                restoreAutomatedParametersToBaseMix(updateAudioMatrix: false)
            }
            if !songEndBaseVolumes.isEmpty {
                for track in tracks {
                    if let baseVol = songEndBaseVolumes[track.id] {
                        track.setLiveVolume(baseVol, forceDisplay: true)
                    }
                }
                songEndBaseVolumes.removeAll()
            }
            resetTrackMeters(tracks)
            songWaveformCache[currentSong.id] = (masterWaveformPeaks, renderedWaveformImage)
            if !tracks.isEmpty {
                var currentBuffers: [(StemTrack, AVAudioPCMBuffer)] = []
                currentBuffers.reserveCapacity(tracks.count)
                for track in tracks {
                    if let buf = pristineMasterBuffers[track.id] ?? channels[track.id]?.buffer {
                        currentBuffers.append((track, buf))
                    }
                }
                songBuffersCache[currentSong.id] = currentBuffers
                recordTrackMetadataBackup(for: currentSong.id, tracks: currentBuffers.map { $0.0 })
                if hasAllRequiredAudioHydrated(in: currentBuffers) {
                    memoryEvictedSongIds.remove(currentSong.id)
                }
            }
        }
        
        currentSongIndex = index
        let song = currentSetlist.songs[index]
        let promotedNextId = (index + 1 < currentSetlist.songs.count) ? currentSetlist.songs[index + 1].id : nil
        activeHydrationQueue?.updatePriority(activeSongId: song.id, nextSongId: promotedNextId)
        remoteServer.broadcastSongHandoverImmediate(
            songIndex: index,
            song: song,
            currentTime: 0.0,
            isPlaying: false
        )
        loadSong(song)
        reprioritizeTransposeCoordinator()
        warmSongAnnouncementsForActiveWindow()
        if updateUndoBaseline && !isApplyingUndoRedo {
            baselineUndoSnapshot = captureCurrentUndoSnapshot()
            lastUndoCommitTime = 0
        }
    }
    
    static func resolvedAutoInfiniteLoopSection(for song: Song) -> SongSection? {
        guard song.autoInfiniteLoop else { return nil }
        return song.sections.first(where: {
            $0.abbreviation == "Cl" ||
            $0.displayAbbreviation == "Cl" ||
            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "click"
        }) ?? (song.sections.count >= 2 ? song.sections[1] : song.sections.first)
    }

    static func defaultGuideLoopState(
        for song: Song,
        nextCue: (section: SongSection, targetTime: TimeInterval)? = nil
    ) -> GeneratedGuideLoopState {
        let secVol = Int((song.guideSectionsVolume * 1000.0).rounded())
        let dirVol = Int((song.guideDirectionsVolume * 1000.0).rounded())
        let fbVol = Int((song.guideFallbackVolume * 1000.0).rounded())
        if let sec = resolvedAutoInfiniteLoopSection(for: song) {
            return GeneratedGuideLoopState(
                isLoopActive: true,
                loopedSectionId: sec.id,
                loopMode: .infinite,
                singleLoopRemaining: 0,
                queuedNextSectionId: nil,
                nextSongCueSectionId: nextCue?.section.id,
                nextSongCueSectionName: nextCue?.section.name,
                nextSongCueIncludeNumber: nextCue?.section.includeNumberInGuide,
                nextSongCuePlayGuide: nextCue?.section.playSectionGuideCue ?? false,
                nextSongCuePlayCountIn: nextCue?.section.playSectionCountIn ?? false,
                nextSongCueTargetTimeMs: nextCue.map { Int(round($0.targetTime * 1000.0)) } ?? -1,
                sectionsVolPermille: secVol,
                sectionsEnabled: song.guideSectionsEnabled,
                directionsVolPermille: dirVol,
                directionsEnabled: song.guideDirectionsEnabled,
                fallbackVolPermille: fbVol,
                fallbackEnabled: song.guideFallbackEnabled,
                soloedSubChannels: []
            )
        }
        return GeneratedGuideLoopState(
            isLoopActive: false,
            loopedSectionId: nil,
            loopMode: .none,
            singleLoopRemaining: 0,
            queuedNextSectionId: nil,
            nextSongCueSectionId: nextCue?.section.id,
            nextSongCueSectionName: nextCue?.section.name,
            nextSongCueIncludeNumber: nextCue?.section.includeNumberInGuide,
            nextSongCuePlayGuide: nextCue?.section.playSectionGuideCue ?? false,
            nextSongCuePlayCountIn: nextCue?.section.playSectionCountIn ?? false,
            nextSongCueTargetTimeMs: nextCue.map { Int(round($0.targetTime * 1000.0)) } ?? -1,
            sectionsVolPermille: secVol,
            sectionsEnabled: song.guideSectionsEnabled,
            directionsVolPermille: dirVol,
            directionsEnabled: song.guideDirectionsEnabled,
            fallbackVolPermille: fbVol,
            fallbackEnabled: song.guideFallbackEnabled,
            soloedSubChannels: []
        )
    }

    func expectedDefaultGuideLoopState(forSongAt index: Int, song: Song, duration: TimeInterval? = nil) -> GeneratedGuideLoopState {
        let resolvedDur = duration ?? songDurationForGuide(for: song)
        let nextCue = resolvedNextSongSectionCue(forSongAt: index, song: song, duration: resolvedDur)
        return Self.defaultGuideLoopState(for: song, nextCue: nextCue)
    }

    func currentLiveGuideLoopState() -> GeneratedGuideLoopState {
        let dur = songDurationForGuide(for: currentSong)
        let nextCue = resolvedNextSongSectionCue(forSongAt: currentSongIndex, song: currentSong, duration: dur)
        return GeneratedGuideLoopState(
            isLoopActive: isLoopActive,
            loopedSectionId: isLoopActive ? loopedSection?.id : nil,
            loopMode: isLoopActive ? loopMode : .none,
            singleLoopRemaining: (isLoopActive && loopMode == .single) ? singleLoopRemaining : 0,
            queuedNextSectionId: queuedNextSection?.id,
            nextSongCueSectionId: nextCue?.section.id,
            nextSongCueSectionName: nextCue?.section.name,
            nextSongCueIncludeNumber: nextCue?.section.includeNumberInGuide,
            nextSongCuePlayGuide: nextCue?.section.playSectionGuideCue ?? false,
            nextSongCuePlayCountIn: nextCue?.section.playSectionCountIn ?? false,
            nextSongCueTargetTimeMs: nextCue.map { Int(round($0.targetTime * 1000.0)) } ?? -1,
            sectionsVolPermille: Int((currentSong.guideSectionsVolume * 1000.0).rounded()),
            sectionsEnabled: currentSong.guideSectionsEnabled,
            directionsVolPermille: Int((currentSong.guideDirectionsVolume * 1000.0).rounded()),
            directionsEnabled: currentSong.guideDirectionsEnabled,
            fallbackVolPermille: Int((currentSong.guideFallbackVolume * 1000.0).rounded()),
            fallbackEnabled: currentSong.guideFallbackEnabled,
            soloedSubChannels: guideSoloedSubChannels
        )
    }

    func applyAutoInfiniteLoopIfNeeded(for song: Song) {
        guard let sec = Self.resolvedAutoInfiniteLoopSection(for: song) else { return }
        isLoopActive = true
        loopMode = .infinite
        loopedSection = sec
        singleLoopRemaining = 0
    }

    public func loadSong(_ song: Song) {
        songSwitchGeneration &+= 1
        clickRegenerationGeneration &+= 1
        guideRegenerationGeneration &+= 1
        let activeGeneration = songSwitchGeneration
        activeSongHydrationTask?.cancel()
        activeSongHydrationTask = nil
        hydratingSongIds.removeAll()
        pendingPlayAfterHydration = false
        pendingPlaySectionAfterHydration = nil
        pendingPlaySkipAnnouncement = false

        if !currentSong.title.isEmpty && currentSong.id != song.id {
            if !currentSong.automationPoints.isEmpty {
                restoreAutomatedParametersToBaseMix(updateAudioMatrix: false)
            }
            if isEditMIDICuesMode && dirtyMIDICuesSongIds.contains(currentSong.id) {
                autoSaveDirtyMIDICuesToLibraryIfNeeded(forSong: currentSong)
            }
        }
        stop()
        isEditingTempoCurve = false
        guideSoloedSubChannels.removeAll()
        resetGuideSubChannelMeters()
        manualPadPackId = nil
        activeManualFade = nil
        isFadedOut = false
        isFadeActive = false
        currentFadeGain = 1.0
        preFadeVolumes.removeAll()
        songEndBaseVolumes.removeAll()
        isLoopActive = false
        loopMode = .none
        loopedSection = nil
        
        currentSong = song
        for i in 0..<currentSong.sections.count {
            currentSong.sections[i].abbreviation = SongSection.abbreviation(for: currentSong.sections[i].name)
        }
        for i in 0..<currentSong.defaultSections.count {
            currentSong.defaultSections[i].abbreviation = SongSection.abbreviation(for: currentSong.defaultSections[i].name)
        }
        if currentSong.defaultSections.isEmpty {
            currentSong.defaultSections = currentSong.sections
        }
        applyAutoInfiniteLoopIfNeeded(for: currentSong)
        
        // Immediately reset transport clock and display clock to the new song's initial state
        transportPosition = TransportPosition(currentTime: 0.0, totalDuration: 0.0, currentBPM: currentSong.bpm)
        transportClock.position = transportPosition
        transportDisplayClock.update(with: transportPosition)
        
        let canonicalFormat = getCanonicalProcessingFormat()
        let hydrationNeed = songNeedsBufferHydration(song)
        let needsAsyncHydration = hydrationNeed.needsPristine || hydrationNeed.needsTransposedDisk
        var loadedItems: [(StemTrack, AVAudioPCMBuffer)] = []
        
        // Check if we have cached stems (or evicted metadata stubs) in memory for this song
        var needsAsyncSampleRateResample = false
        let loadedFromCache = (songBuffersCache[song.id]?.isEmpty == false)
        if let cached = songBuffersCache[song.id], !cached.isEmpty {
            loadedItems.reserveCapacity(cached.count)
            for (track, buf) in cached {
                if buf.frameLength > 100 && abs(buf.format.sampleRate - canonicalFormat.sampleRate) >= 1.0 {
                    needsAsyncSampleRateResample = true
                    loadedItems.append((track, buf))
                } else if buf.frameLength > 1 && buf.format.channelCount != canonicalFormat.channelCount {
                    loadedItems.append((track, normalizeBufferToCanonical(buffer: buf, targetFormat: canonicalFormat)))
                } else {
                    loadedItems.append((track, buf))
                }
            }
        } else if let backed = songTrackMetadataBackup[song.id], !backed.isEmpty,
                  let stub = makeSilentStub(format: canonicalFormat) {
            loadedItems = backed.map { ($0, stub) }
        }
        
        // Deduplicate synthesized utility tracks if an uploaded Click/Guide track already exists
        if loadedItems.contains(where: { Self.isClickTrack($0.0) && $0.0.fileURL != nil }) {
            loadedItems.removeAll { Self.isClickTrack($0.0) && $0.0.fileURL == nil }
        }
        if loadedItems.contains(where: { Self.isGuideTrack($0.0) && $0.0.fileURL != nil }) {
            loadedItems.removeAll { Self.isGuideTrack($0.0) && $0.0.fileURL == nil }
        }
        
        // Auto-generation & source switching for Click and Guide tracks
        // Guarantees Click and Guide channel strips are ALWAYS included, defaulting to generated if not uploaded
        let nonUtilityWithFiles = loadedItems.filter { !Self.isClickOrGuideTrack($0.0) && $0.0.fileURL != nil }
        let isMetadataPlaceholder: Bool
        if hydrationNeed.needsPristine || downloadingSongProgress[song.id] != nil {
            isMetadataPlaceholder = true
        } else if !nonUtilityWithFiles.isEmpty {
            isMetadataPlaceholder = nonUtilityWithFiles.allSatisfy { $0.1.frameLength <= 1 }
        } else {
            isMetadataPlaceholder = false
        }
        let baseDuration: TimeInterval
        if isMetadataPlaceholder {
            baseDuration = loadedItems.map { $0.0.duration }.max() ?? (song.totalDuration > 0 ? song.totalDuration : 240.0)
        } else {
            baseDuration = loadedItems.map { Double($0.1.frameLength) / $0.1.format.sampleRate }.max() ?? (song.totalDuration > 0 ? song.totalDuration : 240.0)
        }
        let songDur = max(baseDuration, song.sections.map { $0.endTime }.max() ?? 240.0)
        let sampleRate = canonicalFormat.sampleRate > 0 ? canonicalFormat.sampleRate : 44100.0
        let initialFrames: AVAudioFrameCount = isMetadataPlaceholder ? 1 : AVAudioFrameCount(max(1, Int64(round(songDur * sampleRate))))
        
        // 1. Click Track handling
        let clickItemIndex = loadedItems.firstIndex { StemCategory.category(for: $0.0.name, role: $0.0.role) == .click }
        if let idx = clickItemIndex {
            let clickTrack = loadedItems[idx].0
            let uploadedBuf = loadedItems[idx].1
            if uploadedBuf.frameLength > 100 && clickTrack.fileURL != nil && uploadedBuf !== generatedClickBuffers[song.id] && (!loadedFromCache || uploadedClickBuffers[song.id] == nil) {
                uploadedClickBuffers[song.id] = uploadedBuf
            } else if clickTrack.fileURL == nil {
                uploadedClickBuffers[song.id] = nil
            }
            if currentSong.clickSource != .uploaded || (uploadedClickBuffers[song.id]?.frameLength ?? 0) <= 100 {
                let genClick = (currentSong.clickSource == .generated ? generatedClickBuffers[song.id] : nil)
                for cIdx in loadedItems.indices where Self.isClickTrack(loadedItems[cIdx].0) {
                    if cIdx == idx, let genClick = genClick, genClick.frameLength > 1 {
                        loadedItems[cIdx].1 = genClick
                    } else if let silentBuf = makeSilentStub(format: canonicalFormat) {
                        loadedItems[cIdx].1 = silentBuf
                    }
                }
            }
        } else {
            uploadedClickBuffers[song.id] = nil
            if !currentSong.excludesClickAndGuide {
                currentSong.clickSource = .generated
                if currentSongIndex >= 0 && currentSongIndex < currentSetlist.songs.count {
                    currentSetlist.songs[currentSongIndex].clickSource = .generated
                }
                let clickTrack = StemTrack(name: "Click", role: .click, volume: 0.8, routing: .clickOut)
                clickTrack.duration = songDur
                if let silentBuf = AVAudioPCMBuffer(pcmFormat: canonicalFormat, frameCapacity: initialFrames) {
                    silentBuf.frameLength = initialFrames
                    loadedItems.append((clickTrack, silentBuf))
                }
            }
        }
        
        // 2. Guide Track handling
        let guideItemIndex = loadedItems.firstIndex { StemCategory.category(for: $0.0.name, role: $0.0.role) == .guide }
        if let idx = guideItemIndex {
            let guideTrack = loadedItems[idx].0
            let uploadedBuf = loadedItems[idx].1
            if uploadedBuf.frameLength > 100 && guideTrack.fileURL != nil && uploadedBuf !== generatedGuideBuffers[song.id] && (!loadedFromCache || uploadedGuideBuffers[song.id] == nil) {
                uploadedGuideBuffers[song.id] = uploadedBuf
            } else if guideTrack.fileURL == nil {
                uploadedGuideBuffers[song.id] = nil
            }
            if currentSong.guideSource != .uploaded || (uploadedGuideBuffers[song.id]?.frameLength ?? 0) <= 100 {
                let expectedGuideState = currentLiveGuideLoopState()
                let genGuide = (currentSong.guideSource == .generated && generatedGuideLoopStates[song.id] == expectedGuideState)
                    ? generatedGuideBuffers[song.id]
                    : nil
                for gIdx in loadedItems.indices where Self.isGuideTrack(loadedItems[gIdx].0) {
                    if gIdx == idx, let genGuide = genGuide, genGuide.frameLength > 1 {
                        loadedItems[gIdx].1 = genGuide
                    } else if let silentBuf = makeSilentStub(format: canonicalFormat) {
                        loadedItems[gIdx].1 = silentBuf
                    }
                }
            }
        } else {
            uploadedGuideBuffers[song.id] = nil
            if !currentSong.excludesClickAndGuide {
                currentSong.guideSource = .generated
                if currentSongIndex >= 0 && currentSongIndex < currentSetlist.songs.count {
                    currentSetlist.songs[currentSongIndex].guideSource = .generated
                }
                let guideTrack = StemTrack(name: "Guide", role: .guide, volume: 0.8, routing: .guideOut)
                guideTrack.duration = songDur
                if let silentBuf = AVAudioPCMBuffer(pcmFormat: canonicalFormat, frameCapacity: initialFrames) {
                    silentBuf.frameLength = initialFrames
                    loadedItems.append((guideTrack, silentBuf))
                }
            }
        }
        
        // Sort once locally before assigning `@Published var tracks`
        if loadedItems.count > 1 {
            loadedItems.sort { (a, b) -> Bool in
                let ord1 = StemCategory.playbackOrder(for: a.0.name, role: a.0.role)
                let ord2 = StemCategory.playbackOrder(for: b.0.name, role: b.0.role)
                if ord1 != ord2 { return ord1 < ord2 }
                let cat1 = StemCategory.category(for: a.0.name, role: a.0.role)
                let cat2 = StemCategory.category(for: b.0.name, role: b.0.role)
                if cat1 != cat2 { return cat1 < cat2 }
                return a.0.name.localizedStandardCompare(b.0.name) == .orderedAscending
            }
        }
        
        var newTracks: [StemTrack] = []
        newTracks.reserveCapacity(loadedItems.count)
        var newChannels: [UUID: TrackChannel] = [:]
        var newPristine: [UUID: AVAudioPCMBuffer] = [:]
        var maxDur: TimeInterval = 0.0
        
        let cachedTransposed = cachedTransformedBuffers(for: song)
        
        for (track, finalBuffer) in loadedItems {
            track.peakLevelLeft = 0.0
            track.peakLevelRight = 0.0
            track.rawPeakL = 0.0
            track.rawPeakR = 0.0
            track.meter.reset()
            let cat = StemCategory.category(for: track.name, role: track.role)
            if cat == .click { track.role = .click }
            else if cat == .guide { track.role = .guide }
            
            newPristine[track.id] = finalBuffer
            let activeBuf = cachedTransposed?[track.id] ?? finalBuffer
            let trackDuration = (activeBuf.frameLength > 10)
                ? (Double(activeBuf.frameLength) / activeBuf.format.sampleRate)
                : (track.duration > 0 ? track.duration : songDur)
            track.duration = trackDuration
            if trackDuration > maxDur { maxDur = trackDuration }
            
            if !isMetadataPlaceholder && track.waveformPeaks.isEmpty && track.includeInWaveform && finalBuffer.frameLength > 100 {
                track.waveformPeaks = extractWaveformPeaks(from: finalBuffer, samplesCount: 4000)
            }
            
            if isFadersDefault100Enabled && track.volume >= 0.79 && track.volume <= 0.81 {
                track.volume = 1.0
            }
            
            newChannels[track.id] = TrackChannel(track: track, buffer: activeBuf)
            newTracks.append(track)
        }
        
        if !loadedItems.isEmpty {
            songBuffersCache[song.id] = loadedItems
            recordTrackMetadataBackup(for: song.id, tracks: loadedItems.map { $0.0 })
            if !isMetadataPlaceholder && hasAllRequiredAudioHydrated(in: loadedItems) {
                memoryEvictedSongIds.remove(song.id)
            }
        }
        
        // Single batched state assignment -> SwiftUI only diffs `MixerRackView` once!
        pristineMasterBuffers = newPristine
        channels = newChannels
        tracks = newTracks
        
        currentSongDuration = !currentSong.sections.isEmpty
            ? (currentSong.sections.map { $0.endTime }.max() ?? maxDur)
            : maxDur
        updateTransportPosition(to: 0.0)
        rebuildPrecomputedBeatGrid()
        rebuildCachedActiveAutomation()
        
        if let cachedWf = songWaveformCache[song.id], !cachedWf.peaks.isEmpty {
            masterWaveformPeaks = cachedWf.peaks
            refreshSoloWaveformIfNeeded(forceRecompute: true, triggerArrangementUpdate: false)
            updateArrangementWaveform()
        } else {
            recalculateAggregateWaveform(samplesCount: 4000)
        }
        
        updateSMPTEState(persistDevicePreset: false)
        updateMatrix(persistBusRouting: false)
        if isLoopActive {
            syncMixState()
        }
        captureBaseMixSnapshot()
        // When the pad is already playing and tracks are paused/stopped, keep the original pad key & type
        // until the next song actually fires (via play/jumpToSection/handover).
        if !isArmingAutoLinkDelay && !isHoldingContinuePadKey && !(padPlayer.isPlaying && playbackState != .playing) {
            syncActivePadToCurrentSongIfNeeded()
        }
        if !isMetadataPlaceholder {
            if !currentSong.excludesClickAndGuide && currentSong.clickSource == .generated {
                if let cBuf = generatedClickBuffers[song.id], cBuf.frameLength > 1 {
                    applyClickBuffer()
                } else {
                    regenerateClickTrack()
                }
            }
            if !currentSong.excludesClickAndGuide && currentSong.guideSource == .generated {
                let expectedGuideState = currentLiveGuideLoopState()
                if let gBuf = generatedGuideBuffers[song.id],
                   gBuf.frameLength > 1,
                   generatedGuideLoopStates[song.id] == expectedGuideState {
                    applyGuideBuffer()
                } else {
                    regenerateGuideTrack()
                }
            } else if !currentSong.excludesClickAndGuide &&
                      currentSong.guideSource == .uploaded &&
                      uploadedGuideBuffers[song.id] != nil {
                applyGuideBuffer()
            }
            preGenerateRemainingSetlistClickAndGuide()
            if song.needsAudioTransform && !needsAsyncHydration {
                if cachedTransposed == nil {
                    if transposeTasksBySong[song.id] != nil {
                        // Already transposing this song in the background — do not cancel or restart it
                        isTransposing = true
                        transposingSongId = song.id
                        transposeProgress = transposeProgressBySong[song.id] ?? transposeProgress
                    } else {
                        setKeyAndTempo(forSongIndex: currentSongIndex, markChanged: false)
                    }
                } else {
                    isTransposing = !transposeProgressBySong.isEmpty
                    if !isTransposing {
                        transposeProgress = 0.0
                        transposingSongId = nil
                    } else if let activeId = transposeProgressBySong.keys.first {
                        transposingSongId = activeId
                        transposeProgress = transposeProgressBySong[activeId] ?? 0.0
                    }
                }
            }
        }
        if needsAsyncHydration {
            startAsyncHydrationForActiveSong(song, generation: activeGeneration)
        }
        if needsAsyncSampleRateResample {
            renormalizeLoadedBuffersForNewCanonicalFormat(
                targetFormat: canonicalFormat,
                resumePlaybackAt: nil,
                completionBanner: nil
            )
        }
        scheduleSlidingWindowRebalance()
    }
    
    // MARK: - Pre-Rendered Offline Transposition Feature (Excludes Click & Guide)
    
    /// Pre-renders offline pitch-shifted and/or tempo-stretched audio buffers cleanly in a single Rubber Band R3 pass.
    /// Pristine master stems are preserved so any key, vocal formant, or tempo change is rendered from original high-res audio.
    /// Click and guide tracks remain pitch-unshifted; generated click/guide regenerate natively at shifted tempo, while uploaded click/guide time-stretch cleanly.
    public func setTranspose(semitones: Int, forSongIndex targetIndex: Int? = nil) {
        setKeyAndTempo(semitones: semitones, forSongIndex: targetIndex)
    }
    
    public func setTempoShift(bpm: Double, forSongIndex targetIndex: Int? = nil) {
        setKeyAndTempo(tempoBPM: bpm, forSongIndex: targetIndex)
    }
    
    public nonisolated static func isLosslessAudioURL(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "wav" || ext == "wave" || ext == "aif" || ext == "aiff" || ext == "flac" || ext == "caf"
    }

    public nonisolated static func resolveLosslessSourceURL(for track: StemTrack) -> URL? {
        for candidate in [track.sourceFileURL, track.fileURL] {
            if let url = candidate, isLosslessAudioURL(url), FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        if let restored = PlaybackFileManager.shared.lookupLocalLosslessSourceURL(for: track.id),
           isLosslessAudioURL(restored),
           FileManager.default.fileExists(atPath: restored.path) {
            return restored
        }
        return nil
    }

    public func transposeInputSourceLabel(for song: Song, atIndex idx: Int? = nil) -> String {
        if let recorded = lastTransposeSourceBySong[song.id] {
            return recorded
        }
        let targetIdx = idx ?? currentSetlist.songs.firstIndex(where: { $0.id == song.id })
        let songTracks: [StemTrack] = {
            if targetIdx == currentSongIndex && !channels.isEmpty {
                return channels.values.map { $0.track }
            }
            if let cached = songBuffersCache[song.id] {
                return cached.map { $0.track }
            }
            return []
        }()
        let tempoShifted = abs(song.bpm - (song.originalBPM > 0 ? song.originalBPM : song.bpm)) > 0.005
        let eligible = songTracks.filter { shouldRenderTransformedTrack($0, for: song, tempoShifted: tempoShifted) }
        guard !eligible.isEmpty else {
            let hasLosslessURL = song.stemURLs.contains { Self.isLosslessAudioURL($0) && FileManager.default.fileExists(atPath: $0.path) }
            return hasLosslessURL ? "WAV" : "M4A"
        }
        var wavCount = 0
        var m4aCount = 0
        for t in eligible {
            if Self.resolveLosslessSourceURL(for: t) != nil {
                wavCount += 1
            } else {
                m4aCount += 1
            }
        }
        if wavCount > 0 && m4aCount == 0 { return "WAV" }
        if wavCount > 0 && m4aCount > 0 { return "WAV + M4A" }
        return "M4A"
    }

    public func cancelTransposeTask(for songId: UUID) {
        cancelCoordinatedTransposeJob(for: songId)
    }

    public func forceRerenderKeyAndTempo(forSongIndex targetIndex: Int? = nil) {
        let idx = targetIndex ?? currentSongIndex
        guard idx >= 0 && idx < currentSetlist.songs.count else { return }
        let song = currentSetlist.songs[idx]
        cancelTransposeTask(for: song.id)
        transposeGeneration &+= 1
        songTransposedBuffersCache.removeValue(forKey: song.id)
        lastTransposeSourceBySong.removeValue(forKey: song.id)
        backgroundPreBakedSongSignatures = backgroundPreBakedSongSignatures.filter { $0.songId != song.id }
        PlaybackFileManager.shared.clearTransposedBuffersFromDisk(songId: song.id)
        setKeyAndTempo(
            semitones: song.transposeSemitones,
            preserveVocalFormants: song.preserveVocalFormants,
            tempoBPM: song.bpm,
            forSongIndex: idx,
            forceRerender: true
        )
    }

    func areSongStemsHydratedForTransform(atIndex idx: Int) -> Bool {
        guard idx >= 0 && idx < currentSetlist.songs.count else { return false }
        let song = currentSetlist.songs[idx]
        if downloadingSongProgress[song.id] != nil {
            return false
        }
        let isTempoShifted = song.isTempoShifted
        if idx == currentSongIndex && !channels.isEmpty {
            let candidates = channels.values.filter { shouldRenderTransformedTrack($0.track, for: song, tempoShifted: isTempoShifted) }
            guard !candidates.isEmpty else { return false }
            if memoryEvictedSongIds.contains(song.id) {
                return candidates.allSatisfy { ch in
                    (pristineMasterBuffers[ch.track.id]?.frameLength ?? 0) > 100 || Self.hasLocalBackingAudioFile(for: ch.track)
                }
            }
            return candidates.allSatisfy { ch in
                let buf = pristineMasterBuffers[ch.track.id] ?? (songTransposedBuffersCache[song.id]?.buffers[ch.track.id] == nil ? ch.buffer : nil)
                return (buf?.frameLength ?? 0) > 100
            }
        }
        if let cached = songBuffersCache[song.id], !cached.isEmpty {
            let candidates = cached.filter { shouldRenderTransformedTrack($0.track, for: song, tempoShifted: isTempoShifted) }
            guard !candidates.isEmpty else { return false }
            if memoryEvictedSongIds.contains(song.id) {
                return candidates.allSatisfy { $0.buffer.frameLength > 100 || Self.hasLocalBackingAudioFile(for: $0.track) }
            }
            return candidates.allSatisfy { $0.buffer.frameLength > 100 }
        }
        return !song.stemURLs.isEmpty && song.stemURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func setKeyAndTempo(
        semitones: Int? = nil,
        preserveVocalFormants: Bool? = nil,
        tempoBPM: Double? = nil,
        forSongIndex targetIndex: Int? = nil,
        forceRerender: Bool = false,
        markChanged: Bool = true
    ) {
        let idx = targetIndex ?? currentSongIndex
        guard idx >= 0 && idx < currentSetlist.songs.count else { return }
        
        var song = currentSetlist.songs[idx]
        let targetSongId = song.id
        let previousSemitones = song.transposeSemitones
        let previousFormants = song.preserveVocalFormants
        let previousBPM = song.bpm
        let origBPM = song.originalBPM > 0 ? song.originalBPM : previousBPM
        if song.originalBPM <= 0 {
            song.originalBPM = origBPM
        }
        
        let clampedSemitones = max(-12, min(12, semitones ?? song.transposeSemitones))
        let newPreserveFormants = preserveVocalFormants ?? song.preserveVocalFormants
        let targetBPM = tempoBPM != nil
            ? Song.clampedShiftedTempo(tempoBPM!, originalBPM: origBPM)
            : previousBPM
        let bpmChanged = abs(targetBPM - previousBPM) > 0.005
        let parametersChanged = (clampedSemitones != previousSemitones) || bpmChanged || (newPreserveFormants != previousFormants)
        let tempoScale = targetBPM / max(20.0, origBPM)
        let isTempoShifted = abs(targetBPM - origBPM) > 0.005
        let bpmHundredths = PlaybackFileManager.cacheBPMHundredths(targetBPM)
        let keyChangeSig = song.pitchKeyChangeSignature
        let hasPitchKeyChanges = song.hasPitchShiftedKeyChanges
        
        song.transposeSemitones = clampedSemitones
        if clampedSemitones != 0 && (song.musicalKey.isEmpty || song.musicalKey == "—") {
            song.musicalKey = "C"
        }
        song.preserveVocalFormants = newPreserveFormants
        if bpmChanged {
            Self.scaleSongTimeline(&song, from: previousBPM, to: targetBPM)
            song.bpm = targetBPM
            songWaveformCache.removeValue(forKey: targetSongId)
        }
        
        currentSetlist.songs[idx] = song
        if idx == currentSongIndex {
            currentSong = song
            if bpmChanged {
                let scale = previousBPM / max(20.0, targetBPM)
                transportPosition.currentBPM = targetBPM
                transportClock.position.currentBPM = targetBPM
                transportPosition.currentTime *= scale
                transportClock.position.currentTime *= scale
                updateSMPTEState(persistDevicePreset: false)
            }
            syncActivePadToCurrentSongIfNeeded()
        } else if idx == currentSongIndex + 1 && bpmChanged {
            syncMixState()
        }
        if song.announceSongEnabled {
            songAnnouncementCache.removeValue(forKey: targetSongId)
            warmSongAnnouncementIfNeeded(for: song)
            if idx == currentSongIndex + 1 {
                syncMixState()
            }
        }
        if markChanged && parametersChanged {
            markSessionChanged()
        }
        
        // Fast path 1: Original key AND original tempo AND no pitch-shifted key changes -> immediately revert to pristine stems
        if !song.needsAudioTransform {
            cancelTransposeTask(for: targetSongId)
            transposeGeneration &+= 1
            songTransposedBuffersCache.removeValue(forKey: targetSongId)
            rehydrateEvictedSongBuffersIfNeeded(for: song)
            applyTransformedBuffers([:], forSongId: targetSongId, atIndex: idx, bpmChanged: bpmChanged)
            return
        }

        guard areSongStemsHydratedForTransform(atIndex: idx) else {
            // Stems are still downloading or holding 1-frame Stage-1 placeholders; defer Rubber Band render until hydration finishes!
            songTransposedBuffersCache.removeValue(forKey: targetSongId)
            if bpmChanged {
                refreshGeneratedClickAndGuide(forSongId: targetSongId, atIndex: idx)
                if idx == currentSongIndex {
                    updateSMPTEState(persistDevicePreset: false)
                }
                if idx == currentSongIndex || idx == currentSongIndex + 1 {
                    syncMixState()
                }
            }
            objectWillChange.send()
            return
        }
        
        // Fast path 2: Already cached in RAM at this exact transposition, formant, tempo & key-change setting!
        if !forceRerender,
           let cached = songTransposedBuffersCache[targetSongId],
           cached.semitones == clampedSemitones,
           cached.preserveVocalFormants == newPreserveFormants,
           cached.bpmHundredths == bpmHundredths,
           cached.keyChangeSignature == keyChangeSig {
            cancelTransposeTask(for: targetSongId)
            transposeGeneration &+= 1
            applyTransformedBuffers(cached.buffers, forSongId: targetSongId, atIndex: idx, bpmChanged: bpmChanged)
            return
        }
        
        // Fast path 3: Cached on disk!
        rehydrateEvictedSongBuffersIfNeeded(for: song)
        let targetTrackIds: [UUID] = (idx == currentSongIndex && !channels.isEmpty)
            ? channels.values.filter { shouldRenderTransformedTrack($0.track, for: song, tempoShifted: isTempoShifted) }.map { $0.track.id }
            : ((songBuffersCache[targetSongId]?.filter { shouldRenderTransformedTrack($0.track, for: song, tempoShifted: isTempoShifted) }.map { $0.track.id }) ?? [])
        if !forceRerender,
           !targetTrackIds.isEmpty,
           let diskShifted = PlaybackFileManager.shared.loadTransposedBuffersFromDisk(
               songId: targetSongId,
               semitones: clampedSemitones,
               preserveVocalFormants: newPreserveFormants,
               bpm: targetBPM,
               originalBPM: origBPM,
               keyChangeSignature: keyChangeSig,
               trackIds: targetTrackIds,
               canonicalFormat: getCanonicalProcessingFormat(),
               compactInt16: shouldUseCompactInt16Buffers
           ) {
            cancelTransposeTask(for: targetSongId)
            transposeGeneration &+= 1
            songTransposedBuffersCache[targetSongId] = (clampedSemitones, newPreserveFormants, bpmHundredths, keyChangeSig, diskShifted)
            applyTransformedBuffers(diskShifted, forSongId: targetSongId, atIndex: idx, bpmChanged: bpmChanged)
            return
        }
        
        // Regenerate Click & Guide immediately for active or cached songs when BPM changes or re-render is forced
        if bpmChanged || (forceRerender && isTempoShifted) {
            refreshGeneratedClickAndGuide(forSongId: targetSongId, atIndex: idx)
        }
        
        let canonicalFormat = getCanonicalProcessingFormat()
        // Collect eligible stem snapshot items + ownerSongIds for the Global Priority Transposition Coordinator
        var allSongTracksForOwnership: [StemTrack] = []
        let snapshotItems: [TransposeStemSnapshotItem] = {
            if idx == currentSongIndex && !channels.isEmpty {
                allSongTracksForOwnership = Array(channels.values.map(\.track))
                return channels.values.compactMap { ch in
                    let track = ch.track
                    guard shouldRenderTransformedTrack(track, for: song, tempoShifted: isTempoShifted) else { return nil }
                    let fallbackChBuf = (self.songTransposedBuffersCache[targetSongId]?.buffers[track.id] == nil) ? ch.buffer : nil
                    guard let pristine = self.pristineMasterBuffers[track.id] ?? fallbackChBuf,
                          pristine.frameLength > 100 else { return nil }
                    return TransposeStemSnapshotItem(
                        trackId: track.id,
                        isVocal: Self.isVocalTrack(track),
                        isClickOrGuide: Self.isClickOrGuideTrack(track),
                        buffer: pristine,
                        losslessURL: Self.resolveLosslessSourceURL(for: track),
                        trackFileURL: track.fileURL,
                        trackSourceFileURL: track.sourceFileURL
                    )
                }
            } else if let cached = songBuffersCache[targetSongId], !cached.isEmpty {
                allSongTracksForOwnership = cached.map(\.track)
                return cached.compactMap { (track, buf) in
                    guard shouldRenderTransformedTrack(track, for: song, tempoShifted: isTempoShifted) else { return nil }
                    return TransposeStemSnapshotItem(
                        trackId: track.id,
                        isVocal: Self.isVocalTrack(track),
                        isClickOrGuide: Self.isClickOrGuideTrack(track),
                        buffer: buf,
                        losslessURL: Self.resolveLosslessSourceURL(for: track),
                        trackFileURL: track.fileURL,
                        trackSourceFileURL: track.sourceFileURL
                    )
                }
            } else if idx >= 0 && idx < currentSetlist.songs.count {
                let s = currentSetlist.songs[idx]
                let reconstructed = reconstructTracksFromStemURLs(for: s, canonicalFormat: canonicalFormat)
                allSongTracksForOwnership = reconstructed.map(\.track)
                return reconstructed.compactMap { (track, buf) in
                    guard shouldRenderTransformedTrack(track, for: song, tempoShifted: isTempoShifted) else { return nil }
                    return TransposeStemSnapshotItem(
                        trackId: track.id,
                        isVocal: Self.isVocalTrack(track),
                        isClickOrGuide: Self.isClickOrGuideTrack(track),
                        buffer: buf,
                        losslessURL: Self.resolveLosslessSourceURL(for: track),
                        trackFileURL: track.fileURL,
                        trackSourceFileURL: track.sourceFileURL
                    )
                }
            }
            return []
        }()

        guard !snapshotItems.isEmpty else {
            if bpmChanged {
                applyTransformedBuffers([:], forSongId: targetSongId, atIndex: idx, bpmChanged: false)
            }
            cancelTransposeTask(for: targetSongId)
            return
        }

        let previewSourceLabel: String = {
            let wavs = snapshotItems.filter { $0.losslessURL != nil }.count
            if wavs == snapshotItems.count { return "WAV" }
            if wavs > 0 { return "WAV + M4A" }
            return "M4A"
        }()
        lastTransposeSourceBySong[targetSongId] = previewSourceLabel
        if isTempoShifted && clampedSemitones != 0 {
            renderStatusText = "Rendering Key & Tempo (\(previewSourceLabel))..."
        } else if isTempoShifted {
            renderStatusText = "Rendering Tempo (\(previewSourceLabel))..."
        } else {
            renderStatusText = "Transposing (\(previewSourceLabel))..."
        }

        let ownerSongIds = ContentAddressedTransposedCache.ownerSongIds(for: song, tracks: allSongTracksForOwnership)
        enqueueCoordinatedTransposeJob(
            song: song,
            targetSemitones: clampedSemitones,
            preserveVocalFormants: newPreserveFormants,
            targetBPM: targetBPM,
            originalBPM: origBPM,
            tempoScale: tempoScale,
            bpmHundredths: bpmHundredths,
            keyChangeSignature: keyChangeSig,
            hasPitchKeyChanges: hasPitchKeyChanges,
            forceRerender: forceRerender,
            keepInRAM: true,
            canonicalFormat: canonicalFormat,
            ownerSongIds: ownerSongIds,
            stemItems: snapshotItems
        )
    }
    
    func applyTransformedBuffers(_ rendered: [UUID: AVAudioPCMBuffer], forSongId targetSongId: UUID, atIndex idx: Int, bpmChanged: Bool) {
        if let cached = songBuffersCache[targetSongId] {
            for (track, baseBuf) in cached {
                let isGenClick = Self.isClickTrack(track) && (idx < currentSetlist.songs.count ? currentSetlist.songs[idx].clickSource == .generated : false)
                let isGenGuide = Self.isGuideTrack(track) && (idx < currentSetlist.songs.count ? currentSetlist.songs[idx].guideSource == .generated : false)
                if !isGenClick && !isGenGuide {
                    let activeBuf = rendered[track.id] ?? baseBuf
                    track.duration = Double(activeBuf.frameLength) / max(1.0, activeBuf.format.sampleRate)
                }
            }
        }
        
        if idx == currentSongIndex || currentSong.id == targetSongId {
            var maxDur: TimeInterval = 0.0
            for track in tracks {
                let isGenClick = Self.isClickTrack(track) && currentSong.clickSource == .generated
                let isGenGuide = Self.isGuideTrack(track) && currentSong.guideSource == .generated
                if !isGenClick && !isGenGuide,
                   let ch = channels[track.id],
                   let targetBuf = rendered[track.id] ?? pristineMasterBuffers[track.id] ?? ch.buffer {
                    ch.buffer = targetBuf
                    let dur = Double(targetBuf.frameLength) / max(1.0, targetBuf.format.sampleRate)
                    track.duration = dur
                    if dur > maxDur { maxDur = dur }
                } else if track.duration > maxDur {
                    maxDur = track.duration
                }
            }
            if maxDur > 0 {
                currentSongDuration = !currentSong.sections.isEmpty
                    ? (currentSong.sections.map { $0.endTime }.max() ?? maxDur)
                    : maxDur
            }
            if bpmChanged {
                refreshGeneratedClickAndGuide(forSongId: targetSongId, atIndex: idx)
            }
            recalculateAggregateWaveform(samplesCount: 4000)
            if !masterWaveformPeaks.isEmpty {
                songWaveformCache[targetSongId] = (masterWaveformPeaks, renderedWaveformImage)
            }
            if bpmChanged {
                updateSMPTEState(persistDevicePreset: false)
            }
            syncMixState()
        } else {
            if bpmChanged {
                refreshGeneratedClickAndGuide(forSongId: targetSongId, atIndex: idx)
            }
            if idx == currentSongIndex + 1 {
                syncMixState()
            }
        }
    }
    
    func refreshGeneratedClickAndGuide(forSongId songId: UUID, atIndex idx: Int) {
        guard idx >= 0 && idx < currentSetlist.songs.count else { return }
        let song = currentSetlist.songs[idx]
        if idx == currentSongIndex || currentSong.id == songId {
            if song.clickSource == .generated {
                regenerateClickTrack()
            }
            if song.guideSource == .generated {
                regenerateGuideTrack()
            }
        } else if song.clickSource == .generated || song.guideSource == .generated {
            if song.clickSource == .generated {
                generatedClickBuffers.removeValue(forKey: songId)
            }
            if song.guideSource == .generated {
                generatedGuideBuffers.removeValue(forKey: songId)
                generatedGuideLoopStates.removeValue(forKey: songId)
            }
            preGenerateClickAndGuide(forSongId: songId, force: true)
        }
    }
    
    /// Proportionally scales all time-based song metadata (`sections`, `beatGrid`, MIDI/Directional/Automation/SMPTE cues)
    /// when changing playback tempo from `oldBPM` to `newBPM`.
    public nonisolated static func scaleSongTimeline(_ song: inout Song, from oldBPM: Double, to newBPM: Double) {
        guard oldBPM > 0, newBPM > 0, abs(oldBPM - newBPM) > 0.001 else { return }
        let scale = oldBPM / newBPM
        
        func scaleSection(_ sec: inout SongSection) {
            sec.startTime *= scale
            if let a = sec.audioStartTime { sec.audioStartTime = a * scale }
            sec.duration *= scale
            if let oa = sec.originalAudioStartTime { sec.originalAudioStartTime = oa * scale }
            if let od = sec.originalDuration { sec.originalDuration = od * scale }
            sec.leadingTrimDuration *= scale
            sec.trailingTrimDuration *= scale
        }
        
        for i in song.sections.indices { scaleSection(&song.sections[i]) }
        for i in song.defaultSections.indices { scaleSection(&song.defaultSections[i]) }
        for aIdx in song.savedArrangements.indices {
            for i in song.savedArrangements[aIdx].sections.indices {
                scaleSection(&song.savedArrangements[aIdx].sections[i])
            }
            for i in song.savedArrangements[aIdx].midiCues.indices {
                song.savedArrangements[aIdx].midiCues[i].time *= scale
            }
            for i in song.savedArrangements[aIdx].directionalCues.indices {
                song.savedArrangements[aIdx].directionalCues[i].time *= scale
            }
            for i in song.savedArrangements[aIdx].automationPoints.indices {
                song.savedArrangements[aIdx].automationPoints[i].time *= scale
            }
            if var s = song.savedArrangements[aIdx].smpteCue {
                s.time *= scale
                song.savedArrangements[aIdx].smpteCue = s
            }
        }
        
        for i in song.timeSignatureChanges.indices {
            song.timeSignatureChanges[i].audioTime *= scale
        }
        for i in song.tempoEvents.indices {
            song.tempoEvents[i].audioTime *= scale
            if let endT = song.tempoEvents[i].endAudioTime {
                song.tempoEvents[i].endAudioTime = endT * scale
            }
            song.tempoEvents[i].targetBPM = max(20.0, min(300.0, song.tempoEvents[i].targetBPM / scale))
            for j in song.tempoEvents[i].customPoints.indices {
                song.tempoEvents[i].customPoints[j].bpm = max(20.0, min(300.0, song.tempoEvents[i].customPoints[j].bpm / scale))
            }
        }
        for i in song.beatGrid.indices {
            song.beatGrid[i].time *= scale
            song.beatGrid[i].instantaneousBPM /= scale
        }
        for i in song.midiCues.indices { song.midiCues[i].time *= scale }
        for i in song.directionalCues.indices { song.directionalCues[i].time *= scale }
        for i in song.automationPoints.indices { song.automationPoints[i].time *= scale }
        if var s = song.smpteCue {
            s.time *= scale
            song.smpteCue = s
        }
        for i in song.defaultMidiCues.indices { song.defaultMidiCues[i].time *= scale }
        for i in song.defaultDirectionalCues.indices { song.defaultDirectionalCues[i].time *= scale }
        for i in song.defaultAutomationPoints.indices { song.defaultAutomationPoints[i].time *= scale }
        if var s = song.defaultSmpteCue {
            s.time *= scale
            song.defaultSmpteCue = s
        }
    }
    
    nonisolated static func isClickTrack(_ track: StemTrack) -> Bool {
        return track.isClickTrackCached ||
            track.assignedBusName.lowercased() == "click"
    }

    nonisolated static func isGuideTrack(_ track: StemTrack) -> Bool {
        return track.isGuideTrackCached ||
            track.assignedBusName.lowercased() == "guide"
    }

    /// Synchronizes `generatedClickBuffers` / `generatedGuideBuffers` into `songBuffersCache[songId]`
    /// so non-active setlist songs never retain 1-frame stubs or silent placeholders when staged or promoted.
    func syncCachedClickAndGuideBuffers(forSongId songId: UUID) {
        guard let song = currentSetlist.songs.first(where: { $0.id == songId }),
              var cached = songBuffersCache[songId] else {
            return
        }
        var didModify = false
        var addedTrack = false

        if cached.contains(where: { Self.isClickTrack($0.track) && $0.track.fileURL != nil }) {
            let before = cached.count
            cached.removeAll { Self.isClickTrack($0.track) && $0.track.fileURL == nil }
            if cached.count != before { didModify = true }
        }
        if cached.contains(where: { Self.isGuideTrack($0.track) && $0.track.fileURL != nil }) {
            let before = cached.count
            cached.removeAll { Self.isGuideTrack($0.track) && $0.track.fileURL == nil }
            if cached.count != before { didModify = true }
        }

        if song.clickSource == .generated,
           let genClick = generatedClickBuffers[songId],
           genClick.frameLength > 1 {
            let dur = Double(genClick.frameLength) / max(1.0, genClick.format.sampleRate)
            if let idx = cached.firstIndex(where: { Self.isClickTrack($0.track) }) {
                cached[idx].track.duration = dur
                cached[idx] = (cached[idx].track, genClick)
            } else {
                let newClick = StemTrack(name: "Click", role: .click, volume: 0.8, routing: .clickOut)
                newClick.duration = dur
                cached.append((newClick, genClick))
                addedTrack = true
            }
            didModify = true
        }

        if song.guideSource == .generated,
           let genGuide = generatedGuideBuffers[songId],
           genGuide.frameLength > 1 {
            let dur = Double(genGuide.frameLength) / max(1.0, genGuide.format.sampleRate)
            if let idx = cached.firstIndex(where: { Self.isGuideTrack($0.track) }) {
                cached[idx].track.duration = dur
                cached[idx] = (cached[idx].track, genGuide)
            } else {
                let newGuide = StemTrack(name: "Guide", role: .guide, volume: 0.8, routing: .guideOut)
                newGuide.duration = dur
                cached.append((newGuide, genGuide))
                addedTrack = true
            }
            didModify = true
        }

        if addedTrack {
            cached.sort { item1, item2 in
                let ord1 = StemCategory.playbackOrder(for: item1.track.name, role: item1.track.role)
                let ord2 = StemCategory.playbackOrder(for: item2.track.name, role: item2.track.role)
                if ord1 != ord2 { return ord1 < ord2 }
                return item1.track.name.localizedStandardCompare(item2.track.name) == .orderedAscending
            }
        }
        if didModify {
            songBuffersCache[songId] = cached
        }
    }
    /// Sequentially pre-renders generated Click and Guide buffers for nearby window songs in the setlist
    /// in the background so switching adjacent songs is instantaneous without bloating RAM on distant songs.
    public func preGenerateRemainingSetlistClickAndGuide() {
        preGenerateSetlistTask?.cancel()
        let songIds = prioritizedWindowSongIds(
            around: currentSongIndex,
            maxCount: effectiveMemoryWindowPolicy().maxResidentSongs
        )
        let activeId = currentSong.id
        preGenerateSetlistTask = Task { [weak self] in
            // Let the active song settle first
            try? await Task.sleep(nanoseconds: 400_000_000)
            for sid in songIds {
                if Task.isCancelled { return }
                guard sid != activeId else { continue }
                guard let self = self else { return }
                let needsRender = await MainActor.run { () -> Bool in
                    guard let sIdx = self.currentSetlist.songs.firstIndex(where: { $0.id == sid }) else { return false }
                    let s = self.currentSetlist.songs[sIdx]
                    guard !s.excludesClickAndGuide else { return false }
                    let expectedState = self.expectedDefaultGuideLoopState(forSongAt: sIdx, song: s)
                    let needC = s.clickSource == .generated && (self.generatedClickBuffers[sid]?.frameLength ?? 0) <= 1
                    let needG = s.guideSource == .generated &&
                        ((self.generatedGuideBuffers[sid]?.frameLength ?? 0) <= 1 || self.generatedGuideLoopStates[sid] != expectedState)
                    return needC || needG
                }
                if needsRender {
                    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                        Task { @MainActor in
                            self.preGenerateClickAndGuide(forSongId: sid) {
                                cont.resume()
                            }
                        }
                    }
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
            }
        }
    }

    private static let backgroundClickGuidePreGenQueue = DispatchQueue(
        label: "com.peanutbutter.bg-click-guide-pregen",
        qos: .utility
    )

    /// Pre-renders generated Click and Guide buffers in the background for a non-active setlist song
    /// (such as `nextSong` queued for an overlap/crossfade/auto-link transition).
    public func preGenerateClickAndGuide(forSongId songId: UUID, force: Bool = false, completion: (() -> Void)? = nil) {
        guard let songIdx = currentSetlist.songs.firstIndex(where: { $0.id == songId }) else {
            completion?()
            return
        }
        let song = currentSetlist.songs[songIdx]
        guard !song.excludesClickAndGuide else {
            completion?()
            return
        }
        let suppressEndCutoff = song.isContinueClickEffective(isLastSongInSetlist: songIdx >= currentSetlist.songs.count - 1)

        if song.id == currentSong.id {
            if song.clickSource == .generated && (force || (generatedClickBuffers[songId]?.frameLength ?? 0) <= 1) {
                regenerateClickTrack()
            }
            let liveState = currentLiveGuideLoopState()
            if song.guideSource == .generated && (force || (generatedGuideBuffers[songId]?.frameLength ?? 0) <= 1 || generatedGuideLoopStates[songId] != liveState) {
                regenerateGuideTrack()
            }
            completion?()
            return
        }

        let autoLoopSec = Self.resolvedAutoInfiniteLoopSection(for: song)
        let earlyNextCue = resolvedNextSongSectionCue(forSongAt: songIdx, song: song, duration: songDurationForGuide(for: song))
        let earlyTargetGuideState = Self.defaultGuideLoopState(for: song, nextCue: earlyNextCue)
        let needsClick = song.clickSource == .generated && (force || (generatedClickBuffers[songId]?.frameLength ?? 0) <= 1)
        let needsGuide = song.guideSource == .generated && (force || (generatedGuideBuffers[songId]?.frameLength ?? 0) <= 1 || generatedGuideLoopStates[songId] != earlyTargetGuideState)

        if !needsClick && !needsGuide {
            syncCachedClickAndGuideBuffers(forSongId: songId)
            completion?()
            return
        }

        if let completion = completion {
            preGeneratingClickGuideCompletions[songId, default: []].append(completion)
        }
        guard !preGeneratingClickGuideSongIds.contains(songId) else { return }

        let cachedItems = songBuffersCache[songId] ?? []
        let maxAudioDur = cachedItems
            .filter { !Self.isClickOrGuideTrack($0.track) }
            .map { Double($0.buffer.frameLength) / max(1.0, $0.buffer.format.sampleRate) }
            .max() ?? 0.0
        let duration = max(maxAudioDur, song.totalDuration)
        guard duration > 0 else {
            let callbacks = preGeneratingClickGuideCompletions.removeValue(forKey: songId) ?? []
            callbacks.forEach { $0() }
            return
        }
        let nextCue = resolvedNextSongSectionCue(forSongAt: songIdx, song: song, duration: duration)
        let targetGuideState = Self.defaultGuideLoopState(for: song, nextCue: nextCue)

        preGeneratingClickGuideSongIds.insert(songId)

        let canonicalFormat = getCanonicalProcessingFormat()
        let activeDirectionalCues = song.directionalCues.filter {
            !Self.isCueInTrimmedRegion(cueTime: $0.time, sectionId: $0.sectionId, in: song.sections)
        }
        let bpm = song.bpm
        let numerator = song.timeSignatureNumerator
        let denominator = song.timeSignatureDenominator
        let beatGrid = song.effectiveBeatGrid(totalDuration: duration)
        let sections = song.sections
        let clickSound = song.clickSound
        let accentEnabled = song.clickAccentEnabled
        let quarterEnabled = song.clickQuarterEnabled
        let eighthEnabled = song.clickEighthEnabled
        let sixteenthEnabled = song.clickSixteenthEnabled
        let accentVol = song.clickAccentVolume
        let quarterVol = song.clickQuarterVolume
        let eighthVol = song.clickEighthVolume
        let sixteenthVol = song.clickSixteenthVolume
        let guideVoice = song.guideVoice
        let guideFallbackVoice = song.guideFallbackVoice
        let countInEnabled = song.guideCountInEnabled
        let guideSectionsVol = song.guideSectionsVolume
        let guideSectionsEnabled = song.guideSectionsEnabled
        let guideDirectionsVol = song.guideDirectionsVolume
        let guideDirectionsEnabled = song.guideDirectionsEnabled
        let guideFallbackVol = song.guideFallbackVolume
        let guideFallbackEnabled = song.guideFallbackEnabled
        let clickGen = self.clickGenerator
        let guideGen = self.guideAudioGenerator

        let isImmediateNextSong = (songIdx == currentSongIndex + 1)
        let targetQueue = (isImmediateNextSong || force)
            ? DispatchQueue.global(qos: .userInitiated)
            : Self.backgroundClickGuidePreGenQueue
        targetQueue.async { [weak self] in
            let newClickBuf: AVAudioPCMBuffer? = needsClick ? clickGen.generateClickBuffer(
                bpm: bpm,
                timeSignatureNumerator: numerator,
                timeSignatureDenominator: denominator,
                duration: duration,
                beatGrid: beatGrid,
                sections: sections,
                soundType: clickSound,
                accentEnabled: accentEnabled,
                quarterEnabled: quarterEnabled,
                eighthEnabled: eighthEnabled,
                sixteenthEnabled: sixteenthEnabled,
                accentVolume: accentVol,
                quarterVolume: quarterVol,
                eighthVolume: eighthVol,
                sixteenthVolume: sixteenthVol,
                soloedSubdivisions: [],
                suppressEndCutoff: suppressEndCutoff,
                format: canonicalFormat
            ) : nil

            let guideResult: (buffer: AVAudioPCMBuffer, meterEvents: [GuideCueMeterEvent])? = needsGuide ? guideGen.generateGuideBufferWithMeterEvents(
                sections: sections,
                directionalCues: activeDirectionalCues,
                bpm: bpm,
                timeSignatureNumerator: numerator,
                timeSignatureDenominator: denominator,
                duration: duration,
                beatGrid: beatGrid,
                voice: guideVoice,
                fallbackVoice: guideFallbackVoice,
                countInEnabled: countInEnabled,
                loopedSection: autoLoopSec,
                isLoopActive: targetGuideState.isLoopActive,
                loopMode: targetGuideState.loopMode,
                singleLoopRemaining: 0,
                nextSongFirstSection: nextCue?.section,
                nextSongCueTargetTime: nextCue?.targetTime,
                sectionsVolume: guideSectionsVol,
                sectionsEnabled: guideSectionsEnabled,
                directionsVolume: guideDirectionsVol,
                directionsEnabled: guideDirectionsEnabled,
                fallbackVolume: guideFallbackVol,
                fallbackEnabled: guideFallbackEnabled,
                soloedSubChannels: [],
                format: canonicalFormat
            ) : nil

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.preGeneratingClickGuideSongIds.remove(songId)
                let callbacks = self.preGeneratingClickGuideCompletions.removeValue(forKey: songId) ?? []
                guard self.currentSetlist.songs.contains(where: { $0.id == songId }) else {
                    callbacks.forEach { $0() }
                    return
                }

                if let cBuf = newClickBuf {
                    self.generatedClickBuffers[songId] = cBuf
                }
                var needsLiveActiveRegen = false
                if let gRes = guideResult {
                    if songId == self.currentSong.id {
                        if self.currentLiveGuideLoopState() == targetGuideState {
                            self.generatedGuideBuffers[songId] = gRes.buffer
                            self.generatedGuideLoopStates[songId] = targetGuideState
                            self.guideCueMeterEvents[songId] = gRes.meterEvents
                        } else {
                            needsLiveActiveRegen = true
                        }
                    } else {
                        self.generatedGuideBuffers[songId] = gRes.buffer
                        self.generatedGuideLoopStates[songId] = targetGuideState
                        self.guideCueMeterEvents[songId] = gRes.meterEvents
                    }
                }

                self.syncCachedClickAndGuideBuffers(forSongId: songId)

                let nextIdx = self.currentSongIndex + 1
                let isNextSong = self.currentSetlist.songs.indices.contains(nextIdx) && self.currentSetlist.songs[nextIdx].id == songId
                if songId == self.currentSong.id {
                    self.applyClickBuffer()
                    if needsLiveActiveRegen {
                        self.regenerateGuideTrack()
                    } else {
                        self.applyGuideBuffer()
                    }
                } else if isNextSong {
                    self.syncMixState()
                }

                callbacks.forEach { $0() }
            }
        }
    }

    public func setPreserveVocalFormants(_ enabled: Bool, forSongIndex targetIndex: Int? = nil, triggerRender: Bool = true) {
        let idx = targetIndex ?? currentSongIndex
        guard idx >= 0 && idx < currentSetlist.songs.count else { return }
        guard currentSetlist.songs[idx].preserveVocalFormants != enabled else { return }
        currentSetlist.songs[idx].preserveVocalFormants = enabled
        if idx == currentSongIndex {
            currentSong.preserveVocalFormants = enabled
        }
        markSessionChanged()
        let song = currentSetlist.songs[idx]
        if triggerRender && song.needsAudioTransform {
            setKeyAndTempo(forSongIndex: idx)
        } else {
            objectWillChange.send()
        }
    }

    public func preRenderTranspose(forSongIndex idx: Int) {
        guard idx >= 0 && idx < currentSetlist.songs.count else { return }
        let song = currentSetlist.songs[idx]
        guard song.needsAudioTransform else { return }
        guard areSongStemsHydratedForTransform(atIndex: idx) else { return }
        setKeyAndTempo(forSongIndex: idx)
    }
    
    public func moveSong(from fromIndex: Int, to toIndex: Int) {
        guard fromIndex != toIndex,
              fromIndex >= 0 && fromIndex < currentSetlist.songs.count,
              toIndex >= 0 && toIndex < currentSetlist.songs.count else { return }
        
        let activeSongId = currentSetlist.songs.indices.contains(currentSongIndex) ? currentSetlist.songs[currentSongIndex].id : nil
        let moved = currentSetlist.songs.remove(at: fromIndex)
        currentSetlist.songs.insert(moved, at: toIndex)
        
        if let activeId = activeSongId, let newIndex = currentSetlist.songs.firstIndex(where: { $0.id == activeId }) {
            currentSongIndex = newIndex
        }
        invalidateStaleNextSongSectionGuides()
        reprioritizeTransposeCoordinator()
        warmSongAnnouncementsForActiveWindow()
        syncMixState()
        markSessionChanged()
    }
    
    @discardableResult
    func cancelAllSessionBackgroundTasks() -> Int {
        clickLiveDragRegenWorkItem?.cancel()
        clickLiveDragRegenWorkItem = nil
        interactiveClickSubdivisionVolumes.removeAll()
        interactiveGuideSubChannelVolumes.removeAll()
        sessionHydrationTask?.cancel()
        sessionHydrationTask = nil
        activeHydrationQueue?.clear()
        activeHydrationQueue = nil
        isSessionHydrationActive = false
        sessionHydrationGeneration &+= 1

        activeSongHydrationTask?.cancel()
        activeSongHydrationTask = nil
        songSwitchGeneration &+= 1
        hydratingSongIds.removeAll()
        pendingPlayAfterHydration = false
        pendingPlaySectionAfterHydration = nil
        pendingPlaySkipAnnouncement = false

        slidingWindowRebalanceTask?.cancel()
        slidingWindowRebalanceTask = nil
        activeSampleRateRenormalizationTask?.cancel()
        activeSampleRateRenormalizationTask = nil
        backgroundSampleRateRenormalizationTask?.cancel()
        backgroundSampleRateRenormalizationTask = nil
        sampleRateRenormalizationGeneration &+= 1
        resamplingSongIds.removeAll()
        pendingResumeSeekTimeAfterRenormalization = nil
        backgroundPrefetchTasksBySong.values.forEach { $0.cancel() }
        backgroundPrefetchTasksBySong.removeAll()

        preGenerateSetlistTask?.cancel()
        preGenerateSetlistTask = nil

        cancelAllCoordinatedTransposeJobs()
        downloadingSongProgress.removeAll()
        clearCancelledSongDownloads()
        return sessionHydrationGeneration
    }

    public func removeSongFromSetlist(at index: Int) {
        guard index >= 0 && index < currentSetlist.songs.count else { return }
        let removedSong = currentSetlist.songs.remove(at: index)
        cancelTransposeTask(for: removedSong.id)
        backgroundPrefetchTasksBySong.removeValue(forKey: removedSong.id)?.cancel()
        songRetryTasksBySong.removeValue(forKey: removedSong.id)?.cancel()
        songHydrationDescriptors.removeValue(forKey: removedSong.id)
        songCloudTransferStates.removeValue(forKey: removedSong.id)
        downloadingSongProgress.removeValue(forKey: removedSong.id)
        cancelledDownloadTracker.remove(removedSong.id)
        cancelledDownloadSongIds.remove(removedSong.id)
        hydratingSongIds.remove(removedSong.id)
        songBuffersCache.removeValue(forKey: removedSong.id)
        memoryEvictedSongIds.remove(removedSong.id)
        songTrackMetadataBackup.removeValue(forKey: removedSong.id)
        songWaveformCache.removeValue(forKey: removedSong.id)
        songTransposedBuffersCache.removeValue(forKey: removedSong.id)
        uploadedClickBuffers.removeValue(forKey: removedSong.id)
        uploadedGuideBuffers.removeValue(forKey: removedSong.id)
        generatedClickBuffers.removeValue(forKey: removedSong.id)
        generatedGuideBuffers.removeValue(forKey: removedSong.id)
        generatedGuideLoopStates.removeValue(forKey: removedSong.id)
        guideCueMeterEvents.removeValue(forKey: removedSong.id)
        lastTransposeSourceBySong.removeValue(forKey: removedSong.id)
        songAnnouncementCache.removeValue(forKey: removedSong.id)
        
        if currentSetlist.songs.isEmpty {
            stop()
            clearAllTracks()
            currentSong = Song(title: "", artist: "", bpm: 120.0, sections: [])
            currentSongIndex = 0
            transportPosition.totalDuration = 0
            transportPosition.currentTime = 0
            transportClock.position.totalDuration = 0
            transportClock.position.currentTime = 0
            updateSMPTEState(persistDevicePreset: false)
            syncMixState()
        } else {
            let nextIdx = min(currentSongIndex, currentSetlist.songs.count - 1)
            currentSongIndex = max(0, nextIdx)
            loadSong(currentSetlist.songs[currentSongIndex])
            invalidateStaleNextSongSectionGuides()
            warmSongAnnouncementsForActiveWindow()
        }
        markSessionChanged()
    }
    
    public func newSession(
        name: String = "New Setlist",
        date: Date = Date(),
        serviceType: String? = nil,
        serviceTypeId: UUID? = nil,
        serviceTime: String? = nil,
        serviceTimes: [String]? = nil
    ) {
        _ = cancelAllSessionBackgroundTasks()
        stop()
        clearAllTracks()
        songBuffersCache.removeAll()
        memoryEvictedSongIds.removeAll()
        songTrackMetadataBackup.removeAll()
        songWaveformCache.removeAll()
        previewWaveformSongIds.removeAll()
        songTransposedBuffersCache.removeAll()
        uploadedClickBuffers.removeAll()
        uploadedGuideBuffers.removeAll()
        generatedClickBuffers.removeAll()
        generatedGuideBuffers.removeAll()
        generatedGuideLoopStates.removeAll()
        guideCueMeterEvents.removeAll()
        lastTransposeSourceBySong.removeAll()
        songAnnouncementCache.removeAll()
        songAnnouncementWarmingKeys.removeAll()
        cancelSongAnnouncement(stopClockIfIdle: false)
        currentSessionURL = nil
        currentSessionLoadedModDate = nil
        currentSessionLoadedRevisionId = nil
        hasUnsavedChanges = false
        hasCloudSetlistUpdate = false
        UserDefaults.standard.removeObject(forKey: "Playback_LastSessionPath")
        try? FileManager.default.removeItem(at: autoSaveSessionURL)
        currentSetlist = Setlist(
            name: name,
            date: date,
            serviceType: serviceType,
            serviceTypeId: serviceTypeId,
            serviceTime: serviceTime,
            serviceTimes: serviceTimes,
            scheduledDate: date,
            songs: []
        )
        currentSong = Song(title: "", artist: "", bpm: 120.0, sections: [])
        currentSongIndex = 0
        updateSMPTEState(persistDevicePreset: false)
        syncMixState()
        resetUndoHistoryToCurrentState()
    }
    
    /// Caches the current active song's stems (if any), appends a fresh blank song to the setlist,
    /// and selects it so the Song Builder opens with a clean slate for building a new song.
    public func beginBuildingNewSong(at insertIndex: Int? = nil) -> Int? {
        let previousIdx: Int? = currentSetlist.songs.isEmpty ? nil : currentSongIndex
        
        if !currentSong.title.isEmpty && !tracks.isEmpty {
            restoreSongEndFadeVolumesIfNeeded()
            if !currentSong.automationPoints.isEmpty {
                restoreAutomatedParametersToBaseMix(updateAudioMatrix: false)
            }
            var currentBuffers: [(StemTrack, AVAudioPCMBuffer)] = []
            for track in tracks {
                if let buf = pristineMasterBuffers[track.id] ?? channels[track.id]?.buffer {
                    currentBuffers.append((track, buf))
                }
            }
            songBuffersCache[currentSong.id] = currentBuffers
            recordTrackMetadataBackup(for: currentSong.id, tracks: currentBuffers.map { $0.0 })
        }
        
        stop()
        clearAllTracks()
        
        let newSong = Song(
            title: "",
            artist: "",
            bpm: 120.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "C",
            sections: [],
            startPadWithSong: isGlobalStartPadWithSongEnabled,
            padPresetId: PadLibraryManager.shared.activePackId
        )
        let targetIdx = insertIndex.map { max(0, min(currentSetlist.songs.count, $0)) } ?? currentSetlist.songs.count
        currentSetlist.songs.insert(newSong, at: targetIdx)
        currentSong = newSong
        currentSongIndex = targetIdx
        updateSMPTEState(persistDevicePreset: false)
        syncMixState()
        objectWillChange.send()
        return previousIdx
    }
    
    public func addSongToSetlist(song: Song, loadedTracks: [(StemTrack, AVAudioPCMBuffer)], at insertIndex: Int? = nil) {
        let canonicalFormat = getCanonicalProcessingFormat()
        var mutableSong = song
        mutableSong.startPadWithSong = isGlobalStartPadWithSongEnabled
        mutableSong.padPresetId = PadLibraryManager.shared.activePackId
        if mutableSong.usesDefaultGuideVoice {
            mutableSong.guideVoice = GuideVoice.defaultVoice
        } else if let customId = mutableSong.guideVoice.customPackId,
                  CustomSampleLibraryManager.shared.guidePack(forId: customId) == nil {
            mutableSong.guideVoice = GuideVoice.defaultVoice
            mutableSong.usesDefaultGuideVoice = true
        }
        if mutableSong.usesDefaultGuideFallback {
            mutableSong.guideFallbackVoice = CustomSampleLibraryManager.shared.defaultGuideFallbackVoice
        }
        if mutableSong.usesDefaultClickSound {
            mutableSong.clickSound = ClickSoundType.defaultSound
        }
        if currentSetlist.songs.contains(where: { $0.id == mutableSong.id }) {
            mutableSong.sourceSongId = mutableSong.sourceSongId ?? mutableSong.id
            mutableSong.id = UUID()
        }
        let isStubLoad = !loadedTracks.isEmpty && loadedTracks.allSatisfy({ $0.1.frameLength <= 1 })
        var sortedTracks: [(StemTrack, AVAudioPCMBuffer)] = []
        sortedTracks.reserveCapacity(loadedTracks.count + 2)
        for (trk, buf) in loadedTracks {
            let norm = normalizeBufferToCanonical(buffer: buf, targetFormat: canonicalFormat)
            let cat = StemCategory.category(for: trk.name, role: trk.role)
            if cat == .click {
                trk.role = .click
                if norm.frameLength > 100 {
                    uploadedClickBuffers[mutableSong.id] = norm
                    mutableSong.clickSource = defaultClickSourcePreference
                } else if !isStubLoad {
                    mutableSong.clickSource = .generated
                }
            } else if cat == .guide {
                trk.role = .guide
                if norm.frameLength > 100 {
                    uploadedGuideBuffers[mutableSong.id] = norm
                    mutableSong.guideSource = defaultGuideSourcePreference
                } else if !isStubLoad {
                    mutableSong.guideSource = .generated
                }
            }
            if norm.frameLength > 10 {
                trk.duration = Double(norm.frameLength) / norm.format.sampleRate
            }
            if !isStubLoad && trk.waveformPeaks.isEmpty && trk.includeInWaveform {
                trk.waveformPeaks = extractWaveformPeaks(from: norm, samplesCount: 4000)
            }
            sortedTracks.append((trk, norm))
        }
        
        // Ensure Click & Guide exist in setlist song buffers immediately
        let hasClick = sortedTracks.contains(where: { StemCategory.category(for: $0.0.name, role: $0.0.role) == .click })
        let hasGuide = sortedTracks.contains(where: { StemCategory.category(for: $0.0.name, role: $0.0.role) == .guide })
        let masterDur = max(sortedTracks.map { $0.0.duration }.max() ?? 0.0, song.totalDuration > 0 ? song.totalDuration : 240.0)
        let sampleRate = canonicalFormat.sampleRate > 0 ? canonicalFormat.sampleRate : 44100.0
        let initialFrames: AVAudioFrameCount = isStubLoad ? 1 : AVAudioFrameCount(max(1, Int64(round(masterDur * sampleRate))))
        
        if !hasClick && !mutableSong.excludesClickAndGuide {
            mutableSong.clickSource = .generated
            let newClick = StemTrack(name: "Click", role: .click, volume: 0.8, routing: .clickOut)
            newClick.duration = masterDur
            if let silentBuf = AVAudioPCMBuffer(pcmFormat: canonicalFormat, frameCapacity: initialFrames) {
                silentBuf.frameLength = initialFrames
                sortedTracks.append((newClick, silentBuf))
            }
        }
        if !hasGuide && !mutableSong.excludesClickAndGuide {
            mutableSong.guideSource = .generated
            let newGuide = StemTrack(name: "Guide", role: .guide, volume: 0.8, routing: .guideOut)
            newGuide.duration = masterDur
            if let silentBuf = AVAudioPCMBuffer(pcmFormat: canonicalFormat, frameCapacity: initialFrames) {
                silentBuf.frameLength = initialFrames
                sortedTracks.append((newGuide, silentBuf))
            }
        }
        
        sortedTracks.sort { (item1, item2) -> Bool in
            let ord1 = StemCategory.playbackOrder(for: item1.0.name, role: item1.0.role)
            let ord2 = StemCategory.playbackOrder(for: item2.0.name, role: item2.0.role)
            if ord1 != ord2 {
                return ord1 < ord2
            }
            return item1.0.name.localizedStandardCompare(item2.0.name) == .orderedAscending
        }
        songBuffersCache[mutableSong.id] = sortedTracks
        recordTrackMetadataBackup(for: mutableSong.id, tracks: sortedTracks.map { $0.0 })
        if !isStubLoad {
            memoryEvictedSongIds.remove(mutableSong.id)
        }
        let targetIdx = insertIndex.map { max(0, min(currentSetlist.songs.count, $0)) } ?? currentSetlist.songs.count
        if !currentSetlist.songs.isEmpty && currentSongIndex >= 0 && currentSongIndex < currentSetlist.songs.count {
            if !currentSong.title.isEmpty {
                currentSetlist.songs[currentSongIndex] = currentSong
            }
            currentSetlist.songs.insert(mutableSong, at: targetIdx)
            if targetIdx <= currentSongIndex {
                currentSongIndex += 1
            }
        } else {
            currentSetlist.songs.insert(mutableSong, at: targetIdx)
        }
        selectSongInSetlist(at: targetIdx, updateUndoBaseline: false)
        invalidateStaleNextSongSectionGuides()
        reprioritizeTransposeCoordinator()
        warmSongAnnouncementsForActiveWindow()
        markSessionChanged()
    }
    
    /// Creates and appends a Click & Pad setlist item (`Count Off` -> `Click` -> `Ending`) with Click + Guide tracks,
    /// optional linked Ambient Pad, and either armed Infinite Loop or fixed measure count.
    public func addClickAndPadToSetlist(
        name: String,
        bpm: Double,
        timeSignatureNumerator: Int,
        timeSignatureDenominator: Int,
        ambientPadEnabled: Bool,
        padPresetId: String,
        musicalKey: String,
        infiniteLoop: Bool,
        measures: Int,
        fullSongMode: Bool = false,
        at insertIndex: Int? = nil
    ) {
        let safeBpm = max(20.0, min(300.0, bpm))
        let tsNum = max(1, timeSignatureNumerator)
        let tsDen = max(1, timeSignatureDenominator)
        
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let bpmDecimals = Song.tempoDecimalPrecision(for: safeBpm)
        let formattedBpm = Song.formatBPM(safeBpm, decimals: bpmDecimals)
        let finalTitle = trimmedName.isEmpty ? "\(formattedBpm) BPM \(tsNum)/\(tsDen)" : trimmedName
        
        let effectiveInfiniteLoop = fullSongMode ? false : infiniteLoop
        let sections: [SongSection] = fullSongMode
            ? Song.makeClickAndPadFullSongSections(
                bpm: safeBpm,
                timeSignatureNumerator: tsNum,
                timeSignatureDenominator: tsDen
            )
            : Song.makeClickAndPadSections(
                bpm: safeBpm,
                timeSignatureNumerator: tsNum,
                timeSignatureDenominator: tsDen,
                infiniteLoop: effectiveInfiniteLoop,
                measures: measures
            )
        let totalDur = sections.last?.endTime ?? 0.0
        
        let newSong = Song(
            title: finalTitle,
            artist: "",
            bpm: safeBpm,
            originalBPM: safeBpm,
            timeSignatureNumerator: tsNum,
            timeSignatureDenominator: tsDen,
            musicalKey: ambientPadEnabled ? musicalKey : "",
            sections: sections,
            defaultSections: sections,
            transitionType: .stayInSong,
            continuePad: ambientPadEnabled,
            endFadeOutEnabled: false,
            fadeEndSectionEnabled: false,
            startPadWithSong: ambientPadEnabled,
            padPresetId: padPresetId,
            artworkData: nil,
            clickSource: .generated,
            guideSource: .generated,
            guideVoice: GuideVoice.defaultVoice,
            clickSound: ClickSoundType.defaultSound,
            usesDefaultClickSound: true,
            usesDefaultGuideVoice: true,
            guideCountInEnabled: true,
            autoInfiniteLoop: effectiveInfiniteLoop
        )
        
        let canonicalFormat = getCanonicalProcessingFormat()
        let sr = canonicalFormat.sampleRate > 0 ? canonicalFormat.sampleRate : 44100.0
        let totalFrames = AVAudioFrameCount(max(1, Int64(round(totalDur * sr))))
        var initialTracks: [(StemTrack, AVAudioPCMBuffer)] = []
        
        let clickTrack = StemTrack(name: "Click", role: .click, volume: 0.8, routing: .clickOut)
        clickTrack.duration = totalDur
        if let clickBuf = AVAudioPCMBuffer(pcmFormat: canonicalFormat, frameCapacity: totalFrames) {
            clickBuf.frameLength = totalFrames
            initialTracks.append((clickTrack, clickBuf))
        }
        
        let guideTrack = StemTrack(name: "Guide", role: .guide, volume: 0.8, routing: .guideOut)
        guideTrack.duration = totalDur
        if let guideBuf = AVAudioPCMBuffer(pcmFormat: canonicalFormat, frameCapacity: totalFrames) {
            guideBuf.frameLength = totalFrames
            initialTracks.append((guideTrack, guideBuf))
        }
        
        if !currentSong.title.isEmpty && !tracks.isEmpty {
            songWaveformCache[currentSong.id] = (masterWaveformPeaks, renderedWaveformImage)
            var currentBuffers: [(StemTrack, AVAudioPCMBuffer)] = []
            currentBuffers.reserveCapacity(tracks.count)
            for track in tracks {
                if let buf = pristineMasterBuffers[track.id] ?? channels[track.id]?.buffer {
                    currentBuffers.append((track, buf))
                }
            }
            songBuffersCache[currentSong.id] = currentBuffers
            recordTrackMetadataBackup(for: currentSong.id, tracks: currentBuffers.map { $0.0 })
        }
        
        songBuffersCache[newSong.id] = initialTracks
        recordTrackMetadataBackup(for: newSong.id, tracks: initialTracks.map { $0.0 })
        memoryEvictedSongIds.remove(newSong.id)
        let targetIdx = insertIndex.map { max(0, min(currentSetlist.songs.count, $0)) } ?? currentSetlist.songs.count
        if !currentSetlist.songs.isEmpty && currentSongIndex >= 0 && currentSongIndex < currentSetlist.songs.count {
            if !currentSong.title.isEmpty {
                currentSetlist.songs[currentSongIndex] = currentSong
            }
            currentSetlist.songs.insert(newSong, at: targetIdx)
            if targetIdx <= currentSongIndex {
                currentSongIndex += 1
            }
        } else {
            currentSetlist.songs.insert(newSong, at: targetIdx)
        }
        selectSongInSetlist(at: targetIdx, updateUndoBaseline: false)
        markSessionChanged()
    }
    
    func tracksForSavingSong(_ song: Song, rawTracks: [StemTrack]) -> [StemTrack] {
        guard song.id == currentSong.id,
              !song.automationPoints.isEmpty,
              !isEditAutomationMode else {
            return rawTracks
        }
        var autoVolIds = Set<UUID>()
        var autoPanIds = Set<UUID>()
        var autoMuteIds = Set<UUID>()
        for pt in song.automationPoints {
            autoVolIds.formUnion(pt.trackFaders.keys)
            autoPanIds.formUnion(pt.trackPans.keys)
            autoMuteIds.formUnion(pt.trackMutes.keys)
        }
        guard !autoVolIds.isEmpty || !autoPanIds.isEmpty || !autoMuteIds.isEmpty else {
            return rawTracks
        }
        return rawTracks.map { trk in
            let copy = StemTrack(
                id: trk.id,
                name: trk.name,
                role: trk.role,
                fileURL: trk.fileURL,
                sourceFileURL: trk.sourceFileURL,
                volume: autoVolIds.contains(trk.id) ? (baseTrackVolumes[trk.id] ?? trk.volume) : trk.volume,
                pan: autoPanIds.contains(trk.id) ? (baseTrackPans[trk.id] ?? trk.pan) : trk.pan,
                isMuted: autoMuteIds.contains(trk.id) ? (baseTrackMutes[trk.id] ?? trk.isMuted) : trk.isMuted,
                isSoloed: trk.isSoloed,
                isSoloSafe: trk.isSoloSafe,
                routing: trk.routing,
                assignedBusName: trk.assignedBusName,
                includeInWaveform: trk.includeInWaveform
            )
            copy.duration = trk.duration
            copy.waveformPeaks = trk.waveformPeaks
            return copy
        }
    }

    private func sanitizedTracksForLibraryMaster(_ rawTracks: [StemTrack]) -> [StemTrack] {
        rawTracks.map { trk in
            let copy = StemTrack(
                id: trk.id,
                name: trk.name,
                role: trk.role,
                fileURL: trk.fileURL,
                sourceFileURL: trk.sourceFileURL,
                volume: 0.80,
                pan: 0.0,
                isMuted: false,
                isSoloed: false,
                isSoloSafe: false,
                routing: trk.routing,
                assignedBusName: trk.assignedBusName,
                includeInWaveform: trk.includeInWaveform
            )
            copy.duration = trk.duration
            copy.waveformPeaks = trk.waveformPeaks
            return copy
        }
    }

    internal func sanitizedSongForLibraryMaster(_ song: Song) -> Song {
        var exportSong = song
        let targetDefaultSections = !song.defaultSections.isEmpty ? song.defaultSections : song.sections
        exportSong.defaultSections = targetDefaultSections
        let origBPM = song.originalBPM > 0 ? song.originalBPM : song.bpm
        exportSong.defaultMidiCues = projectedDefaultMIDICuesForLibraryMaster(
            from: song.sections,
            sourceMidiCues: song.midiCues,
            onto: targetDefaultSections,
            preservingExistingDefaultCues: song.defaultMidiCues,
            bpm: origBPM,
            timeSignatureNumerator: song.timeSignatureNumerator,
            timeSignatureDenominator: song.timeSignatureDenominator
        )
        if song.activeArrangementId == nil && song.isCurrentSectionsMatchingDefault {
            exportSong.defaultDirectionalCues = song.directionalCues
            exportSong.defaultAutomationPoints = song.automationPoints
            exportSong.defaultSmpteCue = song.smpteCue
        }
        exportSong.resetToCleanLibraryDefault(preserveDefaultCues: true)
        return exportSong
    }

    private func mergeExistingLibraryArrangements(into exportSong: inout Song, existingPackageURL url: URL) {
        let jsonURL = url.appendingPathComponent("song.json")
        guard FileManager.default.fileExists(atPath: jsonURL.path),
              let data = try? Data(contentsOf: jsonURL),
              let existingMeta = try? JSONDecoder().decode(SongPackageMetadata.self, from: data),
              !existingMeta.savedArrangements.isEmpty else {
            return
        }

        for diskArr in existingMeta.savedArrangements {
            let normName = diskArr.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let idx = exportSong.savedArrangements.firstIndex(where: {
                $0.id == diskArr.id || (!normName.isEmpty && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == normName)
            }) {
                if (exportSong.savedArrangements[idx].trackMixStates ?? []).isEmpty,
                   let mix = diskArr.trackMixStates, !mix.isEmpty {
                    exportSong.savedArrangements[idx].trackMixStates = mix
                }
                if exportSong.savedArrangements[idx].automationPoints.isEmpty,
                   !diskArr.automationPoints.isEmpty {
                    exportSong.savedArrangements[idx].automationPoints = diskArr.automationPoints
                }
                if exportSong.savedArrangements[idx].clickGuideState == nil {
                    exportSong.savedArrangements[idx].clickGuideState = diskArr.clickGuideState
                }
                if exportSong.savedArrangements[idx].padTransitionState == nil {
                    exportSong.savedArrangements[idx].padTransitionState = diskArr.padTransitionState
                }
            } else {
                exportSong.savedArrangements.append(diskArr)
            }
        }
    }

    public func saveCurrentSongPackage(
        to url: URL,
        asDirectoryPackage: Bool = true,
        sanitizeForLibraryMaster: Bool = false,
        preserveExistingLibraryArrangements: Bool = true
    ) throws {
        var buffers: [UUID: AVAudioPCMBuffer] = [:]
        for track in tracks {
            if Self.isClickTrack(track), let upClick = uploadedClickBuffers[currentSong.id], upClick.frameLength > 100 {
                buffers[track.id] = upClick
            } else if Self.isGuideTrack(track), let upGuide = uploadedGuideBuffers[currentSong.id], upGuide.frameLength > 100 {
                buffers[track.id] = upGuide
            } else if let buf = pristineMasterBuffers[track.id] ?? channels[track.id]?.buffer {
                buffers[track.id] = buf
            }
        }
        var exportSong = sanitizeForLibraryMaster ? sanitizedSongForLibraryMaster(currentSong) : currentSong
        if sanitizeForLibraryMaster && preserveExistingLibraryArrangements {
            mergeExistingLibraryArrangements(into: &exportSong, existingPackageURL: url)
        }
        let saveTracks = sanitizeForLibraryMaster
            ? sanitizedTracksForLibraryMaster(tracks)
            : tracksForSavingSong(exportSong, rawTracks: tracks)
        let transposedBuffers = sanitizeForLibraryMaster ? nil : cachedTransformedBuffers(for: currentSong)
        try PlaybackFileManager.shared.exportSongPackage(
            song: exportSong,
            tracks: saveTracks,
            buffers: buffers,
            transposedBuffers: transposedBuffers,
            to: url,
            asDirectoryPackage: asDirectoryPackage
        )
    }
    
    public func exportSongPackage(
        forSongIndex index: Int?,
        to url: URL,
        asDirectoryPackage: Bool = true,
        sanitizeForLibraryMaster: Bool = false,
        preserveExistingLibraryArrangements: Bool = true
    ) throws {
        let s = (index != nil && index! >= 0 && index! < currentSetlist.songs.count) ? currentSetlist.songs[index!] : currentSong
        if s.id == currentSong.id && !tracks.isEmpty {
            try saveCurrentSongPackage(
                to: url,
                asDirectoryPackage: asDirectoryPackage,
                sanitizeForLibraryMaster: sanitizeForLibraryMaster,
                preserveExistingLibraryArrangements: preserveExistingLibraryArrangements
            )
            return
        }
        let cached = songBuffersCache[s.id] ?? []
        let songTracks = cached.map { $0.track }
        var buffersDict: [UUID: AVAudioPCMBuffer] = [:]
        for item in cached {
            if Self.isClickTrack(item.track), let upClick = uploadedClickBuffers[s.id], upClick.frameLength > 100 {
                buffersDict[item.track.id] = upClick
            } else if Self.isGuideTrack(item.track), let upGuide = uploadedGuideBuffers[s.id], upGuide.frameLength > 100 {
                buffersDict[item.track.id] = upGuide
            } else {
                buffersDict[item.track.id] = item.buffer
            }
        }
        var exportSong = sanitizeForLibraryMaster ? sanitizedSongForLibraryMaster(s) : s
        if sanitizeForLibraryMaster && preserveExistingLibraryArrangements {
            mergeExistingLibraryArrangements(into: &exportSong, existingPackageURL: url)
        }
        let saveTracks = sanitizeForLibraryMaster ? sanitizedTracksForLibraryMaster(songTracks) : songTracks
        let transposedBuffers = sanitizeForLibraryMaster ? nil : cachedTransformedBuffers(for: s)
        try PlaybackFileManager.shared.exportSongPackage(
            song: exportSong,
            tracks: saveTracks,
            buffers: buffersDict,
            transposedBuffers: transposedBuffers,
            to: url,
            asDirectoryPackage: asDirectoryPackage
        )
    }
    
    public func importSongPackage(from url: URL, configuredWith overrideSong: Song? = nil, at insertIndex: Int? = nil) throws {
        let canonicalFormat = getCanonicalProcessingFormat()
        let fast = try PlaybackFileManager.shared.loadSongMetadataFast(from: url, canonicalFormat: canonicalFormat)
        importPreloadedSongPackage(fast, sourceURL: url, configuredWith: overrideSong, at: insertIndex)
    }

    /// Loads song metadata off `@MainActor` (deferring evicted cloud sidecars) and imports it into the setlist cleanly.
    public func importSongPackageAsync(from url: URL, configuredWith overrideSong: Song? = nil, at insertIndex: Int? = nil) async throws {
        let canonicalFormat = getCanonicalProcessingFormat()
        let fast = try await Task.detached(priority: .userInitiated) {
            try PlaybackFileManager.shared.loadSongMetadataFast(
                from: url,
                canonicalFormat: canonicalFormat,
                deferCloudSidecars: true
            )
        }.value
        importPreloadedSongPackage(fast, sourceURL: url, configuredWith: overrideSong, at: insertIndex)
    }

    private func importPreloadedSongPackage(
        _ fast: PlaybackFileManager.FastHydratedSong,
        sourceURL url: URL,
        configuredWith overrideSong: Song? = nil,
        at insertIndex: Int? = nil
    ) {
        let canonicalFormat = getCanonicalProcessingFormat()

        let targetOverride = overrideSong
        func applyOverrides(to s: inout Song) {
            guard let ov = targetOverride else { return }
            s.savedArrangements = ov.savedArrangements
            s.activeArrangementId = ov.activeArrangementId
            s.sections = ov.sections
            s.padPresetId = ov.padPresetId
            s.continuePad = ov.continuePad
            s.continueClick = ov.continueClick
            s.cueNextSongSection = ov.cueNextSongSection
            s.announceSongEnabled = ov.announceSongEnabled
            s.endFadeOutEnabled = ov.endFadeOutEnabled
            s.fadeEndSectionEnabled = ov.fadeEndSectionEnabled
            s.startPadWithSong = ov.startPadWithSong
            s.padIntroOutroOnly = ov.padIntroOutroOnly
            s.transitionType = ov.transitionType
            s.proPresenterPlaylist = ov.proPresenterPlaylist
            s.proPresenterPlaylistItem = ov.proPresenterPlaylistItem
            s.excludesClickAndGuide = ov.excludesClickAndGuide
            s.chart = ov.chart
            s.chartPdfData = ov.chartPdfData
            s.skipInJellyCharts = ov.skipInJellyCharts
            s.midiCues = ov.midiCues
            s.directionalCues = ov.directionalCues
            s.automationPoints = ov.automationPoints
            s.smpteCue = ov.smpteCue
            s.clickSource = ov.clickSource
            s.guideSource = ov.guideSource
            s.clickSound = ov.clickSound
            s.guideVoice = ov.guideVoice
            s.guideFallbackVoice = ov.guideFallbackVoice
            s.clickAccentEnabled = ov.clickAccentEnabled
            s.clickQuarterEnabled = ov.clickQuarterEnabled
            s.clickEighthEnabled = ov.clickEighthEnabled
            s.clickSixteenthEnabled = ov.clickSixteenthEnabled
            s.clickAccentVolume = ov.clickAccentVolume
            s.clickQuarterVolume = ov.clickQuarterVolume
            s.clickEighthVolume = ov.clickEighthVolume
            s.clickSixteenthVolume = ov.clickSixteenthVolume
            s.guideCountInEnabled = ov.guideCountInEnabled
            s.speakDirectionalCuesOnUploadedGuide = ov.speakDirectionalCuesOnUploadedGuide
            s.guideSectionsEnabled = ov.guideSectionsEnabled
            s.guideSectionsVolume = ov.guideSectionsVolume
            s.guideDirectionsEnabled = ov.guideDirectionsEnabled
            s.guideDirectionsVolume = ov.guideDirectionsVolume
            s.guideFallbackEnabled = ov.guideFallbackEnabled
            s.guideFallbackVolume = ov.guideFallbackVolume
            if ov.activeArrangementId == nil {
                s.transposeSemitones = ov.transposeSemitones
            }
        }

        func applyImportedArrangementMix(for targetSong: Song) {
            let isActive = (targetSong.id == self.currentSong.id)
            if let arrId = targetSong.activeArrangementId,
               let arr = targetSong.savedArrangements.first(where: { $0.id == arrId }),
               let mixStates = arr.trackMixStates {
                self.applyTrackMixStates(mixStates, to: targetSong, isActiveSong: isActive, resetToDefaultIfNil: false)
            } else {
                self.applyTrackMixStates(nil, to: targetSong, isActiveSong: isActive, resetToDefaultIfNil: true)
            }
            if isActive {
                self.updateMatrix()
                self.syncMixState()
                self.rebuildCachedActiveAutomation()
                self.captureBaseMixSnapshot()
            }
        }

        let needsKeyOrTempoOverride: Bool = {
            guard let ov = targetOverride else { return false }
            return ov.transposeSemitones != fast.song.transposeSemitones
                || ov.preserveVocalFormants != fast.song.preserveVocalFormants
                || abs(ov.bpm - fast.song.bpm) > 0.005
        }()

        // Fast path: if this song is already in the setlist with hydrated buffers in RAM, clone immediately.
        if let existingSong = currentSetlist.songs.first(where: { $0.id == fast.song.id || $0.sourceSongId == fast.song.id }),
           let sharedTracks = sharedBuffersForDuplicatingSong(existingSong) {
            if let cleanup = fast.cleanupFolder {
                try? FileManager.default.removeItem(at: cleanup)
            }
            var song = fast.song
            song.sourceSongId = fast.song.id
            song.id = UUID()
            applyOverrides(to: &song)
            addSongToSetlist(song: song, loadedTracks: sharedTracks, at: insertIndex)
            let newIndex = currentSongIndex
            if newIndex >= 0 && newIndex < currentSetlist.songs.count {
                applyImportedArrangementMix(for: currentSetlist.songs[newIndex])
            }
            if let ov = targetOverride, needsKeyOrTempoOverride, newIndex >= 0 {
                setKeyAndTempo(
                    semitones: ov.transposeSemitones,
                    preserveVocalFormants: ov.preserveVocalFormants,
                    tempoBPM: ov.bpm,
                    forSongIndex: newIndex
                )
            }
            return
        }

        // Progressive 2-stage load: add song card & metadata immediately, then download/decode stems in background.
        var song = fast.song
        applyOverrides(to: &song)
        addSongToSetlist(song: song, loadedTracks: fast.stubTracks, at: insertIndex)
        let newIndex = currentSongIndex
        let targetSongId = (newIndex >= 0 && newIndex < currentSetlist.songs.count) ? currentSetlist.songs[newIndex].id : song.id
        if newIndex >= 0 && newIndex < currentSetlist.songs.count {
            applyImportedArrangementMix(for: currentSetlist.songs[newIndex])
        }

        let isCloudOrigin = LibraryBrowserManager.isURLInCloudLibrary(url)
            || !LibraryBrowserManager.checkIsDownloaded(at: url)
            || fast.metadata.tracks.contains { $0.relativeAudioPath.hasPrefix("cloudstems/") }
        let needsDownload = isCloudOrigin && fast.metadata.tracks.contains {
            !$0.relativeAudioPath.isEmpty && !PlaybackFileManager.shared.hasValidCachedStem(for: $0.id)
        }
        if needsDownload {
            setSongCloudTransferState(.downloading(progress: 0.0), for: targetSongId)
        }

        let generation = sessionHydrationGeneration
        let songEntry = fast.metadata
        let ovSnapshot = targetOverride
        let initialOverride: (transposeSemitones: Int, bpm: Double)? = ovSnapshot.map { ($0.transposeSemitones, $0.bpm) }
        songHydrationDescriptors[targetSongId] = SongHydrationDescriptor(
            songEntry: songEntry,
            songIndex: 0,
            rootFolder: fast.rootFolder,
            keepInRAM: true,
            canonicalFormat: canonicalFormat,
            isSessionSong: false,
            hydratedAudioTrackIds: [],
            retainedTracks: [],
            retainedTransposed: [:],
            overrideSnapshot: initialOverride,
            needsKeyOrTempoOverride: needsKeyOrTempoOverride
        )

        Task.detached(priority: .userInitiated) { [weak self, fast, canonicalFormat, generation, targetSongId, songEntry, needsDownload, needsKeyOrTempoOverride, ovSnapshot] in
            defer {
                if let cleanup = fast.cleanupFolder {
                    try? FileManager.default.removeItem(at: cleanup)
                }
            }

            if fast.needsArchiveExtraction {
                do {
                    try PlaybackFileManager.shared.extractFullArchiveForHydration(
                        archiveURL: fast.sourceURL,
                        toFolderURL: fast.rootFolder
                    )
                } catch {
                    PeanutButterLog.storage.error("Failed extracting song package \(fast.sourceURL.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }

            if Task.isCancelled || self?.isSongDownloadCancelled(targetSongId) == true { return }

            // Preload deferred cloud sidecars (peaks, artwork, charts) off-main
            let sidecarPeaks = PlaybackFileManager.shared.loadPeaksSidecarMap(
                from: fast.rootFolder,
                triggerDownload: true,
                timeout: 8.0,
                isCancelled: { [weak self] in
                    Task.isCancelled || (self?.isSongDownloadCancelled(targetSongId) ?? true)
                }
            )
            var deferredArt: Data? = nil
            if songEntry.artworkData == nil {
                let artURL = fast.rootFolder.appendingPathComponent("artwork.png")
                if PlaybackFileManager.cloudItemOrPlaceholderExists(at: artURL) {
                    deferredArt = LibraryBrowserManager.coordinateReadSmallCloudFile(at: artURL, timeout: 8.0)
                }
            }
            let deferredCharts = PlaybackFileManager.shared.readChartVariantSidecars(meta: songEntry, from: fast.rootFolder)
            if !sidecarPeaks.isEmpty || deferredArt != nil || !deferredCharts.isEmpty {
                let loadedArt = deferredArt
                await MainActor.run { [weak self] in
                    guard let self = self, self.sessionHydrationGeneration == generation else { return }
                    if !sidecarPeaks.isEmpty {
                        self.applyPreloadedPeaksToSong(songId: targetSongId, peaksByTrackId: sidecarPeaks)
                    }
                    if let sIdx = self.currentSetlist.songs.firstIndex(where: { $0.id == targetSongId }) {
                        if let art = loadedArt, self.currentSetlist.songs[sIdx].artworkData == nil {
                            self.currentSetlist.songs[sIdx].artworkData = art
                            if self.currentSong.id == targetSongId {
                                self.currentSong.artworkData = art
                            }
                        }
                        if !deferredCharts.isEmpty && self.currentSetlist.songs[sIdx].chartVariants.isEmpty {
                            self.currentSetlist.songs[sIdx].chartVariants = deferredCharts
                            if self.currentSong.id == targetSongId {
                                self.currentSong.chartVariants = deferredCharts
                            }
                        }
                    }
                }
            }

            let expectedAudioTrackIds = Set(songEntry.tracks.filter { !$0.relativeAudioPath.isEmpty }.map { $0.id })
            let expectedAudioTrackCount = expectedAudioTrackIds.count
            var hydratedIds = Set<UUID>()
            var retainedByTrackId: [UUID: (StemTrack, AVAudioPCMBuffer)] = [:]
            var decodedTransposed: [UUID: AVAudioPCMBuffer] = [:]

            let useCompactInt16Import = await MainActor.run { [weak self] in
                self?.shouldUseCompactInt16Buffers ?? false
            }
            for attempt in 0..<5 {
                if Task.isCancelled || self?.isSongDownloadCancelled(targetSongId) == true { return }
                let res = PlaybackFileManager.shared.decodeSongEntryAudioWithStatus(
                    songEntry: songEntry,
                    rootFolder: fast.rootFolder,
                    canonicalFormat: canonicalFormat,
                    compactInt16: useCompactInt16Import,
                    alreadyHydratedTrackIds: hydratedIds,
                    isCancelled: { [weak self] in
                        Task.isCancelled || (self?.isSongDownloadCancelled(targetSongId) ?? true)
                    },
                    progressHandler: needsDownload ? { [weak self] done, total in
                        let frac = total > 0 ? Double(done) / Double(total) : 1.0
                        Task { @MainActor [weak self] in
                            guard let self = self,
                                  self.sessionHydrationGeneration == generation,
                                  !self.cancelledDownloadSongIds.contains(targetSongId) else { return }
                            if case .unpacking = self.songCloudTransferStates[targetSongId] { return }
                            self.setSongCloudTransferState(.downloading(progress: frac), for: targetSongId)
                        }
                    } : nil,
                    stageProgressHandler: needsDownload ? { [weak self] stage in
                        let nextState: SongCloudTransferState
                        switch stage {
                        case .downloading(let frac):
                            nextState = .downloading(progress: frac)
                        case .unpacking(let frac):
                            nextState = .unpacking(progress: frac)
                        }
                        Task { @MainActor [weak self] in
                            guard let self = self,
                                  self.sessionHydrationGeneration == generation,
                                  !self.cancelledDownloadSongIds.contains(targetSongId) else { return }
                            self.setSongCloudTransferState(nextState, for: targetSongId)
                        }
                    } : nil
                )
                for item in res.tracks {
                    let tid = item.0.id
                    if !hydratedIds.contains(tid) {
                        retainedByTrackId[tid] = item
                    }
                }
                for (tid, buf) in res.transposedBuffers {
                    decodedTransposed[tid] = buf
                }
                hydratedIds.formUnion(res.hydratedAudioTrackIds)
                if hydratedIds.count >= expectedAudioTrackCount || attempt == 4 {
                    break
                }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }

            if Task.isCancelled || self?.isSongDownloadCancelled(targetSongId) == true { return }
            let finalDecodedTracks = songEntry.tracks.compactMap { retainedByTrackId[$0.id] }
            let finalDecodedTransposed = decodedTransposed
            let finalHydratedIds = hydratedIds
            let missingCount = max(0, expectedAudioTrackCount - finalHydratedIds.count)

            await MainActor.run { [weak self] in
                guard let self = self,
                      self.sessionHydrationGeneration == generation,
                      !Task.isCancelled,
                      !self.cancelledDownloadSongIds.contains(targetSongId) else { return }
                if missingCount > 0 {
                    self.songHydrationDescriptors[targetSongId]?.hydratedAudioTrackIds = finalHydratedIds
                    self.songHydrationDescriptors[targetSongId]?.retainedTracks = finalDecodedTracks
                    self.songHydrationDescriptors[targetSongId]?.retainedTransposed = finalDecodedTransposed
                    self.setSongCloudTransferState(
                        .failed(missingCount: missingCount, message: "Could not download \(missingCount) audio stem\(missingCount == 1 ? "" : "s")."),
                        for: targetSongId
                    )
                } else {
                    self.setSongCloudTransferState(nil, for: targetSongId)
                    self.songHydrationDescriptors.removeValue(forKey: targetSongId)
                }
                self.applyHydratedSongAudioBuffers(
                    songId: targetSongId,
                    decodedTracks: finalDecodedTracks,
                    decodedTransposed: finalDecodedTransposed,
                    canonicalFormat: canonicalFormat
                )
                if let idx = self.currentSetlist.songs.firstIndex(where: { $0.id == targetSongId }) {
                    let hydratedSong = self.currentSetlist.songs[idx]
                    let isActive = (hydratedSong.id == self.currentSong.id)
                    if let arrId = hydratedSong.activeArrangementId,
                       let arr = hydratedSong.savedArrangements.first(where: { $0.id == arrId }),
                       let mixStates = arr.trackMixStates {
                        self.applyTrackMixStates(mixStates, to: hydratedSong, isActiveSong: isActive, resetToDefaultIfNil: false)
                    } else if ovSnapshot != nil {
                        self.applyTrackMixStates(nil, to: hydratedSong, isActiveSong: isActive, resetToDefaultIfNil: true)
                    }
                    if isActive {
                        self.updateMatrix()
                        self.syncMixState()
                    }
                }
                if let ov = ovSnapshot, needsKeyOrTempoOverride,
                   let idx = self.currentSetlist.songs.firstIndex(where: { $0.id == targetSongId }) {
                    self.setKeyAndTempo(
                        semitones: ov.transposeSemitones,
                        preserveVocalFormants: ov.preserveVocalFormants,
                        tempoBPM: ov.bpm,
                        forSongIndex: idx
                    )
                }
            }
        }
    }

    func sharedBuffersForDuplicatingSong(_ existingSong: Song) -> [(StemTrack, AVAudioPCMBuffer)]? {
        if downloadingSongProgress[existingSong.id] != nil {
            return nil
        }
        if existingSong.id == currentSong.id && !tracks.isEmpty {
            var result: [(StemTrack, AVAudioPCMBuffer)] = []
            result.reserveCapacity(tracks.count)
            var hasHydratedStem = false
            for trk in tracks {
                if let buf = pristineMasterBuffers[trk.id] ?? channels[trk.id]?.buffer {
                    if !Self.isClickOrGuideTrack(trk) && buf.frameLength > 100 {
                        hasHydratedStem = true
                    }
                    result.append((trk.cloneWithNewId(), buf))
                }
            }
            return (hasHydratedStem && !result.isEmpty) ? result : nil
        }
        rehydrateEvictedSongBuffersIfNeeded(for: existingSong)
        if let cached = songBuffersCache[existingSong.id], !cached.isEmpty {
            let hasHydratedStem = cached.contains { !Self.isClickOrGuideTrack($0.track) && $0.buffer.frameLength > 100 }
            guard hasHydratedStem else { return nil }
            return cached.map { ($0.track.cloneWithNewId(), $0.buffer) }
        }
        return nil
    }
    
    public func saveSession(
        to url: URL,
        recordAsLastSession: Bool = true,
        asDirectoryPackage: Bool = true,
        associatedSessionPath: String? = nil,
        changeDescription: String? = nil,
        revisionId: UUID? = nil
    ) throws {
        if currentSongIndex >= 0 && currentSongIndex < currentSetlist.songs.count && !currentSong.title.isEmpty {
            ensureCuesTaggedToSections(in: &currentSong)
            currentSetlist.songs[currentSongIndex] = currentSong
        }
        if !currentSong.title.isEmpty && !tracks.isEmpty {
            var currentBuffers: [(StemTrack, AVAudioPCMBuffer)] = []
            for track in tracks {
                if let buf = pristineMasterBuffers[track.id] ?? channels[track.id]?.buffer {
                    currentBuffers.append((track, buf))
                }
            }
            songBuffersCache[currentSong.id] = currentBuffers
            recordTrackMetadataBackup(for: currentSong.id, tracks: currentBuffers.map { $0.0 })
        }
        
        var allSongsData: [(song: Song, tracks: [StemTrack], buffers: [UUID: AVAudioPCMBuffer])] = []
        for song in currentSetlist.songs {
            let cached = songBuffersCache[song.id] ?? []
            let songTracks = tracksForSavingSong(song, rawTracks: cached.map { $0.track })
            var buffersDict: [UUID: AVAudioPCMBuffer] = [:]
            for item in cached {
                if Self.isClickTrack(item.track), let upClick = uploadedClickBuffers[song.id], upClick.frameLength > 100 {
                    buffersDict[item.track.id] = upClick
                } else if Self.isGuideTrack(item.track), let upGuide = uploadedGuideBuffers[song.id], upGuide.frameLength > 100 {
                    buffersDict[item.track.id] = upGuide
                } else {
                    buffersDict[item.track.id] = item.buffer
                }
            }
            allSongsData.append((song: song, tracks: songTracks, buffers: buffersDict))
        }

        let isAutoSave = (url.standardizedFileURL == autoSaveSessionURL.standardizedFileURL)
        let effectiveRevisionId = isAutoSave ? currentSessionLoadedRevisionId : (revisionId ?? UUID())
        if !isAutoSave, let revId = effectiveRevisionId {
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    _ = acknowledgedCloudRevisionIds.insert(revId)
                }
            } else {
                DispatchQueue.main.async { [weak self] in
                    self?.acknowledgedCloudRevisionIds.insert(revId)
                }
            }
        }
        
        try PlaybackFileManager.shared.exportSession(
            setlist: currentSetlist,
            currentSongIndex: currentSongIndex,
            allSongsData: allSongsData,
            transposedBuffersMap: songTransposedBuffersCache.mapValues { ($0.semitones, $0.buffers) },
            to: url,
            asDirectoryPackage: asDirectoryPackage,
            associatedSessionPath: associatedSessionPath,
            changeDescription: changeDescription,
            revisionId: effectiveRevisionId
        )
        if !isAutoSave {
            let savedModDate = LibraryBrowserManager.packageModificationDate(at: url)
            if recordAsLastSession {
                currentSessionURL = url
                currentSessionLoadedModDate = max(currentSessionLoadedModDate ?? .distantPast, savedModDate)
                UserDefaults.standard.set(url.path, forKey: "Playback_LastSessionPath")
                if url.standardizedFileURL != autoSaveSessionURL.standardizedFileURL {
                    do {
                        try PlaybackFileManager.shared.exportSession(
                            setlist: currentSetlist,
                            currentSongIndex: currentSongIndex,
                            allSongsData: allSongsData,
                            transposedBuffersMap: songTransposedBuffersCache.mapValues { ($0.semitones, $0.buffers) },
                            to: autoSaveSessionURL,
                            asDirectoryPackage: true,
                            associatedSessionPath: url.path,
                            revisionId: effectiveRevisionId
                        )
                    } catch {
                        PeanutButterLog.storage.error("Failed syncing AutoSave mirror session: \(error.localizedDescription, privacy: .public)")
                    }
                }
            } else {
                currentSessionLoadedModDate = max(currentSessionLoadedModDate ?? .distantPast, savedModDate)
            }
            if let revId = effectiveRevisionId {
                if Thread.isMainThread {
                    MainActor.assumeIsolated {
                        clearSaveAndCloudUpdateIndicators(revisionId: revId, targetURLs: [url])
                    }
                } else {
                    DispatchQueue.main.async { [weak self] in
                        self?.clearSaveAndCloudUpdateIndicators(revisionId: revId, targetURLs: [url])
                    }
                }
            }
            if LibraryBrowserManager.shared.isURLInCloudLibrary(url),
               let cloudRoot = LibraryBrowserManager.shared.cloudRootURL {
                JellyCloudMirror.shared.mirrorSetlistAsync(currentSetlist, cloudRoot: cloudRoot)
            }
        }
    }
    
    public func saveSessionAsync(
        to url: URL,
        recordAsLastSession: Bool = true,
        asDirectoryPackage: Bool = true,
        associatedSessionPath: String? = nil,
        changeDescription: String? = nil,
        revisionId: UUID? = nil
    ) async throws {
        if currentSongIndex >= 0 && currentSongIndex < currentSetlist.songs.count && !currentSong.title.isEmpty {
            ensureCuesTaggedToSections(in: &currentSong)
            currentSetlist.songs[currentSongIndex] = currentSong
        }
        if !currentSong.title.isEmpty && !tracks.isEmpty {
            var currentBuffers: [(StemTrack, AVAudioPCMBuffer)] = []
            for track in tracks {
                if let buf = pristineMasterBuffers[track.id] ?? channels[track.id]?.buffer {
                    currentBuffers.append((track, buf))
                }
            }
            songBuffersCache[currentSong.id] = currentBuffers
            recordTrackMetadataBackup(for: currentSong.id, tracks: currentBuffers.map { $0.0 })
        }

        let setlistSnapshot = currentSetlist
        let songIndexSnapshot = currentSongIndex
        var allSongsData: [(song: Song, tracks: [StemTrack], buffers: [UUID: AVAudioPCMBuffer])] = []
        for song in setlistSnapshot.songs {
            let cached = songBuffersCache[song.id] ?? []
            let songTracks = tracksForSavingSong(song, rawTracks: cached.map { $0.track })
            var buffersDict: [UUID: AVAudioPCMBuffer] = [:]
            for item in cached {
                if Self.isClickTrack(item.track), let upClick = uploadedClickBuffers[song.id], upClick.frameLength > 100 {
                    buffersDict[item.track.id] = upClick
                } else if Self.isGuideTrack(item.track), let upGuide = uploadedGuideBuffers[song.id], upGuide.frameLength > 100 {
                    buffersDict[item.track.id] = upGuide
                } else {
                    buffersDict[item.track.id] = item.buffer
                }
            }
            allSongsData.append((song: song, tracks: songTracks, buffers: buffersDict))
        }
        let transposedSnapshot = songTransposedBuffersCache.mapValues { ($0.semitones, $0.buffers) }
        let autoSaveURL = autoSaveSessionURL
        let isAutoSave = (url.standardizedFileURL == autoSaveURL.standardizedFileURL)
        let effectiveRevisionId = isAutoSave ? currentSessionLoadedRevisionId : (revisionId ?? UUID())

        if !isAutoSave {
            await MainActor.run {
                self.isSavingSession = true
                if let revId = effectiveRevisionId {
                    _ = self.acknowledgedCloudRevisionIds.insert(revId)
                }
            }
        }

        // Wrap non-Sendable AVAudioPCMBuffer snapshots cleanly for off-main export
        struct ExportPayload: @unchecked Sendable {
            let setlist: Setlist
            let currentSongIndex: Int
            let allSongsData: [(song: Song, tracks: [StemTrack], buffers: [UUID: AVAudioPCMBuffer])]
            let transposedBuffersMap: [UUID: (semitones: Int, buffers: [UUID: AVAudioPCMBuffer])]
        }
        let payload = ExportPayload(
            setlist: setlistSnapshot,
            currentSongIndex: songIndexSnapshot,
            allSongsData: allSongsData,
            transposedBuffersMap: transposedSnapshot
        )

        do {
            try await Task.detached(priority: .userInitiated) {
                try PlaybackFileManager.shared.exportSession(
                    setlist: payload.setlist,
                    currentSongIndex: payload.currentSongIndex,
                    allSongsData: payload.allSongsData,
                    transposedBuffersMap: payload.transposedBuffersMap,
                    to: url,
                    asDirectoryPackage: asDirectoryPackage,
                    associatedSessionPath: associatedSessionPath,
                    changeDescription: changeDescription,
                    revisionId: effectiveRevisionId
                )
            }.value
        } catch {
            if !isAutoSave {
                await MainActor.run {
                    self.isSavingSession = false
                }
            }
            throw error
        }

        if !isAutoSave {
            let savedModDate = LibraryBrowserManager.packageModificationDate(at: url)
            await MainActor.run {
                self.isSavingSession = false
                if recordAsLastSession {
                    self.currentSessionURL = url
                    UserDefaults.standard.set(url.path, forKey: "Playback_LastSessionPath")
                }
                self.currentSessionLoadedModDate = max(self.currentSessionLoadedModDate ?? .distantPast, savedModDate)
                if let revId = effectiveRevisionId {
                    self.clearSaveAndCloudUpdateIndicators(revisionId: revId, targetURLs: [url])
                } else {
                    self.hasCloudSetlistUpdate = false
                    self.markSessionSaved()
                }
            }
            if recordAsLastSession && url.standardizedFileURL != autoSaveURL.standardizedFileURL {
                Task.detached(priority: .utility) {
                    do {
                        try PlaybackFileManager.shared.exportSession(
                            setlist: payload.setlist,
                            currentSongIndex: payload.currentSongIndex,
                            allSongsData: payload.allSongsData,
                            transposedBuffersMap: payload.transposedBuffersMap,
                            to: autoSaveURL,
                            asDirectoryPackage: true,
                            associatedSessionPath: url.path,
                            changeDescription: changeDescription,
                            revisionId: effectiveRevisionId
                        )
                    } catch {
                        PeanutButterLog.storage.error("Failed syncing AutoSave mirror session: \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
            if LibraryBrowserManager.shared.isURLInCloudLibrary(url),
               let cloudRoot = LibraryBrowserManager.shared.cloudRootURL {
                JellyCloudMirror.shared.mirrorSetlistAsync(payload.setlist, cloudRoot: cloudRoot)
            }
        }
    }

    /// Resolves primary + optional Cloud/Local mirror destinations and saves them under a shared revision ID
    /// so both copies carry the identical `lastSavedRevisionId` and `lastSavedByDeviceId`, clearing both dots immediately.
    @MainActor
    public func saveQuickSession(changeDescription: String? = nil) {
        let fallbackName = LibraryBrowserManager.sanitizedPackageFilename(
            currentSetlist.name.isEmpty ? "Untitled Session" : currentSetlist.name,
            ext: "pbsession"
        )
        let library = LibraryBrowserManager.shared
        let primaryURL = currentSessionURL ?? library.setlistsDirectory.appendingPathComponent(fallbackName)
        let sharedRevisionId = UUID()
        acknowledgedCloudRevisionIds.insert(sharedRevisionId)

        Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                try await self.saveSessionAsync(
                    to: primaryURL,
                    changeDescription: changeDescription,
                    revisionId: sharedRevisionId
                )
                self.clearSaveAndCloudUpdateIndicators(revisionId: sharedRevisionId, targetURLs: [primaryURL])
                library.refreshSetlists()
            } catch {
                self.hasUnsavedChanges = true
                PeanutButterLog.storage.error("Quick save failed: \(error.localizedDescription, privacy: .public)")
                self.showAudioDeviceBanner("Save failed: \(error.localizedDescription)")
            }
        }
    }

    public func saveCurrentSession() {
        if currentSessionURL != nil {
            Task { @MainActor [weak self] in
                self?.saveQuickSession()
            }
        } else {
            NotificationCenter.default.post(name: NSNotification.Name("PlaybackSaveSession"), object: nil)
        }
    }
    
    public func loadSession(from url: URL, recordAsLastSession: Bool = true) throws {
        let generation = cancelAllSessionBackgroundTasks()
        
        stop()
        clearAllTracks()
        songBuffersCache.removeAll()
        memoryEvictedSongIds.removeAll()
        songTrackMetadataBackup.removeAll()
        songWaveformCache.removeAll()
        previewWaveformSongIds.removeAll()
        songTransposedBuffersCache.removeAll()
        uploadedClickBuffers.removeAll()
        uploadedGuideBuffers.removeAll()
        generatedClickBuffers.removeAll()
        generatedGuideBuffers.removeAll()
        generatedGuideLoopStates.removeAll()
        guideCueMeterEvents.removeAll()
        lastTransposeSourceBySong.removeAll()
        songAnnouncementCache.removeAll()
        songAnnouncementWarmingKeys.removeAll()
        cancelSongAnnouncement(stopClockIfIdle: false)
        if recordAsLastSession {
            currentSessionURL = url
            currentSessionLoadedModDate = LibraryBrowserManager.packageModificationDate(at: url)
            UserDefaults.standard.set(url.path, forKey: "Playback_LastSessionPath")
        }
        
        let canonicalFormat = getCanonicalProcessingFormat()
        let hydrated = try PlaybackFileManager.shared.loadSessionMetadataFast(
            from: url,
            canonicalFormat: canonicalFormat
        )
        applyHydratedSessionMetadata(
            hydrated: hydrated,
            canonicalFormat: canonicalFormat,
            recordAsLastSession: recordAsLastSession,
            generation: generation
        )
    }

    /// Loads session metadata off the Main Thread so cloud downloads/unzips never freeze the UI,
    /// then applies the hydrated metadata and kicks off background audio hydration on `@MainActor`.
    /// When `inPlace` is `true` and the current setlist is non-empty, keeps existing song cards visible
    /// while loading and reuses already-hydrated audio buffers for unchanged songs.
    public func loadSessionAsync(from url: URL, recordAsLastSession: Bool = true, inPlace: Bool = false) async throws {
        let generation = cancelAllSessionBackgroundTasks()
        let useInPlace = inPlace && !currentSetlist.songs.isEmpty

        if useInPlace {
            isUpdatingSetlistInPlace = true
        } else {
            stop()
            clearAllTracks()
            songBuffersCache.removeAll()
            memoryEvictedSongIds.removeAll()
            songTrackMetadataBackup.removeAll()
            songWaveformCache.removeAll()
            previewWaveformSongIds.removeAll()
            songTransposedBuffersCache.removeAll()
            generatedClickBuffers.removeAll()
            generatedGuideBuffers.removeAll()
            generatedGuideLoopStates.removeAll()
            songAnnouncementCache.removeAll()
            songAnnouncementWarmingKeys.removeAll()
            cancelSongAnnouncement(stopClockIfIdle: false)

            currentSetlist = Setlist(name: url.deletingPathExtension().lastPathComponent, songs: [])
            currentSong = Song(title: "", artist: "", bpm: 120.0, sections: [])
            currentSongIndex = 0
            masterWaveformPeaks = []
            soloWaveformPeaks = nil
            aggregateWaveform = []

            isLoadingSessionMetadata = true
        }
        defer {
            if sessionHydrationGeneration == generation {
                isLoadingSessionMetadata = false
                isUpdatingSetlistInPlace = false
            }
        }

        let canonicalFormat = getCanonicalProcessingFormat()
        let hydrated = try await Task.detached(priority: .userInitiated) {
            try PlaybackFileManager.shared.loadSessionMetadataFast(
                from: url,
                canonicalFormat: canonicalFormat
            )
        }.value

        guard sessionHydrationGeneration == generation else {
            if let cleanup = hydrated.cleanupFolder {
                try? FileManager.default.removeItem(at: cleanup)
            }
            return
        }

        var preservedSongId: UUID? = nil
        var preservedSongIndex: Int? = nil
        var reusableSongBuffers: [UUID: (song: Song, tracks: [(StemTrack, AVAudioPCMBuffer)])]? = nil
        var reusableWaveforms: [UUID: ([Float], NSImage?)]? = nil
        var reusableTransposed: [UUID: (semitones: Int, preserveVocalFormants: Bool, bpmHundredths: Int, keyChangeSignature: String, buffers: [UUID: AVAudioPCMBuffer])]? = nil

        if useInPlace {
            preservedSongId = currentSong.id
            preservedSongIndex = currentSongIndex
            var capturedBuffers: [UUID: (song: Song, tracks: [(StemTrack, AVAudioPCMBuffer)])] = [:]
            for (idx, s) in currentSetlist.songs.enumerated() {
                if idx == currentSongIndex && !tracks.isEmpty {
                    let activePairs: [(StemTrack, AVAudioPCMBuffer)] = tracks.compactMap { trk in
                        guard let buf = pristineMasterBuffers[trk.id] ?? channels[trk.id]?.buffer else { return nil }
                        return (trk, buf)
                    }
                    if !activePairs.isEmpty {
                        capturedBuffers[s.id] = (s, activePairs)
                    }
                } else if let cached = songBuffersCache[s.id], !cached.isEmpty {
                    capturedBuffers[s.id] = (s, cached)
                }
            }
            reusableSongBuffers = capturedBuffers
            var wfs: [UUID: ([Float], NSImage?)] = [:]
            for (songId, wf) in songWaveformCache where !previewWaveformSongIds.contains(songId) && !wf.peaks.isEmpty {
                wfs[songId] = wf
            }
            if !masterWaveformPeaks.isEmpty && !previewWaveformSongIds.contains(currentSong.id) {
                wfs[currentSong.id] = (masterWaveformPeaks, renderedWaveformImage)
            }
            reusableWaveforms = wfs
            reusableTransposed = songTransposedBuffersCache

            stop()
            clearAllTracks()
            songBuffersCache.removeAll()
            memoryEvictedSongIds.removeAll()
            songTrackMetadataBackup.removeAll()
            songWaveformCache.removeAll()
            previewWaveformSongIds.removeAll()
            songTransposedBuffersCache.removeAll()
            generatedClickBuffers.removeAll()
            generatedGuideBuffers.removeAll()
            generatedGuideLoopStates.removeAll()
            songAnnouncementCache.removeAll()
            songAnnouncementWarmingKeys.removeAll()
            cancelSongAnnouncement(stopClockIfIdle: false)
        }

        if recordAsLastSession {
            currentSessionURL = url
            currentSessionLoadedModDate = LibraryBrowserManager.packageModificationDate(at: url)
            UserDefaults.standard.set(url.path, forKey: "Playback_LastSessionPath")
        }

        applyHydratedSessionMetadata(
            hydrated: hydrated,
            canonicalFormat: canonicalFormat,
            recordAsLastSession: recordAsLastSession,
            generation: generation,
            preservedSongId: preservedSongId,
            preservedSongIndex: preservedSongIndex,
            reusableSongBuffers: reusableSongBuffers,
            reusableWaveforms: reusableWaveforms,
            reusableTransposed: reusableTransposed
        )
    }

    /// Launches `loadSessionAsync` owned by the engine so dismissing a popover never interrupts loading.
    public func openSessionInBackground(from url: URL, recordAsLastSession: Bool = true, refreshLibraryAfter: Bool = false, inPlace: Bool = false) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.loadSessionAsync(from: url, recordAsLastSession: recordAsLastSession, inPlace: inPlace)
                if refreshLibraryAfter {
                    LibraryBrowserManager.shared.refreshSetlists()
                }
            } catch {
                PeanutButterLog.storage.error("Failed opening session \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                self.cloudUpdateDownloadGraceByPath.removeValue(forKey: url.standardizedFileURL.path)
                if refreshLibraryAfter {
                    LibraryBrowserManager.shared.refreshSetlists()
                }
            }
        }
    }
    
    func applyHydratedSessionMetadata(
        hydrated: PlaybackFileManager.HydratedSessionMetadata,
        canonicalFormat: AVAudioFormat,
        recordAsLastSession: Bool,
        generation: Int,
        preservedSongId: UUID? = nil,
        preservedSongIndex: Int? = nil,
        reusableSongBuffers: [UUID: (song: Song, tracks: [(StemTrack, AVAudioPCMBuffer)])]? = nil,
        reusableWaveforms: [UUID: ([Float], NSImage?)]? = nil,
        reusableTransposed: [UUID: (semitones: Int, preserveVocalFormants: Bool, bpmHundredths: Int, keyChangeSignature: String, buffers: [UUID: AVAudioPCMBuffer])]? = nil
    ) {
        currentSetlist = hydrated.setlist
        if recordAsLastSession || currentSessionLoadedRevisionId == nil {
            currentSessionLoadedRevisionId = hydrated.lastSavedRevisionId
        }
        for sIdx in 0..<currentSetlist.songs.count {
            for secIdx in 0..<currentSetlist.songs[sIdx].sections.count {
                currentSetlist.songs[sIdx].sections[secIdx].abbreviation = SongSection.abbreviation(for: currentSetlist.songs[sIdx].sections[secIdx].name)
            }
            for secIdx in 0..<currentSetlist.songs[sIdx].defaultSections.count {
                currentSetlist.songs[sIdx].defaultSections[secIdx].abbreviation = SongSection.abbreviation(for: currentSetlist.songs[sIdx].defaultSections[secIdx].name)
            }
            ensureCuesTaggedToSections(in: &currentSetlist.songs[sIdx])
        }
        
        let songsWithRealPeaks = Set(hydrated.songsPlaceholderData.compactMap { item -> UUID? in
            item.tracks.contains { $0.0.includeInWaveform && !$0.0.waveformPeaks.isEmpty } ? item.song.id : nil
        })
        previewWaveformSongIds.removeAll()
        for (songId, previewPeaks) in hydrated.previewWaveformsBySongId where !previewPeaks.isEmpty && !songsWithRealPeaks.contains(songId) {
            songWaveformCache[songId] = (previewPeaks, nil)
            previewWaveformSongIds.insert(songId)
        }

        var reusedFullyHydratedSongIds = Set<UUID>()
        for item in hydrated.songsPlaceholderData {
            if let old = reusableSongBuffers?[item.song.id],
               hasAllRequiredAudioHydrated(in: old.tracks) {
                let oldById = Dictionary(uniqueKeysWithValues: old.tracks.map { ($0.0.id, $0) })
                let allTracksMatched = item.tracks.allSatisfy { oldById[$0.0.id] != nil }
                if allTracksMatched {
                    let mergedTracks: [(StemTrack, AVAudioPCMBuffer)] = item.tracks.map { newTrack, _ in
                        let (oldTrack, oldBuf) = oldById[newTrack.id]!
                        if newTrack.waveformPeaks.isEmpty && !oldTrack.waveformPeaks.isEmpty {
                            newTrack.waveformPeaks = oldTrack.waveformPeaks
                        }
                        if newTrack.duration <= 0.05 && oldTrack.duration > 0.05 {
                            newTrack.duration = oldTrack.duration
                        }
                        return (newTrack, oldBuf)
                    }
                    songBuffersCache[item.song.id] = mergedTracks
                    recordTrackMetadataBackup(for: item.song.id, tracks: mergedTracks.map { $0.0 })
                    memoryEvictedSongIds.remove(item.song.id)

                    let sameTransform =
                        old.song.transposeSemitones == item.song.transposeSemitones &&
                        abs(old.song.bpm - item.song.bpm) < 0.005 &&
                        old.song.preserveVocalFormants == item.song.preserveVocalFormants &&
                        abs(old.song.originalBPM - item.song.originalBPM) < 0.005 &&
                        old.song.keyChanges == item.song.keyChanges
                    if sameTransform {
                        reusedFullyHydratedSongIds.insert(item.song.id)
                        if let cachedTrans = reusableTransposed?[item.song.id] {
                            songTransposedBuffersCache[item.song.id] = cachedTrans
                        }
                        if let wf = reusableWaveforms?[item.song.id], !wf.0.isEmpty {
                            songWaveformCache[item.song.id] = wf
                            previewWaveformSongIds.remove(item.song.id)
                        }
                    }
                    continue
                }
            }
            songBuffersCache[item.song.id] = item.tracks
            recordTrackMetadataBackup(for: item.song.id, tracks: item.tracks.map { $0.0 })
            memoryEvictedSongIds.remove(item.song.id)
        }
        
        if !currentSetlist.songs.isEmpty {
            let targetIdx: Int
            if let preservedId = preservedSongId,
               let matchIdx = currentSetlist.songs.firstIndex(where: { $0.id == preservedId }) {
                targetIdx = matchIdx
            } else if let preservedIdx = preservedSongIndex {
                targetIdx = max(0, min(currentSetlist.songs.count - 1, preservedIdx))
            } else {
                targetIdx = max(0, min(currentSetlist.songs.count - 1, hydrated.currentSongIndex))
            }
            selectSongInSetlist(at: targetIdx)
        } else {
            currentSong = Song(title: "", artist: "", bpm: 120.0, sections: [])
            currentSongIndex = 0
            updateSMPTEState(persistDevicePreset: false)
            syncMixState()
        }
        
        if recordAsLastSession {
            markSessionSaved()
            if let curURL = currentSessionURL, LibraryBrowserManager.isURLInCloudLibrary(curURL) {
                clearCloudUpdateIndicator(
                    for: curURL,
                    revisionId: hydrated.lastSavedRevisionId,
                    modifiedDate: currentSessionLoadedModDate
                )
            }
            updateCloudSetlistUpdateFlag(from: LibraryBrowserManager.shared.setlists)
        }
        resetUndoHistoryToCurrentState()
        syncLibraryArrangementsForCurrentSetlist()
        
        // Stage 2: Hydrate actual PCM audio buffers in the background, prioritizing the active song first
        let songEntries = hydrated.songEntries.filter { !reusedFullyHydratedSongIds.contains($0.id) }
        guard !songEntries.isEmpty else {
            if let cleanup = hydrated.cleanupFolder {
                try? FileManager.default.removeItem(at: cleanup)
            }
            return
        }
        
        isSessionHydrationActive = true
        sessionHydrationTask = Task.detached(priority: .userInitiated) { [weak self, hydrated, canonicalFormat, generation] in
            defer {
                if let cleanup = hydrated.cleanupFolder {
                    try? FileManager.default.removeItem(at: cleanup)
                }
                Task { @MainActor [weak self] in
                    guard let self = self, self.sessionHydrationGeneration == generation else { return }
                    self.isSessionHydrationActive = false
                }
            }
            
            if hydrated.needsArchiveExtractionForStems {
                do {
                    try PlaybackFileManager.shared.extractFullArchiveForHydration(
                        archiveURL: hydrated.sourceURL,
                        toFolderURL: hydrated.metadataRootFolder
                    )
                } catch {
                    PeanutButterLog.storage.error("Failed extracting session archive \(hydrated.sourceURL.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
            
            let (activeSongId, nextSongId): (UUID?, UUID?) = await MainActor.run { [weak self] in
                guard let self = self, self.sessionHydrationGeneration == generation else { return (nil, nil) }
                let nextIdx = self.currentSongIndex + 1
                let nextId = (nextIdx >= 0 && nextIdx < self.currentSetlist.songs.count) ? self.currentSetlist.songs[nextIdx].id : nil
                return (self.currentSong.id, nextId)
            }
            guard activeSongId != nil else { return }

            var orderedEntries: [SongPackageMetadata] = []
            var seenIds = Set<UUID>()
            if let activeId = activeSongId,
               let activeMatch = songEntries.first(where: { $0.id == activeId }) {
                orderedEntries.append(activeMatch)
                seenIds.insert(activeMatch.id)
            }
            if let nextId = nextSongId,
               !seenIds.contains(nextId),
               let nextMatch = songEntries.first(where: { $0.id == nextId }) {
                orderedEntries.append(nextMatch)
                seenIds.insert(nextMatch.id)
            }
            for entry in songEntries where !seenIds.contains(entry.id) {
                orderedEntries.append(entry)
                seenIds.insert(entry.id)
            }

            // Build local library stem index once per setlist so we accurately identify songs needing cloud downloads
            let localLibraryIndex = PlaybackFileManager.shared.buildLocalLibraryStemIndex()
            let sourceIsCloud = LibraryBrowserManager.isURLInCloudLibrary(hydrated.sourceURL)
                || !LibraryBrowserManager.checkIsDownloaded(at: hydrated.sourceURL)
            if LibraryBrowserManager.cloudRootDirectoryURL != nil {
                PadLibraryManager.shared.warmCloudPacksAsync()
                CustomSampleLibraryManager.shared.warmCloudPacksAsync()
            }

            // Pre-populate download state as `.queued` ONLY for cloud-origin songs with tracks missing from StemCache & local library
            let downloadIds = orderedEntries.compactMap { entry -> UUID? in
                let isCloudOrigin = sourceIsCloud || entry.tracks.contains { $0.relativeAudioPath.hasPrefix("cloudstems/") }
                guard isCloudOrigin else { return nil }
                let satisfied = PlaybackFileManager.shared.locallyAvailableTrackIds(for: entry, localLibraryIndex: localLibraryIndex)
                let needsDownload = entry.tracks.contains {
                    !$0.relativeAudioPath.isEmpty && !PlaybackFileManager.shared.hasValidCachedStem(for: $0.id) && !satisfied.contains($0.id)
                }
                return needsDownload ? entry.id : nil
            }
            let downloadIdSet = Set(downloadIds)
            let priorityQueue = SessionHydrationPriorityQueue(
                entries: songEntries,
                activeSongId: activeSongId,
                nextSongId: nextSongId
            )
            await MainActor.run { [weak self] in
                guard let self = self, self.sessionHydrationGeneration == generation else { return }
                self.activeHydrationQueue = priorityQueue
                for id in downloadIds {
                    self.setSongCloudTransferState(.queued, for: id)
                }
            }
            defer {
                priorityQueue.clear()
                Task { @MainActor [weak self] in
                    guard let self = self, self.activeHydrationQueue === priorityQueue else { return }
                    self.activeHydrationQueue = nil
                }
            }

            // Bounded high-priority pass (max 4 concurrent) for tiny `peaks.bin` sidecars so waveforms
            // appear immediately while larger `.pbstems` audio packs are downloading.
            let peaksPreloadTask = Task.detached(priority: .userInitiated) { [weak self, orderedEntries, hydrated, songEntries, generation] in
                let entryIndices: [UUID: Int] = Dictionary(uniqueKeysWithValues: songEntries.enumerated().map { ($0.element.id, $0.offset) })
                let maxPeaksWorkers = min(4, orderedEntries.count)
                guard maxPeaksWorkers > 0 else { return }
                await withTaskGroup(of: Void.self) { group in
                    var nextPeakIdx = 0
                    func enqueuePeak(_ pIdx: Int) {
                        let entry = orderedEntries[pIdx]
                        group.addTask(priority: .userInitiated) { [weak self] in
                            if Task.isCancelled { return }
                            let idx = entryIndices[entry.id] ?? 0
                            let songDir = PlaybackFileManager.resolveSessionSongDirectory(
                                rootFolder: hydrated.metadataRootFolder,
                                songId: entry.id,
                                fallbackIndex: idx
                            )
                            let peaksMap = PlaybackFileManager.shared.loadPeaksSidecarMap(
                                from: songDir,
                                triggerDownload: true,
                                timeout: 8.0,
                                isCancelled: { Task.isCancelled }
                            )
                            var artData: Data? = nil
                            if entry.artworkData == nil {
                                let artURL = songDir.appendingPathComponent("artwork.png")
                                if PlaybackFileManager.cloudItemOrPlaceholderExists(at: artURL) {
                                    artData = LibraryBrowserManager.coordinateReadSmallCloudFile(at: artURL, timeout: 8.0)
                                }
                            }
                            guard (!peaksMap.isEmpty || artData != nil), !Task.isCancelled else { return }
                            let fetchedArt = artData
                            await MainActor.run { [weak self] in
                                guard let self = self, self.sessionHydrationGeneration == generation else { return }
                                if !peaksMap.isEmpty {
                                    self.applyPreloadedPeaksToSong(songId: entry.id, peaksByTrackId: peaksMap)
                                }
                                if let art = fetchedArt,
                                   let sIdx = self.currentSetlist.songs.firstIndex(where: { $0.id == entry.id }),
                                   self.currentSetlist.songs[sIdx].artworkData == nil {
                                    self.currentSetlist.songs[sIdx].artworkData = art
                                    if self.currentSong.id == entry.id {
                                        self.currentSong.artworkData = art
                                    }
                                    self.remoteServer.broadcastStateIfNeeded()
                                }
                            }
                        }
                    }
                    while nextPeakIdx < maxPeaksWorkers {
                        enqueuePeak(nextPeakIdx)
                        nextPeakIdx += 1
                    }
                    while await group.next() != nil {
                        if Task.isCancelled {
                            group.cancelAll()
                            break
                        }
                        if nextPeakIdx < orderedEntries.count {
                            enqueuePeak(nextPeakIdx)
                            nextPeakIdx += 1
                        }
                    }
                }
            }
            defer { peaksPreloadTask.cancel() }

            func hydrateEntry(_ entry: SongPackageMetadata, maxTrackConcurrency: Int) async {
                if Task.isCancelled || self?.isSongDownloadCancelled(entry.id) == true { return }
                let needsDownload = downloadIdSet.contains(entry.id)
                let songIdx = hydrated.songEntries.firstIndex(where: { $0.id == entry.id }) ?? 0
                let plan: (skipDecode: Bool, keepInRAM: Bool, useCompactInt16: Bool) = await MainActor.run { [weak self] in
                    guard let self = self, self.sessionHydrationGeneration == generation else {
                        return (true, false, false)
                    }
                    let cached = self.songBuffersCache[entry.id] ?? []
                    let songModel = self.currentSetlist.songs.first(where: { $0.id == entry.id })
                    let alreadyReady = self.hydratingSongIds.contains(entry.id) ||
                        self.backgroundPrefetchTasksBySong[entry.id] != nil ||
                        (!self.memoryEvictedSongIds.contains(entry.id) && self.hasAllRequiredAudioHydrated(in: cached)) ||
                        (songModel.map { self.hasPlayableAudioHydrated(for: $0) } ?? false)
                    let keepRAM = self.isSongInProtectedRAMWindow(entry.id)
                    if !alreadyReady || needsDownload {
                        self.songHydrationDescriptors[entry.id] = SongHydrationDescriptor(
                            songEntry: entry,
                            songIndex: songIdx,
                            rootFolder: hydrated.metadataRootFolder,
                            keepInRAM: keepRAM,
                            canonicalFormat: canonicalFormat,
                            isSessionSong: true,
                            hydratedAudioTrackIds: [],
                            retainedTracks: [],
                            retainedTransposed: [:],
                            overrideSnapshot: nil,
                            needsKeyOrTempoOverride: false
                        )
                        if needsDownload {
                            self.setSongCloudTransferState(.downloading(progress: nil), for: entry.id)
                        }
                    }
                    return (!needsDownload && alreadyReady, keepRAM, self.shouldUseCompactInt16Buffers)
                }
                if plan.skipDecode || Task.isCancelled || self?.isSongDownloadCancelled(entry.id) == true {
                    return
                }
                let keepInRAM = plan.keepInRAM
                let useCompactInt16 = plan.useCompactInt16
                let expectedAudioTrackIds = Set(entry.tracks.filter { !$0.relativeAudioPath.isEmpty }.map { $0.id })
                let expectedAudioTrackCount = expectedAudioTrackIds.count
                var hydratedIds = Set<UUID>()
                var retainedByTrackId: [UUID: (StemTrack, AVAudioPCMBuffer)] = [:]
                var decodedTransposed: [UUID: AVAudioPCMBuffer] = [:]

                for attempt in 0..<5 {
                    if Task.isCancelled || self?.isSongDownloadCancelled(entry.id) == true { return }
                    let res = PlaybackFileManager.shared.decodeSongEntryAudioWithStatus(
                        songEntry: entry,
                        songIndex: songIdx,
                        rootFolder: hydrated.metadataRootFolder,
                        canonicalFormat: canonicalFormat,
                        localLibraryIndex: localLibraryIndex,
                        keepPCMInMemory: keepInRAM,
                        compactInt16: useCompactInt16,
                        alreadyHydratedTrackIds: hydratedIds,
                        maxTrackConcurrency: maxTrackConcurrency,
                        isCancelled: { [weak self] in
                            Task.isCancelled || (self?.isSongDownloadCancelled(entry.id) ?? true)
                        },
                        progressHandler: needsDownload ? { [weak self] done, total in
                            let frac = total > 0 ? Double(done) / Double(total) : 1.0
                            Task { @MainActor [weak self] in
                                guard let self = self,
                                      self.sessionHydrationGeneration == generation,
                                      !self.cancelledDownloadSongIds.contains(entry.id) else { return }
                                if case .unpacking = self.songCloudTransferStates[entry.id] { return }
                                self.setSongCloudTransferState(.downloading(progress: frac), for: entry.id)
                            }
                        } : nil,
                        stageProgressHandler: needsDownload ? { [weak self] stage in
                            let nextState: SongCloudTransferState
                            switch stage {
                            case .downloading(let frac):
                                nextState = .downloading(progress: frac)
                            case .unpacking(let frac):
                                nextState = .unpacking(progress: frac)
                            }
                            Task { @MainActor [weak self] in
                                guard let self = self,
                                      self.sessionHydrationGeneration == generation,
                                      !self.cancelledDownloadSongIds.contains(entry.id) else { return }
                                self.setSongCloudTransferState(nextState, for: entry.id)
                            }
                        } : nil
                    )
                    for item in res.tracks {
                        let tid = item.0.id
                        if !hydratedIds.contains(tid) {
                            retainedByTrackId[tid] = item
                        }
                    }
                    for (tid, buf) in res.transposedBuffers {
                        decodedTransposed[tid] = buf
                    }
                    hydratedIds.formUnion(res.hydratedAudioTrackIds)
                    if hydratedIds.count >= expectedAudioTrackCount || attempt == 4 {
                        break
                    }
                    // Wait briefly for Google Drive / iCloud FileProvider to finish syncing any remaining stems
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                }

                if Task.isCancelled || self?.isSongDownloadCancelled(entry.id) == true { return }

                let decodedTracks = entry.tracks.compactMap { retainedByTrackId[$0.id] }
                var finalTransposed = decodedTransposed
                let entryTempoShifted = abs(entry.bpm - entry.originalBPM) > 0.005
                let entryKeyChangeSig = entry.pitchKeyChangeSignature
                if keepInRAM && (entry.transposeSemitones != 0 || entryTempoShifted || !entryKeyChangeSig.isEmpty) && finalTransposed.isEmpty {
                    let targetTrackIds = decodedTracks.filter { (track, _) in
                        if !Self.isClickOrGuideTrack(track) { return true }
                        guard entryTempoShifted else { return false }
                        let isGenClick = Self.isClickTrack(track) && entry.clickSource == .generated
                        let isGenGuide = Self.isGuideTrack(track) && entry.guideSource == .generated
                        return !isGenClick && !isGenGuide
                    }.map { $0.0.id }
                    if !targetTrackIds.isEmpty,
                       let diskShifted = PlaybackFileManager.shared.loadTransposedBuffersFromDisk(
                           songId: entry.id,
                           semitones: entry.transposeSemitones,
                           preserveVocalFormants: entry.preserveVocalFormants,
                           bpm: entry.bpm,
                           originalBPM: entry.originalBPM,
                           keyChangeSignature: entryKeyChangeSig,
                           trackIds: targetTrackIds,
                           canonicalFormat: canonicalFormat,
                           compactInt16: useCompactInt16
                       ) {
                        finalTransposed = diskShifted
                    }
                }

                let finalTracks = decodedTracks
                let resolvedTransposed = finalTransposed
                let finalHydratedIds = hydratedIds
                let missingCount = max(0, expectedAudioTrackCount - finalHydratedIds.count)
                await MainActor.run { [weak self] in
                    guard let self = self,
                          self.sessionHydrationGeneration == generation,
                          !Task.isCancelled,
                          !self.cancelledDownloadSongIds.contains(entry.id) else { return }
                    let promotedToActiveWhileUnpacking = (!keepInRAM && self.currentSong.id == entry.id)
                    if missingCount > 0 {
                        self.songHydrationDescriptors[entry.id]?.hydratedAudioTrackIds = finalHydratedIds
                        self.songHydrationDescriptors[entry.id]?.retainedTracks = finalTracks
                        self.songHydrationDescriptors[entry.id]?.retainedTransposed = resolvedTransposed
                        self.setSongCloudTransferState(
                            .failed(missingCount: missingCount, message: "Could not download \(missingCount) audio stem\(missingCount == 1 ? "" : "s")."),
                            for: entry.id
                        )
                    } else if promotedToActiveWhileUnpacking {
                        // Clean mid-flight handoff: song became active while unpacking with keepInRAM == false.
                        self.songHydrationDescriptors.removeValue(forKey: entry.id)
                        self.setSongCloudTransferState(.decoding(progress: 0.0), for: entry.id)
                    } else {
                        self.setSongCloudTransferState(nil, for: entry.id)
                        self.songHydrationDescriptors.removeValue(forKey: entry.id)
                    }
                    self.applyHydratedSongAudioBuffers(
                        songId: entry.id,
                        decodedTracks: finalTracks,
                        decodedTransposed: resolvedTransposed,
                        canonicalFormat: canonicalFormat,
                        keptPCMInMemory: keepInRAM
                    )
                }
            }

            let cpuCount = ProcessInfo.processInfo.activeProcessorCount
            let maxConcurrentSongs = min(3, songEntries.count)
            if maxConcurrentSongs > 0 {
                await withTaskGroup(of: Void.self) { group in
                    for workerIdx in 0..<maxConcurrentSongs {
                        let trackConc = (workerIdx == 0) ? max(2, min(4, cpuCount / 2)) : 2
                        group.addTask(priority: workerIdx < 2 ? .userInitiated : .utility) {
                            while !Task.isCancelled, let entry = priorityQueue.popNext() {
                                await hydrateEntry(entry, maxTrackConcurrency: trackConc)
                            }
                        }
                    }
                    await group.waitForAll()
                }
            }
        }
    }
    
    @MainActor
    func applyPreloadedPeaksToSong(songId: UUID, peaksByTrackId: [UUID: [Float]]) {
        guard !peaksByTrackId.isEmpty else { return }
        var didUpdate = false
        let isActive = (currentSong.id == songId)

        if isActive {
            for t in tracks where t.waveformPeaks.isEmpty && t.includeInWaveform {
                if let p = peaksByTrackId[t.id], !p.isEmpty {
                    t.waveformPeaks = p
                    didUpdate = true
                }
            }
        }
        if let cached = songBuffersCache[songId] {
            for (t, _) in cached where t.waveformPeaks.isEmpty && t.includeInWaveform {
                if let p = peaksByTrackId[t.id], !p.isEmpty {
                    t.waveformPeaks = p
                    didUpdate = true
                }
            }
        }
        let hadPreview = previewWaveformSongIds.remove(songId) != nil
        if didUpdate || hadPreview {
            songWaveformCache.removeValue(forKey: songId)
            if isActive {
                recalculateAggregateWaveform(samplesCount: 4000)
                if !masterWaveformPeaks.isEmpty {
                    songWaveformCache[songId] = (masterWaveformPeaks, renderedWaveformImage)
                }
            }
        }
    }

    /// Retries downloading/hydrating only the missing or failed stems for `songId`,
    /// preserving any already-hydrated healthy audio buffers and keeping progress monotonic.
    public func retrySongDownload(songId: UUID) {
        cancelledDownloadTracker.remove(songId)
        cancelledDownloadSongIds.remove(songId)
        songRetryTasksBySong.removeValue(forKey: songId)?.cancel()

        guard var descriptor = songHydrationDescriptors[songId] else {
            if let song = currentSetlist.songs.first(where: { $0.id == songId }) {
                setSongCloudTransferState(nil, for: songId)
                if currentSong.id == songId {
                    startAsyncHydrationForActiveSong(song, generation: songSwitchGeneration)
                }
            }
            return
        }

        let expectedAudioTrackIds = Set(descriptor.songEntry.tracks.filter { !$0.relativeAudioPath.isEmpty }.map { $0.id })
        let expectedAudioTrackCount = expectedAudioTrackIds.count
        let initialFrac = expectedAudioTrackCount > 0
            ? Double(descriptor.hydratedAudioTrackIds.count) / Double(expectedAudioTrackCount)
            : 0.0
        setSongCloudTransferState(.downloading(progress: initialFrac), for: songId)

        let generation = sessionHydrationGeneration
        let existingHydrated = descriptor.hydratedAudioTrackIds
        let existingRetained = Dictionary(uniqueKeysWithValues: descriptor.retainedTracks.map { ($0.0.id, $0) })
        let existingTransposed = descriptor.retainedTransposed
        let entry = descriptor.songEntry
        let songIdx = descriptor.songIndex
        let rootFolder = descriptor.rootFolder
        let keepInRAM = descriptor.keepInRAM
        let canonicalFormat = descriptor.canonicalFormat
        let useCompactInt16Retry = shouldUseCompactInt16Buffers
        descriptor.hydratedAudioTrackIds = existingHydrated
        songHydrationDescriptors[songId] = descriptor

        songRetryTasksBySong[songId] = Task.detached(priority: .userInitiated) { [weak self] in
            let localLibraryIndex = PlaybackFileManager.shared.buildLocalLibraryStemIndex()

            var hydratedIds = existingHydrated
            var retainedByTrackId = existingRetained
            var decodedTransposed = existingTransposed

            for attempt in 0..<4 {
                if Task.isCancelled || self?.isSongDownloadCancelled(songId) == true { return }
                let res = PlaybackFileManager.shared.decodeSongEntryAudioWithStatus(
                    songEntry: entry,
                    songIndex: songIdx,
                    rootFolder: rootFolder,
                    canonicalFormat: canonicalFormat,
                    localLibraryIndex: localLibraryIndex,
                    keepPCMInMemory: keepInRAM,
                    compactInt16: useCompactInt16Retry,
                    alreadyHydratedTrackIds: hydratedIds,
                    isCancelled: { [weak self] in
                        Task.isCancelled || (self?.isSongDownloadCancelled(songId) ?? true)
                    },
                    progressHandler: { [weak self] done, total in
                        let frac = total > 0 ? Double(done) / Double(total) : 1.0
                        Task { @MainActor [weak self] in
                            guard let self = self,
                                  self.sessionHydrationGeneration == generation,
                                  !self.cancelledDownloadSongIds.contains(songId) else { return }
                            if case .unpacking = self.songCloudTransferStates[songId] { return }
                            self.setSongCloudTransferState(.downloading(progress: max(initialFrac, frac)), for: songId)
                        }
                    },
                    stageProgressHandler: { [weak self] stage in
                        let nextState: SongCloudTransferState
                        switch stage {
                        case .downloading(let frac):
                            let clamped = frac.map { max(initialFrac, $0) }
                            nextState = .downloading(progress: clamped)
                        case .unpacking(let frac):
                            nextState = .unpacking(progress: frac)
                        }
                        Task { @MainActor [weak self] in
                            guard let self = self,
                                  self.sessionHydrationGeneration == generation,
                                  !self.cancelledDownloadSongIds.contains(songId) else { return }
                            self.setSongCloudTransferState(nextState, for: songId)
                        }
                    }
                )
                for item in res.tracks {
                    let tid = item.0.id
                    if !hydratedIds.contains(tid) {
                        retainedByTrackId[tid] = item
                    }
                }
                for (tid, buf) in res.transposedBuffers {
                    decodedTransposed[tid] = buf
                }
                hydratedIds.formUnion(res.hydratedAudioTrackIds)
                if hydratedIds.count >= expectedAudioTrackCount || attempt == 3 {
                    break
                }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }

            if Task.isCancelled || self?.isSongDownloadCancelled(songId) == true { return }
            let finalTracks = entry.tracks.compactMap { retainedByTrackId[$0.id] }
            let finalTransposed = decodedTransposed
            let finalHydratedIds = hydratedIds
            let missingCount = max(0, expectedAudioTrackCount - finalHydratedIds.count)

            await MainActor.run { [weak self] in
                guard let self = self,
                      self.sessionHydrationGeneration == generation,
                      !Task.isCancelled,
                      !self.cancelledDownloadSongIds.contains(songId) else { return }
                self.songRetryTasksBySong.removeValue(forKey: songId)
                if missingCount > 0 {
                    self.songHydrationDescriptors[songId]?.hydratedAudioTrackIds = finalHydratedIds
                    self.songHydrationDescriptors[songId]?.retainedTracks = finalTracks
                    self.songHydrationDescriptors[songId]?.retainedTransposed = finalTransposed
                    self.setSongCloudTransferState(
                        .failed(missingCount: missingCount, message: "Could not download \(missingCount) audio stem\(missingCount == 1 ? "" : "s")."),
                        for: songId
                    )
                } else {
                    self.setSongCloudTransferState(nil, for: songId)
                    self.songHydrationDescriptors.removeValue(forKey: songId)
                }
                self.applyHydratedSongAudioBuffers(
                    songId: songId,
                    decodedTracks: finalTracks,
                    decodedTransposed: finalTransposed,
                    canonicalFormat: canonicalFormat,
                    keptPCMInMemory: keepInRAM
                )
            }
        }
    }

    func applyHydratedSongAudioBuffers(
        songId: UUID,
        decodedTracks: [(StemTrack, AVAudioPCMBuffer)],
        decodedTransposed: [UUID: AVAudioPCMBuffer],
        canonicalFormat: AVAudioFormat,
        keptPCMInMemory: Bool = true
    ) {
        guard let songIdx = currentSetlist.songs.firstIndex(where: { $0.id == songId }) else { return }
        let song = currentSetlist.songs[songIdx]
        
        let requiredTransformIds = decodedTracks
            .filter { shouldRenderTransformedTrack($0.0, for: song, tempoShifted: song.isTempoShifted) }
            .map { $0.0.id }
        let normalizedTransposed: [UUID: AVAudioPCMBuffer]
        if shouldUseCompactInt16Buffers && !decodedTransposed.isEmpty {
            var compactMap: [UUID: AVAudioPCMBuffer] = [:]
            compactMap.reserveCapacity(decodedTransposed.count)
            for (tid, buf) in decodedTransposed {
                compactMap[tid] = (buf.frameLength > 100 && !CompactPCMBuffer.isCompactInt16(buf))
                    ? normalizeBufferToCanonical(buffer: buf, targetFormat: canonicalFormat)
                    : buf
            }
            normalizedTransposed = compactMap
        } else {
            normalizedTransposed = decodedTransposed
        }
        let hasCompleteValidTransposed = !requiredTransformIds.isEmpty && requiredTransformIds.allSatisfy { tid in
            (normalizedTransposed[tid]?.frameLength ?? 0) > 100
        }
        if song.needsAudioTransform && hasCompleteValidTransposed {
            songTransposedBuffersCache[songId] = (
                song.transposeSemitones,
                song.preserveVocalFormants,
                PlaybackFileManager.cacheBPMHundredths(song.bpm),
                song.pitchKeyChangeSignature,
                normalizedTransposed
            )
        }
        
        let isActiveSong = (currentSong.id == songId)
        var existingTracksById: [UUID: StemTrack] = [:]
        var existingBufferById: [UUID: AVAudioPCMBuffer] = [:]
        if let cached = songBuffersCache[songId] {
            for (t, buf) in cached {
                existingTracksById[t.id] = t
                existingBufferById[t.id] = buf
            }
        }
        if isActiveSong {
            for t in tracks {
                existingTracksById[t.id] = t
                if let buf = pristineMasterBuffers[t.id] ?? channels[t.id]?.buffer,
                   (buf.frameLength > 100 || (existingBufferById[t.id]?.frameLength ?? 0) <= 100) {
                    existingBufferById[t.id] = buf
                }
            }
        }
        
        var hydratedItems: [(StemTrack, AVAudioPCMBuffer)] = []
        hydratedItems.reserveCapacity(max(decodedTracks.count, existingTracksById.count))
        var seenTrackIds = Set<UUID>()
        var didUpdatePeaks = false
        var maxDur: TimeInterval = 0.0
        
        for (decTrack, decBuf) in decodedTracks {
            let needsNormalize = (decBuf.format.sampleRate != canonicalFormat.sampleRate
                || decBuf.format.channelCount != canonicalFormat.channelCount
                || (shouldUseCompactInt16Buffers && decBuf.frameLength > 100 && !CompactPCMBuffer.isCompactInt16(decBuf)))
            var norm = needsNormalize
                ? normalizeBufferToCanonical(buffer: decBuf, targetFormat: canonicalFormat)
                : decBuf
            // Never overwrite an already-healthy buffer with a 1-frame silent placeholder stub
            if norm.frameLength <= 100, let existingHealthy = existingBufferById[decTrack.id], existingHealthy.frameLength > 100 {
                norm = existingHealthy
            }
            
            let track = existingTracksById[decTrack.id] ?? decTrack
            if let decFileURL = decTrack.fileURL {
                track.fileURL = decFileURL
            }
            if track.sourceFileURL == nil, let decSourceURL = decTrack.sourceFileURL {
                track.sourceFileURL = decSourceURL
            }
            let cat = StemCategory.category(for: track.name, role: track.role)
            var bufferForCache = norm
            if cat == .click {
                track.role = .click
                if norm.frameLength > 100 {
                    uploadedClickBuffers[songId] = norm
                }
                if song.clickSource == .generated {
                    if let genClick = generatedClickBuffers[songId], genClick.frameLength > 1 {
                        bufferForCache = genClick
                    } else if let silent = makeSilentStub(format: canonicalFormat) {
                        bufferForCache = silent
                    }
                }
            } else if cat == .guide {
                track.role = .guide
                if norm.frameLength > 100 {
                    uploadedGuideBuffers[songId] = norm
                }
                if song.guideSource == .generated {
                    let songIdx = currentSetlist.songs.firstIndex(where: { $0.id == songId })
                    let expectedState = isActiveSong
                        ? currentLiveGuideLoopState()
                        : expectedDefaultGuideLoopState(forSongAt: songIdx ?? -1, song: song)
                    if let genGuide = generatedGuideBuffers[songId],
                       genGuide.frameLength > 1,
                       generatedGuideLoopStates[songId] == expectedState {
                        bufferForCache = genGuide
                    } else if let silent = makeSilentStub(format: canonicalFormat) {
                        bufferForCache = silent
                    }
                }
            }
            
            let activeBuf = normalizedTransposed[track.id] ?? bufferForCache
            if activeBuf.frameLength > 10 {
                let dur = Double(activeBuf.frameLength) / activeBuf.format.sampleRate
                track.duration = dur
                if dur > maxDur { maxDur = dur }
            } else if track.duration > maxDur {
                maxDur = track.duration
            }
            
            if track.waveformPeaks.isEmpty && track.includeInWaveform {
                if !decTrack.waveformPeaks.isEmpty {
                    track.waveformPeaks = decTrack.waveformPeaks
                    didUpdatePeaks = true
                } else if norm.frameLength > 100 {
                    track.waveformPeaks = extractWaveformPeaks(from: norm, samplesCount: 4000)
                    didUpdatePeaks = true
                }
            }
            
            hydratedItems.append((track, bufferForCache))
            seenTrackIds.insert(track.id)
        }
        
        // Non-destructive guard: preserve EVERY Stage-1 track missing from decodedTracks
        // (only skipping duplicate synthesized Click/Guide when a hydrated Click/Guide already exists).
        let hasHydratedClick = hydratedItems.contains { Self.isClickTrack($0.0) }
        let hasHydratedGuide = hydratedItems.contains { Self.isGuideTrack($0.0) }
        for (id, existingTrack) in existingTracksById where !seenTrackIds.contains(id) {
            if existingTrack.fileURL == nil && Self.isClickOrGuideTrack(existingTrack) {
                if Self.isClickTrack(existingTrack) && hasHydratedClick { continue }
                if Self.isGuideTrack(existingTrack) && hasHydratedGuide { continue }
            }
            let fallbackSilent = AVAudioPCMBuffer(pcmFormat: canonicalFormat, frameCapacity: 1)!
            fallbackSilent.frameLength = 1
            let existingBuf = existingBufferById[id] ?? pristineMasterBuffers[id] ?? channels[id]?.buffer ?? fallbackSilent
            hydratedItems.append((existingTrack, existingBuf))
        }
        
        hydratedItems.sort { (a, b) -> Bool in
            let ord1 = StemCategory.playbackOrder(for: a.0.name, role: a.0.role)
            let ord2 = StemCategory.playbackOrder(for: b.0.name, role: b.0.role)
            if ord1 != ord2 { return ord1 < ord2 }
            return a.0.name.localizedStandardCompare(b.0.name) == .orderedAscending
        }
        
        songBuffersCache[songId] = hydratedItems
        recordTrackMetadataBackup(for: songId, tracks: hydratedItems.map { $0.0 })
        if hasAllRequiredAudioHydrated(in: hydratedItems) {
            memoryEvictedSongIds.remove(songId)
        } else {
            memoryEvictedSongIds.insert(songId)
        }

        let hadPreview = previewWaveformSongIds.remove(songId) != nil

        if !keptPCMInMemory {
            if didUpdatePeaks || hadPreview {
                songWaveformCache.removeValue(forKey: songId)
            }
            if isActiveSong {
                tracks = hydratedItems.map { $0.0 }
                if didUpdatePeaks || hadPreview {
                    recalculateAggregateWaveform()
                }
                startAsyncHydrationForActiveSong(currentSong, generation: songSwitchGeneration)
            } else {
                scheduleSlidingWindowRebalance()
                pumpTransposeCoordinator()
            }
            return
        }

        // Only fallback `.uploaded` Click/Guide to `.generated` when no pending/failed/cancelled cloud download owns the song
        let transferState = songCloudTransferStates[songId]
        let hasUnresolvedDownload = (transferState != nil)
        if !currentSetlist.songs[songIdx].excludesClickAndGuide && !hasUnresolvedDownload {
            if currentSetlist.songs[songIdx].clickSource == .uploaded && (uploadedClickBuffers[songId]?.frameLength ?? 0) <= 100 {
                currentSetlist.songs[songIdx].clickSource = .generated
                if isActiveSong { currentSong.clickSource = .generated }
            }
            if currentSetlist.songs[songIdx].guideSource == .uploaded && (uploadedGuideBuffers[songId]?.frameLength ?? 0) <= 100 {
                currentSetlist.songs[songIdx].guideSource = .generated
                if isActiveSong { currentSong.guideSource = .generated }
            }
        }
        
        if didUpdatePeaks || hadPreview {
            songWaveformCache.removeValue(forKey: songId)
        }

        if isActiveSong {
            let cachedTrans = cachedTransformedBuffers(for: currentSong)
            let validTrackIds = Set(hydratedItems.map { $0.0.id })
            for staleId in Array(channels.keys) where !validTrackIds.contains(staleId) {
                channels.removeValue(forKey: staleId)
            }
            for staleId in Array(pristineMasterBuffers.keys) where !validTrackIds.contains(staleId) {
                pristineMasterBuffers.removeValue(forKey: staleId)
            }
            tracks = hydratedItems.map { $0.0 }
            
            for (track, buf) in hydratedItems {
                pristineMasterBuffers[track.id] = buf
                let activeBuf = cachedTrans?[track.id] ?? buf
                if let ch = channels[track.id] {
                    ch.buffer = activeBuf
                } else {
                    channels[track.id] = TrackChannel(track: track, buffer: activeBuf)
                }
            }
            
            if maxDur > 0 && currentSong.sections.isEmpty {
                currentSongDuration = maxDur
            }
            
            if didUpdatePeaks || hadPreview || masterWaveformPeaks.isEmpty {
                recalculateAggregateWaveform(samplesCount: 4000)
                if !masterWaveformPeaks.isEmpty {
                    songWaveformCache[songId] = (masterWaveformPeaks, renderedWaveformImage)
                }
            }
            
            if !currentSong.excludesClickAndGuide {
                if currentSong.clickSource == .generated {
                    regenerateClickTrack()
                }
                if currentSong.guideSource == .generated {
                    regenerateGuideTrack()
                }
            }
            
            syncMixState()
            updateMatrix(persistBusRouting: false)
            
            if currentSong.needsAudioTransform &&
               cachedTransformedBuffers(for: currentSong) == nil {
                setKeyAndTempo(forSongIndex: songIdx, markChanged: false)
            }
            if !isApplyingUndoRedo && undoStack.isEmpty {
                baselineUndoSnapshot = captureCurrentUndoSnapshot()
            }
            if pendingPlayAfterHydration && !isCurrentSongTransposing && !isCurrentSongDownloading && !isWaitingForGeneratedClick {
                let queuedSection = pendingPlaySectionAfterHydration
                pendingPlayAfterHydration = false
                pendingPlaySectionAfterHydration = nil
                if let sec = queuedSection {
                    playSection(sec)
                } else {
                    play()
                }
            }
            scheduleSlidingWindowRebalance()
        } else {
            if isSongInProtectedRAMWindow(songId) && !song.excludesClickAndGuide && (song.clickSource == .generated || song.guideSource == .generated) {
                preGenerateClickAndGuide(forSongId: songId)
            }
            if song.needsAudioTransform &&
               cachedTransformedBuffers(for: song) == nil {
                preRenderTranspose(forSongIndex: songIdx)
            }
            if songIdx == currentSongIndex + 1 {
                syncMixState()
            }
            scheduleSlidingWindowRebalance()
        }
    }
    
    // MARK: - Auto-Save & Startup Session Restoration
    
    public var autoSaveSessionURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("PeanutButter", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("AutoSaveSession.pbsession")
    }
    
    public func performAutoSave() {
        guard !currentSetlist.songs.isEmpty else { return }
        if isEditMIDICuesMode && dirtyMIDICuesSongIds.contains(currentSong.id) {
            autoSaveDirtyMIDICuesToLibraryIfNeeded(forSong: currentSong)
        }
        if !hasUnsavedChanges && currentSessionURL != nil {
            return
        }
        let lastPath = currentSessionURL?.path ?? UserDefaults.standard.string(forKey: "Playback_LastSessionPath")
        do {
            try saveSession(
                to: autoSaveSessionURL,
                recordAsLastSession: false,
                asDirectoryPackage: true,
                associatedSessionPath: lastPath
            )
        } catch {
            PeanutButterLog.storage.error("Auto-save failed: \(error.localizedDescription, privacy: .public)")
            showAudioDeviceBanner("Auto-save failed: \(error.localizedDescription)")
        }
    }
    
    public func restoreLastSessionIfAvailable() {
        let fm = FileManager.default
        let autoURL = autoSaveSessionURL
        let lastPath = UserDefaults.standard.string(forKey: "Playback_LastSessionPath")
        let canonicalFormat = getCanonicalProcessingFormat()
        
        var candidateURLs: [(url: URL, recordAsLast: Bool, overrideSessionURL: URL?)] = []
        
        var isAutoDir: ObjCBool = false
        if fm.fileExists(atPath: autoURL.path, isDirectory: &isAutoDir), isAutoDir.boolValue {
            if let lastPath = lastPath, !lastPath.isEmpty, fm.fileExists(atPath: lastPath) {
                let associated = PlaybackFileManager.shared.peekAssociatedSessionPath(at: autoURL)
                let autoJSON = autoURL.appendingPathComponent("session.json")
                let autoDate = (try? fm.attributesOfItem(atPath: autoJSON.path)[.modificationDate] as? Date) ?? .distantPast
                let extDate = (try? fm.attributesOfItem(atPath: lastPath)[.modificationDate] as? Date) ?? .distantPast
                if associated == lastPath && autoDate >= extDate {
                    candidateURLs.append((autoURL, false, URL(fileURLWithPath: lastPath)))
                }
            }
        }
        if let lastPath = lastPath, !lastPath.isEmpty, fm.fileExists(atPath: lastPath) {
            candidateURLs.append((URL(fileURLWithPath: lastPath), true, nil))
        }
        if fm.fileExists(atPath: autoURL.path) {
            candidateURLs.append((autoURL, false, nil))
        }
        
        guard !candidateURLs.isEmpty else { return }
        
        let generation = cancelAllSessionBackgroundTasks()
        memoryEvictedSongIds.removeAll()
        songTrackMetadataBackup.removeAll()
        
        for candidate in candidateURLs {
            do {
                let hydrated = try PlaybackFileManager.shared.loadSessionMetadataFast(
                    from: candidate.url,
                    canonicalFormat: canonicalFormat
                )
                if candidate.url.standardizedFileURL == autoURL.standardizedFileURL {
                    let hasUUIDGibberishTrack = hydrated.songEntries.contains { entry in
                        entry.tracks.contains { Self.isLikelyUUIDString($0.name) }
                    }
                    let hasEmptyTracksWhileExtHasTracks: Bool = {
                        guard let extURL = candidate.overrideSessionURL else { return false }
                        return hydrated.songEntries.contains { entry in
                            entry.tracks.isEmpty &&
                            (PlaybackFileManager.shared.loadSongTrackMetadataFromSession(songId: entry.id, sessionURL: extURL)?.isEmpty == false)
                        }
                    }()
                    if hasUUIDGibberishTrack || hasEmptyTracksWhileExtHasTracks {
                        try? fm.removeItem(at: autoURL)
                        continue
                    }
                }
                if candidate.recordAsLast {
                    self.currentSessionURL = candidate.url
                    self.currentSessionLoadedModDate = LibraryBrowserManager.packageModificationDate(at: candidate.url)
                    UserDefaults.standard.set(candidate.url.path, forKey: "Playback_LastSessionPath")
                } else {
                    self.currentSessionURL = candidate.overrideSessionURL
                    self.currentSessionLoadedModDate = candidate.overrideSessionURL.map { LibraryBrowserManager.packageModificationDate(at: $0) }
                }
                self.currentSessionLoadedRevisionId = hydrated.lastSavedRevisionId
                self.updateCloudSetlistUpdateFlag(from: LibraryBrowserManager.shared.setlists)
                self.applyHydratedSessionMetadata(
                    hydrated: hydrated,
                    canonicalFormat: canonicalFormat,
                    recordAsLastSession: candidate.recordAsLast,
                    generation: generation
                )
                return
            } catch {
                PeanutButterLog.storage.error("Fast session metadata restore from \(candidate.url.path, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
    
    /// Commits tempo, time signature, and optional metadata/sections from the Song Builder
    /// onto the active song & setlist, rebuilding the beat grid, Click, Guide, and section layout
    /// while remaining open in the Song Builder.
    public func applySongBuilderTempoAndGrid(
        bpm: Double,
        timeSignatureNumerator: Int,
        timeSignatureDenominator: Int,
        title: String? = nil,
        artist: String? = nil,
        musicalKey: String? = nil,
        artworkData: Data? = nil,
        sections: [SongSection]? = nil,
        isCreatingNewSong: Bool = false,
        preserveExistingSectionTimings: Bool? = nil
    ) {
        let safeBPM = max(20.0, min(300.0, (bpm * 100.0).rounded() / 100.0))
        let safeNum = max(1, min(16, timeSignatureNumerator))
        let safeDen = [2, 4, 8, 16].contains(timeSignatureDenominator) ? timeSignatureDenominator : 4

        let bpmChanged = abs(safeBPM - currentSong.bpm) > 0.005
        let timeSigChanged = (safeNum != currentSong.timeSignatureNumerator || safeDen != currentSong.timeSignatureDenominator)
        let wasTempoShifted = currentSong.isTempoShifted
        let hasAudioStems = tracks.contains { $0.role == .stem }
        let shouldPreserveTimings = preserveExistingSectionTimings ?? (!isCreatingNewSong && hasAudioStems)

        if bpmChanged || timeSigChanged {
            currentSong.beatGrid.removeAll()
        }

        currentSong.bpm = safeBPM
        if isCreatingNewSong || !wasTempoShifted {
            currentSong.originalBPM = safeBPM
        }
        currentSong.timeSignatureNumerator = safeNum
        currentSong.timeSignatureDenominator = safeDen

        if let title {
            currentSong.title = title
        }
        if let artist {
            currentSong.artist = artist
        }
        if let musicalKey {
            currentSong.musicalKey = musicalKey
        }
        if let artworkData {
            currentSong.artworkData = artworkData
        }

        let targetSections = sections ?? currentSong.sections
        if !targetSections.isEmpty && (sections != nil || bpmChanged || timeSigChanged) {
            let secPerBeat = (60.0 / safeBPM) * (4.0 / Double(safeDen))
            let secPerMeasure = secPerBeat * Double(safeNum)

            if shouldPreserveTimings {
                let sectionListChanged: Bool = {
                    guard let provided = sections else { return false }
                    guard provided.count == currentSong.sections.count else { return true }
                    for (a, b) in zip(provided, currentSong.sections) {
                        if a.id != b.id || a.name != b.name || abs(a.duration - b.duration) > 0.05 {
                            return true
                        }
                    }
                    return false
                }()

                if sectionListChanged {
                    var curTime: TimeInterval = 0.0
                    var updated: [SongSection] = []
                    updated.reserveCapacity(targetSections.count)
                    for var sec in targetSections {
                        let secDur = sec.duration > 0.05 ? sec.duration : (Double(max(1, sec.measureCount)) * secPerMeasure)
                        sec.startTime = curTime
                        sec.duration = secDur
                        if !sec.isTrimmed && sec.audioStartTime == nil {
                            sec.audioStartTime = curTime
                            sec.originalAudioStartTime = curTime
                            sec.originalDuration = secDur
                        }
                        updated.append(sec)
                        curTime += secDur
                    }
                    currentSong.sections = updated
                    if currentSong.activeArrangementId == nil {
                        currentSong.defaultSections = updated
                    }
                }
                currentSong.reconcileSectionMeasuresWithBeatGrid()
            } else {
                let srcGrid = currentSong.sourceBeatGrid()
                let downbeats = srcGrid.filter { $0.isDownbeat }

                var curTime: TimeInterval = 0.0
                var curMeasure = 1
                var recalculated: [SongSection] = []
                recalculated.reserveCapacity(targetSections.count)

                for var sec in targetSections {
                    let dur: TimeInterval
                    if !downbeats.isEmpty && curMeasure - 1 < downbeats.count {
                        let startIdx = curMeasure - 1
                        let endIdx = startIdx + sec.measureCount
                        if endIdx < downbeats.count {
                            dur = max(secPerBeat, downbeats[endIdx].time - downbeats[startIdx].time)
                        } else {
                            let tailBPM = downbeats[startIdx].instantaneousBPM > 20.0 ? downbeats[startIdx].instantaneousBPM : safeBPM
                            let tailBarDur = (60.0 / tailBPM) * (4.0 / Double(safeDen)) * Double(safeNum)
                            dur = Double(sec.measureCount) * tailBarDur
                        }
                    } else {
                        dur = Double(sec.measureCount) * secPerMeasure
                    }
                    sec.startTime = curTime
                    sec.duration = dur
                    sec.startMeasure = curMeasure
                    if !sec.isTrimmed {
                        sec.audioStartTime = curTime
                        sec.originalAudioStartTime = curTime
                        sec.originalDuration = dur
                    }
                    recalculated.append(sec)
                    curTime += dur
                    curMeasure += sec.measureCount
                }

                currentSong.sections = recalculated
                currentSong.defaultSections = recalculated
            }
        }

        if currentSongIndex >= 0 && currentSongIndex < currentSetlist.songs.count {
            currentSetlist.songs[currentSongIndex] = currentSong
        }

        transportPosition.currentBPM = safeBPM
        transportClock.position.currentBPM = safeBPM
        transportDisplayClock.update(with: transportPosition)

        if !currentSong.excludesClickAndGuide {
            if uploadedClickBuffers[currentSong.id] == nil {
                currentSong.clickSource = .generated
            }
            if uploadedGuideBuffers[currentSong.id] == nil {
                currentSong.guideSource = .generated
            }
            if currentSongIndex >= 0 && currentSongIndex < currentSetlist.songs.count {
                currentSetlist.songs[currentSongIndex].clickSource = currentSong.clickSource
                currentSetlist.songs[currentSongIndex].guideSource = currentSong.guideSource
            }
        }

        syncActivePadToCurrentSongIfNeeded()
        rebuildPrecomputedBeatGrid()
        reindexArrangement()
        if !tracks.isEmpty {
            ensureClickAndGuideTracksExist()
        }
        updateSMPTEState(persistDevicePreset: false)
        if isPostSongClickActive {
            activateOrRefreshPostSongClick(mode: postSongClickOriginMode, preserveRunningPhase: true)
        }
        if !isMIDIMuted {
            MIDICueEngine.shared.updateMIDIClockTempo(safeBPM)
        }
        markSessionChanged()
        songAnnouncementCache.removeValue(forKey: currentSong.id)
        warmSongAnnouncementsForActiveWindow()
        objectWillChange.send()
    }

    public func updateCurrentSong(title: String, artist: String, bpm: Double, key: String, sections: [SongSection]) {
        let wasTempoShifted = currentSong.isTempoShifted
        currentSong.title = title
        currentSong.artist = artist
        currentSong.bpm = bpm
        if !wasTempoShifted {
            currentSong.originalBPM = bpm
        }
        currentSong.musicalKey = key
        currentSong.sections = sections
        currentSong.defaultSections = sections
        
        if !currentSong.excludesClickAndGuide {
            if uploadedClickBuffers[currentSong.id] == nil {
                currentSong.clickSource = .generated
            }
            if uploadedGuideBuffers[currentSong.id] == nil {
                currentSong.guideSource = .generated
            }
        }
        
        if currentSongIndex >= 0 && currentSongIndex < currentSetlist.songs.count {
            currentSetlist.songs[currentSongIndex] = currentSong
        }
        
        syncActivePadToCurrentSongIfNeeded()
        
        ensureClickAndGuideTracksExist()
        reindexArrangement()
        updateSMPTEState(persistDevicePreset: false)
        if isPostSongClickActive {
            activateOrRefreshPostSongClick(mode: postSongClickOriginMode, preserveRunningPhase: true)
        }
        updateArrangementWaveform()
        markSessionChanged()
        songAnnouncementCache.removeValue(forKey: currentSong.id)
        warmSongAnnouncementsForActiveWindow()
        objectWillChange.send()
    }
    
    
}
