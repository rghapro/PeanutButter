import Foundation
import Testing
@testable import PeanutButter

@Suite("Service Types & Cloud Sync")
struct ServiceTypeTests {

    @Test
    func serviceStartTimeParsingSortingAndFormatting() {
        let parsed = ServiceStartTime.parse("11:00 AM, 9:00 AM, 9:00 AM • 18:30")
        #expect(parsed.count == 3)
        #expect(parsed[0] == ServiceStartTime(hour: 9, minute: 0))
        #expect(parsed[1] == ServiceStartTime(hour: 11, minute: 0))
        #expect(parsed[2] == ServiceStartTime(hour: 18, minute: 30))
        #expect(ServiceStartTime.formatList(parsed) == "9:00 AM, 11:00 AM, 6:30 PM")
        #expect(ServiceStartTime.parse("None").isEmpty)
        #expect(ServiceStartTime.parse(nil as String?).isEmpty)
        #expect(ServiceStartTime.parse(nil as [String]?).isEmpty)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let baseDate = cal.date(from: DateComponents(year: 2027, month: 1, day: 17, hour: 0, minute: 0))!
        let merged = parsed[1].toDate(on: baseDate, calendar: cal)
        #expect(cal.component(.hour, from: merged) == 11)
        #expect(cal.component(.minute, from: merged) == 0)
        #expect(cal.component(.day, from: merged) == 17)
    }

