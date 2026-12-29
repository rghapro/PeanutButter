import Foundation
import Testing
@testable import PeanutButter

@Suite("MIDI Cues Library Projection & Manual Refresh")
struct MIDICuesLibrarySyncTests {

    private struct PraiseFixture {
        let tempRoot: URL
        let cloudSongsDir: URL
        let pkgURL: URL
        let songId: UUID
        let defaultSections: [SongSection]
        let shortSections: [SongSection]
        let bigIntroSections: [SongSection]
        let shortArrId: UUID
        let bigIntroArrId: UUID
        let countIn: SongSection
        let intro: SongSection
        let refrain1: SongSection
        let refrain2: SongSection
        let verse1Default: SongSection
        let verse2Default: SongSection
        let chorus1Default: SongSection
        let verse1Short: SongSection
        let verse2Short: SongSection
        let chorus1Short: SongSection
        let shortCues: [MIDICue]
        let shortArr: SavedArrangement
        let bigIntroArr: SavedArrangement
    }

    private func makePraiseFixture() throws -> PraiseFixture {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("pb-midi-sync-\(UUID().uuidString)", isDirectory: true)
        let cloudSongsDir = tempRoot.appendingPathComponent("Songs", isDirectory: true)
        let pkgURL = cloudSongsDir.appendingPathComponent("Praise.pbsong", isDirectory: true)
        try fm.createDirectory(at: pkgURL, withIntermediateDirectories: true)

        let songId = UUID()
        let countIn = SongSection(name: "Count In", startTime: 0.0, audioStartTime: 0.0, duration: 3.78)
        let intro = SongSection(name: "Intro", startTime: 3.78, audioStartTime: 3.78, duration: 7.56)
        let refrain1 = SongSection(name: "Refrain", startTime: 11.34, audioStartTime: 11.34, duration: 7.56)
        let refrain2 = SongSection(name: "Refrain", startTime: 18.90, audioStartTime: 18.90, duration: 7.56)
        let verse1Default = SongSection(name: "Verse 1", startTime: 26.46, audioStartTime: 26.46, duration: 15.11)
        let verse2Default = SongSection(name: "Verse 2", startTime: 41.57, audioStartTime: 41.57, duration: 15.12)
        let chorus1Default = SongSection(name: "Chorus 1", startTime: 56.69, audioStartTime: 56.69, duration: 15.12)
        let defaultSections = [countIn, intro, refrain1, refrain2, verse1Default, verse2Default, chorus1Default]

        // Short arrangement removes both Refrain sections (15.12s total)
        let verse1Short = SongSection(id: verse1Default.id, name: "Verse 1", startTime: 11.34, audioStartTime: 26.46, duration: 15.11)
        let verse2Short = SongSection(id: verse2Default.id, name: "Verse 2", startTime: 26.46, audioStartTime: 41.57, duration: 15.12)
        let chorus1Short = SongSection(id: chorus1Default.id, name: "Chorus 1", startTime: 41.57, audioStartTime: 56.69, duration: 15.12)
        let shortSections = [countIn, intro, verse1Short, verse2Short, chorus1Short]

        // Big Intro duplicates Intro and removes both Refrains
        let intro2 = SongSection(name: "Intro", startTime: 11.34, audioStartTime: 3.78, duration: 7.56)
        let verse1Big = SongSection(id: verse1Default.id, name: "Verse 1", startTime: 18.90, audioStartTime: 26.46, duration: 15.11)
        let verse2Big = SongSection(id: verse2Default.id, name: "Verse 2", startTime: 34.01, audioStartTime: 41.57, duration: 15.12)
        let chorus1Big = SongSection(id: chorus1Default.id, name: "Chorus 1", startTime: 49.13, audioStartTime: 56.69, duration: 15.12)
        let bigIntroSections = [countIn, intro, intro2, verse1Big, verse2Big, chorus1Big]

        // Cues authored in Short's coordinates
        let shortCues: [MIDICue] = [
            MIDICue(time: 3.78, sectionId: intro.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 1),
            MIDICue(time: 10.40, sectionId: intro.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 2),
            MIDICue(time: 18.00, sectionId: verse1Short.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 3),
            MIDICue(time: 24.60, sectionId: verse1Short.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 4),
            MIDICue(time: 32.10, sectionId: verse2Short.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 5),
            MIDICue(time: 45.40, sectionId: chorus1Short.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 6)
        ]

        let shortArrId = UUID()
        let bigIntroArrId = UUID()
        let shortArr = SavedArrangement(
            id: shortArrId,
            name: "Short",
            sections: shortSections,
            midiCues: shortCues,
            hasCustomMIDICues: true
        )
        let bigIntroArr = SavedArrangement(
            id: bigIntroArrId,
            name: "Big Intro",
            sections: bigIntroSections,
            midiCues: []
        )

        return PraiseFixture(
            tempRoot: tempRoot,
            cloudSongsDir: cloudSongsDir,
            pkgURL: pkgURL,
            songId: songId,
            defaultSections: defaultSections,
            shortSections: shortSections,
            bigIntroSections: bigIntroSections,
            shortArrId: shortArrId,
            bigIntroArrId: bigIntroArrId,
            countIn: countIn,
            intro: intro,
            refrain1: refrain1,
            refrain2: refrain2,
            verse1Default: verse1Default,
            verse2Default: verse2Default,
            chorus1Default: chorus1Default,
            verse1Short: verse1Short,
            verse2Short: verse2Short,
            chorus1Short: chorus1Short,
            shortCues: shortCues,
            shortArr: shortArr,
            bigIntroArr: bigIntroArr
        )
    }

    private func writePackageMetadata(_ meta: SongPackageMetadata, to pkgURL: URL) throws {
        let data = try JSONEncoder().encode(meta)
        try data.write(to: pkgURL.appendingPathComponent("song.json"), options: .atomic)
    }

    private func readPackageMetadata(from pkgURL: URL) throws -> SongPackageMetadata {
        let data = try Data(contentsOf: pkgURL.appendingPathComponent("song.json"))
        return try JSONDecoder().decode(SongPackageMetadata.self, from: data)
    }

    @Test("Saving MIDI cues from an edited arrangement projects onto defaultSections and leaves zero cues in removed Refrains")
    @MainActor
    func saveFromShortArrangementProjectsOntoDefaultAndReAddIsClean() throws {
        let fx = try makePraiseFixture()
        defer { try? FileManager.default.removeItem(at: fx.tempRoot) }

        let initialMeta = SongPackageMetadata(
            id: fx.songId,
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.defaultSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [fx.bigIntroArr, fx.shortArr],
            activeArrangementId: nil,
            tracks: [],
            midiCues: [],
            defaultMidiCues: []
        )
        try writePackageMetadata(initialMeta, to: fx.pkgURL)

        let engine = MultitrackAudioEngine()
        var shortSong = Song(
            id: fx.songId,
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.shortSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [fx.bigIntroArr, fx.shortArr],
            activeArrangementId: fx.shortArrId,
            defaultMidiCues: [],
            midiCues: fx.shortCues
        )
        shortSong.proPresenterPlaylist = 3
        shortSong.proPresenterPlaylistItem = 7
        engine.currentSetlist = Setlist(name: "Saturday", songs: [shortSong])
        engine.currentSongIndex = 0
        engine.currentSong = shortSong

        _ = engine.saveMIDICuesToLibrary(forSongIndex: 0, libraryPackageURLOverride: fx.pkgURL)

        let savedMeta = try readPackageMetadata(from: fx.pkgURL)
        #expect(savedMeta.activeArrangementId == nil)
        #expect(savedMeta.sections.count == fx.defaultSections.count)
        #expect(savedMeta.defaultSections.count == fx.defaultSections.count)
        #expect(savedMeta.defaultMidiCues?.count == fx.shortCues.count)
        #expect(savedMeta.midiCues.count == fx.shortCues.count)
        #expect(savedMeta.proPresenterPlaylist == 3)
        #expect(savedMeta.proPresenterPlaylistItem == 7)

        // Zero cues in either removed Refrain section (11.34s ..< 26.46s)
        let refrainCues = (savedMeta.defaultMidiCues ?? []).filter {
            $0.sectionId == fx.refrain1.id || $0.sectionId == fx.refrain2.id ||
            ($0.time >= fx.refrain1.startTime - 0.005 && $0.time < fx.verse1Default.startTime - 0.005)
        }
        #expect(refrainCues.isEmpty)

        // Verse 1 cues shifted by +15.12s (from 18.00/24.60 in Short to 33.12/39.72 in Default)
        let v1Cues = (savedMeta.defaultMidiCues ?? []).filter { $0.sectionId == fx.verse1Default.id }
        #expect(v1Cues.count == 2)
        #expect(abs(v1Cues[0].time - (fx.verse1Default.startTime + (18.00 - fx.verse1Short.startTime))) < 0.02)
        #expect(abs(v1Cues[1].time - (fx.verse1Default.startTime + (24.60 - fx.verse1Short.startTime))) < 0.02)

        // Short arrangement keeps its shifted cues inside savedArrangements
        let savedShort = savedMeta.savedArrangements.first { $0.id == fx.shortArrId }
        #expect(savedShort?.midiCues.count == fx.shortCues.count)
        #expect(abs((savedShort?.midiCues.first(where: { $0.secondaryValue == 3 })?.time ?? -1) - 18.00) < 0.02)

        // Re-adding Praise from the library via loadSongMetadataOnly + resetToCleanLibraryDefault lands cleanly
        var reloaded = try PlaybackFileManager.shared.loadSongMetadataOnly(from: fx.pkgURL)
        reloaded.resetToCleanLibraryDefault(preserveDefaultCues: true)
        #expect(reloaded.activeArrangementId == nil)
        #expect(reloaded.midiCues.count == fx.shortCues.count)
        let reloadedRefrainCues = reloaded.midiCues.filter {
            $0.sectionId == fx.refrain1.id || $0.sectionId == fx.refrain2.id ||
            ($0.time >= fx.refrain1.startTime - 0.005 && $0.time < fx.verse1Default.startTime - 0.005)
        }
        #expect(reloadedRefrainCues.isEmpty)
    }