    @Test
    func profileNextWeekdayAndTemplateRendering() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        // Friday, Jan 1, 2027 (weekday 6)
        let friday = cal.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12, minute: 0))!

        let sunday = ServiceTypeProfile(
            name: "Sunday Morning",
            defaultWeekday: 1,
            startTimes: [ServiceStartTime(hour: 11, minute: 0), ServiceStartTime(hour: 9, minute: 0)],
            nameTemplate: "{Name} - {M.d.yy}",
            defaultSaveToCloud: true
        )
        #expect(sunday.weekdaySummary == "Sundays")
        #expect(sunday.formattedStartTimes == "9:00 AM, 11:00 AM")

        let nextSun = sunday.nextOccurrenceDate(from: friday, calendar: cal)
        #expect(cal.component(.year, from: nextSun) == 2027)
        #expect(cal.component(.month, from: nextSun) == 1)
        #expect(cal.component(.day, from: nextSun) == 3)
        #expect(sunday.renderSetlistName(for: nextSun, calendar: cal) == "Sunday Morning - 1.3.27")

        let fridayProfile = ServiceTypeProfile(
            name: "Prayer Night",
            defaultWeekday: 6,
            startTimes: [ServiceStartTime(hour: 19, minute: 0)],
            nameTemplate: "PRAYER - {M/d/yy} ({MMM d})"
        )
        let sameDay = fridayProfile.nextOccurrenceDate(from: friday, calendar: cal)
        #expect(cal.component(.day, from: sameDay) == 1)
        #expect(fridayProfile.renderSetlistName(for: sameDay, calendar: cal) == "PRAYER - 1/1/27 (Jan 1)")

        let anyDay = ServiceTypeProfile(name: "Special", defaultWeekday: nil, nameTemplate: nil)
        #expect(anyDay.weekdaySummary == "Any day")
        #expect(anyDay.nextOccurrenceDate(from: friday, calendar: cal) == friday)
        #expect(anyDay.renderSetlistName(for: friday, calendar: cal) == "Special")
    }

    @MainActor
    @Test
    func cloudSyncMergeEditAndDeleteTombstones() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("PBServiceTypes-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let localA = root.appendingPathComponent("macA_service_types.json")
        let localB = root.appendingPathComponent("macB_service_types.json")
        let cloudFile = root.appendingPathComponent("cloud/service_types.json")

        let macA = ServiceTypeManager(localFileURLOverride: localA, cloudFileURLOverride: cloudFile)
        let macB = ServiceTypeManager(localFileURLOverride: localB, cloudFileURLOverride: cloudFile)

        // Create on Mac A -> syncs to Cloud & Mac B
        var sunday = ServiceTypeProfile(
            name: "Sunday Morning",
            defaultWeekday: 1,
            startTimes: [ServiceStartTime(hour: 9, minute: 0), ServiceStartTime(hour: 11, minute: 0)],
            nameTemplate: "{Name} - {M.d.yy}",
            defaultSaveToCloud: true
        )
        macA.save(sunday)
        #expect(fm.fileExists(atPath: cloudFile.path))

        macB.reload()
        #expect(macB.serviceTypes.count == 1)
        #expect(macB.serviceTypes[0].id == sunday.id)
        #expect(macB.serviceTypes[0].formattedStartTimes == "9:00 AM, 11:00 AM")

        // Edit on Mac B -> syncs back to Mac A
        sunday.startTimes = [ServiceStartTime(hour: 8, minute: 30), ServiceStartTime(hour: 10, minute: 30)]
        sunday.name = "Main Service"
        macB.save(sunday)

        macA.reload()
        #expect(macA.serviceTypes.count == 1)
        #expect(macA.serviceTypes[0].name == "Main Service")
        #expect(macA.serviceTypes[0].formattedStartTimes == "8:30 AM, 10:30 AM")

        // Delete on Mac A -> tombstone prevents resurrection from Mac B's stale local cache
        macA.delete(id: sunday.id)
        #expect(macA.serviceTypes.isEmpty)

        macB.reload()
        #expect(macB.serviceTypes.isEmpty)

        // Unlinked service type detection
        let sampleItems = [
            SetlistLibraryItem(
                id: root.appendingPathComponent("1.pbsession"),
                url: root.appendingPathComponent("1.pbsession"),
                name: "Christmas Eve",
                songCount: 4,
                formattedDate: "Dec 24, 2026",
                formattedDuration: "20:00",
                artworks: [],
                modifiedDate: Date(),
                source: .local,
                isDownloaded: true,
                hasCloudUpdate: false,
                serviceType: "Christmas Eve"
            ),
            SetlistLibraryItem(
                id: root.appendingPathComponent("2.pbsession"),
                url: root.appendingPathComponent("2.pbsession"),
                name: "Youth 1",
                songCount: 3,
                formattedDate: "Jan 6, 2027",
                formattedDuration: "15:00",
                artworks: [],
                modifiedDate: Date(),
                source: .local,
                isDownloaded: true,
                hasCloudUpdate: false,
                serviceType: "Youth"
            ),
            SetlistLibraryItem(
                id: root.appendingPathComponent("3.pbsession"),
                url: root.appendingPathComponent("3.pbsession"),
                name: "Legacy Unset",
                songCount: 2,
                formattedDate: "Jan 8, 2027",
                formattedDuration: "10:00",
                artworks: [],
                modifiedDate: Date(),
                source: .local,
                isDownloaded: true,
                hasCloudUpdate: false,
                serviceType: "None"
            )
        ]
        #expect(ServiceTypeManager.normalizedServiceTypeName("None") == nil)
        #expect(ServiceTypeManager.normalizedServiceTypeName("  none ") == nil)
        #expect(macA.unlinkedServiceTypeNames(from: sampleItems) == ["Christmas Eve", "Youth"])
        _ = macA.importFromExistingSetlistName("Christmas Eve")
        #expect(macA.unlinkedServiceTypeNames(from: sampleItems) == ["Youth"])

        // Offline local-only manager works without Cloud
        let offlineFile = root.appendingPathComponent("offline_service_types.json")
        let offlineMgr = ServiceTypeManager(localFileURLOverride: offlineFile, cloudFileURLOverride: nil)
        offlineMgr.save(ServiceTypeProfile(name: "Rehearsal", defaultSaveToCloud: false))
        #expect(offlineMgr.serviceTypes.count == 1)
    }

    @Test
    func sessionMetadataRoundTripAndLegacyDecode() throws {
        let typeId = UUID()
        let meta = SessionPackageMetadata(
            name: "Sunday Morning - 1.3.27",
            serviceType: "Sunday Morning",
            serviceTypeId: typeId,
            serviceTime: "9:00 AM, 11:00 AM",
            serviceTimes: ["9:00 AM", "11:00 AM"]
        )
        let data = try JSONEncoder().encode(meta)
        let decoded = try JSONDecoder().decode(SessionPackageMetadata.self, from: data)
        #expect(decoded.serviceTypeId == typeId)
        #expect(decoded.serviceTimes == ["9:00 AM", "11:00 AM"])
        #expect(decoded.serviceTime == "9:00 AM, 11:00 AM")

        // Legacy session JSON lacking serviceTypeId and serviceTimes decodes cleanly
        let legacyJSON = """
        {
          "version": 3,
          "id": "\(UUID().uuidString)",
          "name": "Legacy Set",
          "date": 0,
          "serviceType": "Sunday Morning",
          "serviceTime": "9:00 AM",
          "currentSongIndex": 0,
          "songEntries": []
        }
        """.data(using: .utf8)!
        let legacyDecoded = try JSONDecoder().decode(SessionPackageMetadata.self, from: legacyJSON)
        #expect(legacyDecoded.serviceType == "Sunday Morning")
        #expect(legacyDecoded.serviceTypeId == nil)
        #expect(legacyDecoded.serviceTimes == nil)
    }

    @Test
    func updateSessionMetadataOnDirectoryPackageUpdatesFieldsAndPreservesSongsAndPath() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("PBMetaDir-\(UUID().uuidString)", isDirectory: true)
        let pkgURL = root.appendingPathComponent("Original Name.pbsession", isDirectory: true)
        try fm.createDirectory(at: pkgURL, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let song = SongPackageMetadata(title: "Praise", artist: "Elevation Worship", bpm: 127, timeSignatureNumerator: 4, timeSignatureDenominator: 4, musicalKey: "A")
        let initialMeta = SessionPackageMetadata(
            name: "Original Name",
            date: Date(timeIntervalSince1970: 1_798_000_000),
            serviceType: "Old Type",
            serviceTypeId: UUID(),
            serviceTime: "8:00 AM",
            serviceTimes: ["8:00 AM"],
            scheduledDate: Date(timeIntervalSince1970: 1_798_000_000),
            currentSongIndex: 0,
            songEntries: [song]
        )
        let jsonURL = pkgURL.appendingPathComponent("session.json")
        try JSONEncoder().encode(initialMeta).write(to: jsonURL)

        let newDate = Date(timeIntervalSince1970: 1_800_000_000)
        let newTypeId = UUID()
        let newRev = UUID()
        let update = SessionMetadataUpdate(
            name: "  Sunday Morning - 1.17.27  ",
            date: newDate,
            scheduledDate: newDate,
            serviceType: "Sunday Morning",
            serviceTypeId: newTypeId,
            serviceTime: "9:00 AM, 11:00 AM",
            serviceTimes: ["9:00 AM", "11:00 AM"],
            changeDescription: "Updated setlist info",
            revisionId: newRev,
            authorDeviceId: "device-test-1"
        )

        let returned = try PlaybackFileManager.shared.updateSessionMetadata(at: pkgURL, update: update)
        #expect(fm.fileExists(atPath: pkgURL.path))
        #expect(pkgURL.lastPathComponent == "Original Name.pbsession")
        #expect(returned.name == "Sunday Morning - 1.17.27")
        #expect(returned.serviceType == "Sunday Morning")
        #expect(returned.serviceTypeId == newTypeId)
        #expect(returned.serviceTime == "9:00 AM, 11:00 AM")
        #expect(returned.serviceTimes == ["9:00 AM", "11:00 AM"])
        #expect(returned.changeDescription == "Updated setlist info")
        #expect(returned.lastSavedRevisionId == newRev)
        #expect(returned.lastSavedByDeviceId == "device-test-1")
        #expect(returned.songEntries.count == 1)
        #expect(returned.songEntries[0].id == song.id)
        #expect(returned.songEntries[0].title == "Praise")

        let persisted = try JSONDecoder().decode(SessionPackageMetadata.self, from: Data(contentsOf: jsonURL))
        #expect(persisted.id == initialMeta.id)
        #expect(persisted.name == "Sunday Morning - 1.17.27")
        #expect(persisted.serviceTypeId == newTypeId)
        #expect(persisted.lastSavedRevisionId == newRev)

        // Clearing serviceType via literal "None" clears both serviceType and serviceTypeId
        let clearUpdate = SessionMetadataUpdate(
            name: "Sunday Morning - 1.17.27",
            date: newDate,
            scheduledDate: newDate,
            serviceType: "None",
            serviceTypeId: newTypeId,
            serviceTime: nil,
            serviceTimes: nil
        )
        let cleared = try PlaybackFileManager.shared.updateSessionMetadata(at: pkgURL, update: clearUpdate)
        #expect(cleared.serviceType == nil)
        #expect(cleared.serviceTypeId == nil)
        #expect(cleared.serviceTime == nil)
        #expect(cleared.serviceTimes == nil)
        #expect(cleared.songEntries.count == 1)
    }

    @Test
    func updateSessionMetadataOnLegacyZipArchiveUpdatesMetadataInPlace() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("PBMetaZip-\(UUID().uuidString)", isDirectory: true)
        let srcDir = root.appendingPathComponent("src", isDirectory: true)
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let song = SongPackageMetadata(title: "Firm Foundation", artist: "Maverick City", bpm: 74, timeSignatureNumerator: 6, timeSignatureDenominator: 8, musicalKey: "Bb")
        let initialMeta = SessionPackageMetadata(
            name: "Archive Original",
            date: Date(timeIntervalSince1970: 1_798_000_000),
            currentSongIndex: 0,
            songEntries: [song]
        )
        try JSONEncoder().encode(initialMeta).write(to: srcDir.appendingPathComponent("session.json"))

        let archiveURL = root.appendingPathComponent("Archive Original.pbsession")
        try PlaybackFileManager.shared.zipFolder(folderURL: srcDir, toArchiveURL: archiveURL)

        let newDate = Date(timeIntervalSince1970: 1_801_000_000)
        let newTypeId = UUID()
        let update = SessionMetadataUpdate(
            name: "Archive Renamed",
            date: newDate,
            scheduledDate: newDate,
            serviceType: "Youth Night",
            serviceTypeId: newTypeId,
            serviceTime: "6:30 PM",
            serviceTimes: ["6:30 PM"]
        )
        let updated = try PlaybackFileManager.shared.updateSessionMetadata(at: archiveURL, update: update)
        #expect(fm.fileExists(atPath: archiveURL.path))
        #expect(updated.name == "Archive Renamed")
        #expect(updated.serviceType == "Youth Night")
        #expect(updated.serviceTypeId == newTypeId)
        #expect(updated.songEntries.count == 1)

        let verifyDir = root.appendingPathComponent("verify", isDirectory: true)
        try PlaybackFileManager.shared.unzipArchive(archiveURL: archiveURL, toFolderURL: verifyDir)
        let decoded = try JSONDecoder().decode(
            SessionPackageMetadata.self,
            from: Data(contentsOf: verifyDir.appendingPathComponent("session.json"))
        )
        #expect(decoded.name == "Archive Renamed")
        #expect(decoded.serviceType == "Youth Night")
        #expect(decoded.serviceTypeId == newTypeId)
        #expect(decoded.serviceTime == "6:30 PM")
        #expect(decoded.serviceTimes == ["6:30 PM"])
        #expect(decoded.songEntries.count == 1)
        #expect(decoded.songEntries[0].id == song.id)
    }

    @MainActor
    @Test
    func applyExternalSetlistMetadataUpdateSyncsOpenSessionWithoutDirtyingOrCloudUpdateBadge() {
        let engine = MultitrackAudioEngine()
        let sessionURL = URL(fileURLWithPath: "/tmp/PBMetaEngine-\(UUID().uuidString).pbsession")
        engine.currentSessionURL = sessionURL
        engine.hasUnsavedChanges = false
        engine.hasCloudSetlistUpdate = true

        let rev = UUID()
        let typeId = UUID()
        let newDate = Date(timeIntervalSince1970: 1_802_000_000)
        let meta = SessionPackageMetadata(
            name: "Updated Live Name",
            date: newDate,
            serviceType: "Sunday Morning",
            serviceTypeId: typeId,
            serviceTime: "9:00 AM, 11:00 AM",
            serviceTimes: ["9:00 AM", "11:00 AM"],
            scheduledDate: newDate,
            lastSavedRevisionId: rev
        )

        let now = Date()
        engine.applyExternalSetlistMetadataUpdate(for: sessionURL, meta: meta, modifiedDate: now)

        #expect(engine.currentSetlist.name == "Updated Live Name")
        #expect(engine.currentSetlist.serviceType == "Sunday Morning")
        #expect(engine.currentSetlist.serviceTypeId == typeId)
        #expect(engine.currentSetlist.serviceTime == "9:00 AM, 11:00 AM")
        #expect(engine.currentSetlist.serviceTimes == ["9:00 AM", "11:00 AM"])
        #expect(engine.currentSetlist.scheduledDate == newDate)
        #expect(engine.hasUnsavedChanges == false)
        #expect(engine.hasCloudSetlistUpdate == false)
        #expect(engine.currentSessionLoadedRevisionId == rev)

        let cloudItem = SetlistLibraryItem(
            id: sessionURL,
            url: sessionURL,
            name: "Updated Live Name",
            songCount: 0,
            formattedDate: "Jan 1, 2027",
            formattedDuration: "0:00",
            artworks: [],
            modifiedDate: now,
            source: .cloud,
            isDownloaded: true,
            hasCloudUpdate: false,
            hasUnresolvedServerUpdate: false,
            lastSavedRevisionId: rev,
            scheduledDate: newDate,
            serviceType: "Sunday Morning",
            serviceTypeId: typeId,
            serviceTime: "9:00 AM, 11:00 AM",
            serviceTimes: ["9:00 AM", "11:00 AM"]
        )
        #expect(engine.shouldShowCloudUpdate(for: cloudItem) == false)
    }

    @Test
    func setlistBrowserFilterStatePersistsAndSupportsMultiSelect() throws {
        let suiteName = "PBSetlistFilterTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Default state
        var state = SetlistBrowserFilterState.load(defaults: defaults)
        #expect(state.source == .all)
        #expect(state.selectedServiceTypes.isEmpty)
        #expect(state.isAnyFiltered == false)
        #expect(state.buttonLabel == "Filter")

        // Button label matrix
        state.source = .cloud
        #expect(state.buttonLabel == "Cloud")

        state.source = .all
        state.toggleServiceType("Youth")
        #expect(state.buttonLabel == "Youth")

        // Dedupe & sort case-insensitively
        state.toggleServiceType("youth")
        #expect(state.selectedServiceTypes.isEmpty)

        state.toggleServiceType("Youth")
        state.toggleServiceType("hutto")
        #expect(state.selectedServiceTypes == ["hutto", "Youth"])
        #expect(state.buttonLabel == "2 Services")

        state.source = .cloud
        #expect(state.buttonLabel == "Cloud · 2")

        state.removeServiceType("Hutto")
        #expect(state.buttonLabel == "Cloud · Youth")

        state.toggleServiceType("RR")
        state.save(defaults: defaults)

        // Reload simulates app restart
        let reloaded = SetlistBrowserFilterState.load(defaults: defaults)
        #expect(reloaded.source == .cloud)
        #expect(reloaded.selectedServiceTypes == ["RR", "Youth"])
        #expect(reloaded.buttonLabel == "Cloud · 2")

        // Matching semantics (OR across service types, AND with location)
        let root = URL(fileURLWithPath: "/tmp")
        func makeItem(_ name: String, source: LibrarySource, serviceType: String?) -> SetlistLibraryItem {
            SetlistLibraryItem(
                id: root.appendingPathComponent("\(name).pbsession"),
                url: root.appendingPathComponent("\(name).pbsession"),
                name: name,
                songCount: 1,
                formattedDate: "Jan 1, 2027",
                formattedDuration: "4:00",
                artworks: [],
                modifiedDate: Date(),
                source: source,
                isDownloaded: true,
                hasCloudUpdate: false,
                serviceType: serviceType
            )
        }

        let cloudYouth = makeItem("CloudYouth", source: .cloud, serviceType: "Youth")
        let cloudRR = makeItem("CloudRR", source: .cloud, serviceType: "rr")
        let cloudHutto = makeItem("CloudHutto", source: .cloud, serviceType: "Hutto")
        let cloudNone = makeItem("CloudNone", source: .cloud, serviceType: "None")
        let localYouth = makeItem("LocalYouth", source: .local, serviceType: "Youth")

        #expect(reloaded.matches(cloudYouth) == true)
        #expect(reloaded.matches(cloudRR) == true)
        #expect(reloaded.matches(cloudHutto) == false)
        #expect(reloaded.matches(cloudNone) == false)
        #expect(reloaded.matches(localYouth) == false)

        // Rename & remove keep selection consistent
        var mutated = reloaded
        mutated.renameServiceType(from: "RR", to: "Round Rock")
        #expect(mutated.selectedServiceTypes == ["Round Rock", "Youth"])
        mutated.removeServiceType("Youth")
        #expect(mutated.selectedServiceTypes == ["Round Rock"])
        mutated.reset()
        #expect(mutated.isAnyFiltered == false)
        #expect(mutated.matches(cloudNone) == true)
        #expect(mutated.matches(localYouth) == true)
    }
}