    @Test("Saving from Short preserves pre-existing Default cues inside removed Refrain sections")
    @MainActor
    func saveFromShortPreservesExistingDefaultCuesInRemovedSections() throws {
        let fx = try makePraiseFixture()
        defer { try? FileManager.default.removeItem(at: fx.tempRoot) }

        let existingRefrainCue = MIDICue(
            time: 14.50,
            sectionId: fx.refrain1.id,
            bus: .lights1,
            messageType: .note,
            primaryValue: 40,
            secondaryValue: 10
        )
        let existingOldV1Cue = MIDICue(
            time: 28.00,
            sectionId: fx.verse1Default.id,
            bus: .lyrics,
            messageType: .note,
            primaryValue: 19,
            secondaryValue: 99
        )
        let initialMeta = SongPackageMetadata(
            id: fx.songId,
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.defaultSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [fx.bigIntroArr, fx.shortArr],
            activeArrangementId: nil,
            tracks: [],
            midiCues: [existingRefrainCue, existingOldV1Cue],
            defaultMidiCues: [existingRefrainCue, existingOldV1Cue]
        )
        try writePackageMetadata(initialMeta, to: fx.pkgURL)

        let engine = MultitrackAudioEngine()
        let shortSong = Song(
            id: fx.songId,
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.shortSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [fx.bigIntroArr, fx.shortArr],
            activeArrangementId: fx.shortArrId,
            defaultMidiCues: [existingRefrainCue, existingOldV1Cue],
            midiCues: fx.shortCues
        )
        engine.currentSetlist = Setlist(name: "Saturday", songs: [shortSong])
        engine.currentSongIndex = 0
        engine.currentSong = shortSong

        _ = engine.saveMIDICuesToLibrary(forSongIndex: 0, libraryPackageURLOverride: fx.pkgURL)

        let savedMeta = try readPackageMetadata(from: fx.pkgURL)
        let defCues = savedMeta.defaultMidiCues ?? []
        // 6 projected cues from Short + 1 preserved Lights cue in removed Refrain 1 (old Verse 1 cue replaced)
        #expect(defCues.count == fx.shortCues.count + 1)
        let preserved = defCues.filter { $0.sectionId == fx.refrain1.id && $0.bus == .lights1 && $0.primaryValue == 40 }
        #expect(preserved.count == 1)
        #expect(abs(preserved[0].time - 14.50) < 0.01)
        #expect(!defCues.contains(where: { $0.secondaryValue == 99 }))
    }

    @Test("syncLibraryArrangements does not auto-pull or overwrite MIDI cues on existing setlist songs")
    @MainActor
    func syncLibraryArrangementsDoesNotAutoPullMIDICues() throws {
        let fx = try makePraiseFixture()
        defer { try? FileManager.default.removeItem(at: fx.tempRoot) }

        let initialMeta = SongPackageMetadata(
            id: fx.songId,
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.defaultSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [fx.bigIntroArr, fx.shortArr],
            activeArrangementId: nil,
            tracks: [],
            midiCues: [],
            defaultMidiCues: []
        )
        try writePackageMetadata(initialMeta, to: fx.pkgURL)

        let saveEngine = MultitrackAudioEngine()
        let authorSong = Song(
            id: fx.songId,
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.shortSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [fx.bigIntroArr, fx.shortArr],
            activeArrangementId: fx.shortArrId,
            defaultMidiCues: [],
            midiCues: fx.shortCues
        )
        saveEngine.currentSetlist = Setlist(name: "Saturday", songs: [authorSong])
        saveEngine.currentSongIndex = 0
        saveEngine.currentSong = authorSong
        _ = saveEngine.saveMIDICuesToLibrary(forSongIndex: 0, libraryPackageURLOverride: fx.pkgURL)

        let existingShortCue = MIDICue(
            time: 5.25,
            sectionId: fx.intro.id,
            bus: .lyrics,
            messageType: .note,
            primaryValue: 19,
            secondaryValue: 42
        )
        let emptyDefaultCopy = Song(
            id: UUID(),
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.defaultSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [
                SavedArrangement(id: fx.bigIntroArrId, name: "Big Intro", sections: fx.bigIntroSections, midiCues: []),
                SavedArrangement(id: fx.shortArrId, name: "Short", sections: fx.shortSections, midiCues: [existingShortCue], hasCustomMIDICues: true)
            ],
            activeArrangementId: nil,
            defaultMidiCues: [],
            midiCues: []
        )
        let editedShortCopy = Song(
            id: UUID(),
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.shortSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [
                SavedArrangement(id: fx.bigIntroArrId, name: "Big Intro", sections: fx.bigIntroSections, midiCues: []),
                SavedArrangement(id: fx.shortArrId, name: "Short", sections: fx.shortSections, midiCues: [existingShortCue], hasCustomMIDICues: true)
            ],
            activeArrangementId: fx.shortArrId,
            defaultMidiCues: [],
            midiCues: [existingShortCue]
        )
        let emptyBigIntroCopy = Song(
            id: UUID(),
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.bigIntroSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [
                SavedArrangement(id: fx.bigIntroArrId, name: "Big Intro", sections: fx.bigIntroSections, midiCues: []),
                SavedArrangement(id: fx.shortArrId, name: "Short", sections: fx.shortSections, midiCues: [existingShortCue], hasCustomMIDICues: true)
            ],
            activeArrangementId: fx.bigIntroArrId,
            defaultMidiCues: [],
            midiCues: []
        )

        let openEngine = MultitrackAudioEngine()
        openEngine.currentSetlist = Setlist(name: "Sunday", songs: [emptyDefaultCopy, editedShortCopy, emptyBigIntroCopy])
        openEngine.currentSongIndex = 0
        openEngine.currentSong = emptyDefaultCopy
        openEngine.syncLibraryArrangementsForCurrentSetlist(
            cloudSongsDirOverride: fx.cloudSongsDir,
            localSongsDirOverride: fx.tempRoot.appendingPathComponent("LocalEmpty", isDirectory: true),
            cloudRootOverride: fx.tempRoot
        )

        // Existing setlist songs must NOT auto-pull MIDI cues (active or inside savedArrangements)
        #expect(openEngine.currentSong.midiCues.isEmpty)
        #expect(openEngine.currentSetlist.songs[0].midiCues.isEmpty)
        #expect(openEngine.currentSetlist.songs[0].savedArrangements.first(where: { $0.id == fx.shortArrId })?.midiCues.count == 1)
        #expect(openEngine.currentSetlist.songs[0].savedArrangements.first(where: { $0.id == fx.shortArrId })?.midiCues[0].secondaryValue == 42)
        #expect(openEngine.currentSetlist.songs[1].midiCues.count == 1)
        #expect(openEngine.currentSetlist.songs[1].midiCues[0].secondaryValue == 42)
        #expect(openEngine.currentSetlist.songs[2].midiCues.isEmpty)
    }

    @Test("Explicit refreshMIDICuesFromLibrary pulls and projects saved library cues onto Default, Short, and Big Intro")
    @MainActor
    func manualRefreshPullsAndProjectsOntoAllArrangements() throws {
        let fx = try makePraiseFixture()
        defer { try? FileManager.default.removeItem(at: fx.tempRoot) }

        let initialMeta = SongPackageMetadata(
            id: fx.songId,
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.defaultSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [fx.bigIntroArr, fx.shortArr],
            activeArrangementId: nil,
            tracks: [],
            midiCues: [],
            defaultMidiCues: []
        )
        try writePackageMetadata(initialMeta, to: fx.pkgURL)

        let saveEngine = MultitrackAudioEngine()
        let authorSong = Song(
            id: fx.songId,
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.shortSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [fx.bigIntroArr, fx.shortArr],
            activeArrangementId: fx.shortArrId,
            defaultMidiCues: [],
            midiCues: fx.shortCues
        )
        saveEngine.currentSetlist = Setlist(name: "Saturday", songs: [authorSong])
        saveEngine.currentSongIndex = 0
        saveEngine.currentSong = authorSong
        _ = saveEngine.saveMIDICuesToLibrary(forSongIndex: 0, libraryPackageURLOverride: fx.pkgURL)

        let defaultCopy = Song(
            id: UUID(),
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.defaultSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [fx.bigIntroArr, fx.shortArr],
            activeArrangementId: nil,
            defaultMidiCues: [],
            midiCues: []
        )
        let shortCopy = Song(
            id: UUID(),
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.shortSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [fx.bigIntroArr, fx.shortArr],
            activeArrangementId: fx.shortArrId,
            defaultMidiCues: [],
            midiCues: []
        )
        let bigIntroCopy = Song(
            id: UUID(),
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.bigIntroSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [fx.bigIntroArr, fx.shortArr],
            activeArrangementId: fx.bigIntroArrId,
            defaultMidiCues: [],
            midiCues: []
        )

        let openEngine = MultitrackAudioEngine()
        openEngine.currentSetlist = Setlist(name: "Sunday", songs: [defaultCopy, shortCopy, bigIntroCopy])
        openEngine.currentSongIndex = 0
        openEngine.currentSong = defaultCopy

        _ = openEngine.refreshMIDICuesFromLibrary(forSongIndex: 0, libraryPackageURLOverride: fx.pkgURL)
        _ = openEngine.refreshMIDICuesFromLibrary(forSongIndex: 1, libraryPackageURLOverride: fx.pkgURL)
        _ = openEngine.refreshMIDICuesFromLibrary(forSongIndex: 2, libraryPackageURLOverride: fx.pkgURL)

        let refreshedDefault = openEngine.currentSetlist.songs[0]
        #expect(refreshedDefault.midiCues.count == fx.shortCues.count)
        #expect(refreshedDefault.midiCues.filter { $0.sectionId == fx.refrain1.id || $0.sectionId == fx.refrain2.id }.isEmpty)
        #expect(openEngine.currentSong.midiCues.count == fx.shortCues.count)

        let refreshedShort = openEngine.currentSetlist.songs[1]
        #expect(refreshedShort.midiCues.count == fx.shortCues.count)
        #expect(abs((refreshedShort.midiCues.first(where: { $0.secondaryValue == 3 })?.time ?? -1) - 18.00) < 0.02)

        let refreshedBigIntro = openEngine.currentSetlist.songs[2]
        let bigV1Cue = refreshedBigIntro.midiCues.first { $0.secondaryValue == 3 }
        #expect(bigV1Cue != nil)
        #expect(abs((bigV1Cue?.time ?? -1) - (18.90 + (18.00 - fx.verse1Short.startTime))) < 0.02)
    }

    @Test("Recovers properly projected Default cues from previously corrupted package on manual refresh while leaving setlist sync untouched")
    @MainActor
    func recoversFromCorruptedEmptyDefaultMidiCuesPackageOnManualRefresh() throws {
        let fx = try makePraiseFixture()
        defer { try? FileManager.default.removeItem(at: fx.tempRoot) }

        // Mimic the exact corrupted Praise.pbsong state on disk:
        // defaultMidiCues == [], meta.midiCues holds Short's raw shifted cues
        let corruptedMeta = SongPackageMetadata(
            id: fx.songId,
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.defaultSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [fx.bigIntroArr, fx.shortArr],
            activeArrangementId: nil,
            tracks: [],
            midiCues: fx.shortCues,
            defaultMidiCues: []
        )
        try writePackageMetadata(corruptedMeta, to: fx.pkgURL)

        let engine = MultitrackAudioEngine()
        let recovered = engine.resolvedLibraryDefaultMIDICues(from: corruptedMeta)
        #expect(recovered.count == fx.shortCues.count)
        let refrainCues = recovered.filter {
            $0.sectionId == fx.refrain1.id || $0.sectionId == fx.refrain2.id ||
            ($0.time >= fx.refrain1.startTime - 0.005 && $0.time < fx.verse1Default.startTime - 0.005)
        }
        #expect(refrainCues.isEmpty)
        let v1Cues = recovered.filter { $0.sectionId == fx.verse1Default.id }
        #expect(v1Cues.count == 2)
        #expect(abs(v1Cues[0].time - (fx.verse1Default.startTime + (18.00 - fx.verse1Short.startTime))) < 0.02)

        let defaultSong = Song(
            id: fx.songId,
            title: "Praise",
            artist: "Test Artist",
            bpm: 127.0,
            originalBPM: 127.0,
            timeSignatureNumerator: 4,
            timeSignatureDenominator: 4,
            musicalKey: "A",
            sections: fx.defaultSections,
            defaultSections: fx.defaultSections,
            savedArrangements: [fx.bigIntroArr, fx.shortArr],
            defaultMidiCues: [],
            midiCues: []
        )
        engine.currentSetlist = Setlist(name: "Sunday", songs: [defaultSong])
        engine.currentSongIndex = 0
        engine.currentSong = defaultSong

        // Setlist sync leaves existing song untouched
        engine.syncLibraryArrangementsForCurrentSetlist(
            cloudSongsDirOverride: fx.cloudSongsDir,
            localSongsDirOverride: fx.tempRoot.appendingPathComponent("LocalEmpty", isDirectory: true),
            cloudRootOverride: fx.tempRoot
        )
        #expect(engine.currentSong.midiCues.isEmpty)

        // Explicit refresh recovers and projects properly with zero cues in removed Refrains
        _ = engine.refreshMIDICuesFromLibrary(forSongIndex: 0, libraryPackageURLOverride: fx.pkgURL)
        #expect(engine.currentSong.midiCues.count == fx.shortCues.count)
        #expect(engine.currentSong.midiCues.filter { $0.sectionId == fx.refrain1.id || $0.sectionId == fx.refrain2.id }.isEmpty)
    }

    private func withRestoredAutoSaveDefault(_ body: () throws -> Void) rethrows {
        let key = "PB_AutoSaveMIDICuesToLibrary"
        let prev = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer {
            if let prev {
                UserDefaults.standard.set(prev, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        try body()
    }

    @Test("Closing MIDI Edit Mode auto-saves projected cues to library and shows toast pill")
    @MainActor
    func closeMIDIEditModeAutoSavesProjectedCuesAndShowsToast() throws {
        try withRestoredAutoSaveDefault {
            let fx = try makePraiseFixture()
            defer { try? FileManager.default.removeItem(at: fx.tempRoot) }

            let initialMeta = SongPackageMetadata(
                id: fx.songId,
                title: "Praise",
                artist: "Test Artist",
                bpm: 127.0,
                originalBPM: 127.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                musicalKey: "A",
                sections: fx.defaultSections,
                defaultSections: fx.defaultSections,
                savedArrangements: [fx.bigIntroArr, fx.shortArr],
                activeArrangementId: nil,
                tracks: [],
                midiCues: [],
                defaultMidiCues: []
            )
            try writePackageMetadata(initialMeta, to: fx.pkgURL)

            let engine = MultitrackAudioEngine()
            engine.autoSaveMIDICuesToLibrary = true
            engine.midiCuesAutoSavePackageOverride = fx.pkgURL
            engine.runMIDICuesAutoSaveSynchronously = true
            engine.isMIDIMuted = true

            let shortSong = Song(
                id: fx.songId,
                title: "Praise",
                artist: "Test Artist",
                bpm: 127.0,
                originalBPM: 127.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                musicalKey: "A",
                sections: fx.shortSections,
                defaultSections: fx.defaultSections,
                savedArrangements: [fx.bigIntroArr, fx.shortArr],
                activeArrangementId: fx.shortArrId,
                defaultMidiCues: [],
                midiCues: fx.shortCues
            )
            engine.currentSetlist = Setlist(name: "Saturday", songs: [shortSong])
            engine.currentSongIndex = 0
            engine.currentSong = shortSong

            engine.toggleEditDrawer()
            engine.selectEditDrawerItem(.midiCues)

            let newV1Cue = MIDICue(
                time: 14.00,
                sectionId: fx.verse1Short.id,
                bus: .lyrics,
                messageType: .note,
                primaryValue: 19,
                secondaryValue: 77
            )
            engine.addMIDICue(newV1Cue)
            #expect(engine.dirtyMIDICuesSongIds.contains(fx.songId))
            #expect(engine.midiCuesAutoSaveToast == nil)

            engine.closeEditMode()

            #expect(!engine.dirtyMIDICuesSongIds.contains(fx.songId))
            #expect(engine.midiCuesAutoSaveToast == "MIDI Cues Saved Locally")

            let savedMeta = try readPackageMetadata(from: fx.pkgURL)
            #expect(savedMeta.activeArrangementId == nil)
            let defCues = savedMeta.defaultMidiCues ?? []
            #expect(defCues.count == fx.shortCues.count + 1)
            let refrainCues = defCues.filter {
                $0.sectionId == fx.refrain1.id || $0.sectionId == fx.refrain2.id ||
                ($0.time >= fx.refrain1.startTime - 0.005 && $0.time < fx.verse1Default.startTime - 0.005)
            }
            #expect(refrainCues.isEmpty)
            #expect(defCues.contains(where: { $0.secondaryValue == 77 && $0.sectionId == fx.verse1Default.id }))
        }
    }

    @Test("Switching away from MIDI Cues drawer tab flushes pending auto-save")
    @MainActor
    func switchingDrawerTabFlushesMIDICuesAutoSave() throws {
        try withRestoredAutoSaveDefault {
            let fx = try makePraiseFixture()
            defer { try? FileManager.default.removeItem(at: fx.tempRoot) }

            let initialMeta = SongPackageMetadata(
                id: fx.songId,
                title: "Praise",
                artist: "Test Artist",
                bpm: 127.0,
                originalBPM: 127.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                musicalKey: "A",
                sections: fx.defaultSections,
                defaultSections: fx.defaultSections,
                savedArrangements: [],
                activeArrangementId: nil,
                tracks: [],
                midiCues: [],
                defaultMidiCues: []
            )
            try writePackageMetadata(initialMeta, to: fx.pkgURL)

            let engine = MultitrackAudioEngine()
            engine.autoSaveMIDICuesToLibrary = true
            engine.midiCuesAutoSavePackageOverride = fx.pkgURL
            engine.runMIDICuesAutoSaveSynchronously = true
            engine.isMIDIMuted = true

            let song = Song(
                id: fx.songId,
                title: "Praise",
                artist: "Test Artist",
                bpm: 127.0,
                originalBPM: 127.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                musicalKey: "A",
                sections: fx.defaultSections,
                defaultSections: fx.defaultSections,
                defaultMidiCues: [],
                midiCues: []
            )
            engine.currentSetlist = Setlist(name: "Saturday", songs: [song])
            engine.currentSongIndex = 0
            engine.currentSong = song

            engine.toggleEditDrawer()
            engine.selectEditDrawerItem(.midiCues)
            engine.addMIDICue(MIDICue(time: 4.5, sectionId: fx.intro.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 11))

            engine.selectEditDrawerItem(.songSections)

            let savedMeta = try readPackageMetadata(from: fx.pkgURL)
            #expect(savedMeta.defaultMidiCues?.count == 1)
            #expect(savedMeta.defaultMidiCues?[0].secondaryValue == 11)
            #expect(engine.midiCuesAutoSaveToast == "MIDI Cues Saved Locally")
        }
    }

    @Test("Clear All MIDI Cues guardrail skips auto-save and leaves library package intact")
    @MainActor
    func clearAllMIDICuesDoesNotAutoSaveToLibrary() throws {
        try withRestoredAutoSaveDefault {
            let fx = try makePraiseFixture()
            defer { try? FileManager.default.removeItem(at: fx.tempRoot) }

            let originalCue = MIDICue(time: 4.0, sectionId: fx.intro.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 33)
            let initialMeta = SongPackageMetadata(
                id: fx.songId,
                title: "Praise",
                artist: "Test Artist",
                bpm: 127.0,
                originalBPM: 127.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                musicalKey: "A",
                sections: fx.defaultSections,
                defaultSections: fx.defaultSections,
                savedArrangements: [],
                activeArrangementId: nil,
                tracks: [],
                midiCues: [originalCue],
                defaultMidiCues: [originalCue]
            )
            try writePackageMetadata(initialMeta, to: fx.pkgURL)

            let engine = MultitrackAudioEngine()
            engine.autoSaveMIDICuesToLibrary = true
            engine.midiCuesAutoSavePackageOverride = fx.pkgURL
            engine.runMIDICuesAutoSaveSynchronously = true
            engine.isMIDIMuted = true

            let song = Song(
                id: fx.songId,
                title: "Praise",
                artist: "Test Artist",
                bpm: 127.0,
                originalBPM: 127.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                musicalKey: "A",
                sections: fx.defaultSections,
                defaultSections: fx.defaultSections,
                defaultMidiCues: [originalCue],
                midiCues: [originalCue]
            )
            engine.currentSetlist = Setlist(name: "Saturday", songs: [song])
            engine.currentSongIndex = 0
            engine.currentSong = song

            engine.toggleEditDrawer()
            engine.selectEditDrawerItem(.midiCues)
            engine.addMIDICue(MIDICue(time: 6.0, sectionId: fx.intro.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 34))
            engine.clearAllMIDICues()
            engine.closeEditMode()

            #expect(engine.currentSong.midiCues.isEmpty)
            #expect(engine.midiCuesAutoSaveToast == nil)
            let savedMeta = try readPackageMetadata(from: fx.pkgURL)
            #expect(savedMeta.defaultMidiCues?.count == 1)
            #expect(savedMeta.defaultMidiCues?[0].secondaryValue == 33)
        }
    }

    @Test("Disabling Auto-Save MIDI Cues toggle pauses library writes and does not retroactively push edits")
    @MainActor
    func disabledAutoSaveToggleSkipsWritesWithoutRetroactivePush() throws {
        try withRestoredAutoSaveDefault {
            let fx = try makePraiseFixture()
            defer { try? FileManager.default.removeItem(at: fx.tempRoot) }

            let originalCue = MIDICue(time: 4.0, sectionId: fx.intro.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 21)
            let initialMeta = SongPackageMetadata(
                id: fx.songId,
                title: "Praise",
                artist: "Test Artist",
                bpm: 127.0,
                originalBPM: 127.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                musicalKey: "A",
                sections: fx.defaultSections,
                defaultSections: fx.defaultSections,
                savedArrangements: [],
                activeArrangementId: nil,
                tracks: [],
                midiCues: [originalCue],
                defaultMidiCues: [originalCue]
            )
            try writePackageMetadata(initialMeta, to: fx.pkgURL)

            let engine = MultitrackAudioEngine()
            engine.autoSaveMIDICuesToLibrary = false
            engine.midiCuesAutoSavePackageOverride = fx.pkgURL
            engine.runMIDICuesAutoSaveSynchronously = true
            engine.isMIDIMuted = true

            let song = Song(
                id: fx.songId,
                title: "Praise",
                artist: "Test Artist",
                bpm: 127.0,
                originalBPM: 127.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                musicalKey: "A",
                sections: fx.defaultSections,
                defaultSections: fx.defaultSections,
                defaultMidiCues: [originalCue],
                midiCues: [originalCue]
            )
            engine.currentSetlist = Setlist(name: "Saturday", songs: [song])
            engine.currentSongIndex = 0
            engine.currentSong = song

            engine.toggleEditDrawer()
            engine.selectEditDrawerItem(.midiCues)
            engine.addMIDICue(MIDICue(time: 6.0, sectionId: fx.intro.id, bus: .lyrics, messageType: .note, primaryValue: 19, secondaryValue: 22))
            engine.closeEditMode()

            #expect(engine.midiCuesAutoSaveToast == nil)
            #expect(!engine.dirtyMIDICuesSongIds.contains(fx.songId))
            let afterPaused = try readPackageMetadata(from: fx.pkgURL)
            #expect(afterPaused.defaultMidiCues?.count == 1)

            // Re-enabling without making a new edit must not retroactively push the paused edit
            engine.autoSaveMIDICuesToLibrary = true
            engine.toggleEditDrawer()
            engine.selectEditDrawerItem(.midiCues)
            engine.closeEditMode()

            #expect(engine.midiCuesAutoSaveToast == nil)
            let afterReenableNoEdit = try readPackageMetadata(from: fx.pkgURL)
            #expect(afterReenableNoEdit.defaultMidiCues?.count == 1)
        }
    }

    @Test("Opening and closing MIDI Edit Mode without edits does not write or show a toast")
    @MainActor
    func closingCleanMIDIEditModeDoesNotWriteOrToast() throws {
        try withRestoredAutoSaveDefault {
            let fx = try makePraiseFixture()
            defer { try? FileManager.default.removeItem(at: fx.tempRoot) }

            let initialMeta = SongPackageMetadata(
                id: fx.songId,
                title: "Praise",
                artist: "Test Artist",
                bpm: 127.0,
                originalBPM: 127.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                musicalKey: "A",
                sections: fx.defaultSections,
                defaultSections: fx.defaultSections,
                savedArrangements: [],
                activeArrangementId: nil,
                tracks: [],
                midiCues: [],
                defaultMidiCues: []
            )
            try writePackageMetadata(initialMeta, to: fx.pkgURL)

            let engine = MultitrackAudioEngine()
            engine.autoSaveMIDICuesToLibrary = true
            engine.midiCuesAutoSavePackageOverride = fx.pkgURL
            engine.runMIDICuesAutoSaveSynchronously = true

            let song = Song(
                id: fx.songId,
                title: "Praise",
                artist: "Test Artist",
                bpm: 127.0,
                originalBPM: 127.0,
                timeSignatureNumerator: 4,
                timeSignatureDenominator: 4,
                musicalKey: "A",
                sections: fx.defaultSections,
                defaultSections: fx.defaultSections,
                defaultMidiCues: [],
                midiCues: []
            )
            engine.currentSetlist = Setlist(name: "Saturday", songs: [song])
            engine.currentSongIndex = 0
            engine.currentSong = song

            let modBefore = try FileManager.default.attributesOfItem(atPath: fx.pkgURL.appendingPathComponent("song.json").path)[.modificationDate] as? Date
            engine.toggleEditDrawer()
            engine.selectEditDrawerItem(.midiCues)
            engine.closeEditMode()
            let modAfter = try FileManager.default.attributesOfItem(atPath: fx.pkgURL.appendingPathComponent("song.json").path)[.modificationDate] as? Date

            #expect(engine.midiCuesAutoSaveToast == nil)
            #expect(modBefore == modAfter)
        }
    }
}
