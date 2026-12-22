import Foundation
import Testing
@testable import PeanutButter

// MARK: - Hermetic Mock URLProtocol

private final class MockProPState: @unchecked Sendable {
    static let shared = MockProPState()
    private let lock = NSLock()
    private var handlers: [String: (URLRequest) -> (Int, Data, TimeInterval)] = [:]
    private var recordedPaths: [String: [String]] = [:]
    private var cancelledPaths: [String: [String]] = [:]

    func register(hostKey: String, handler: @escaping (URLRequest) -> (Int, Data, TimeInterval)) {
        lock.lock()
        defer { lock.unlock() }
        handlers[hostKey] = handler
        recordedPaths[hostKey] = []
        cancelledPaths[hostKey] = []
    }

    func unregister(hostKey: String) {
        lock.lock()
        defer { lock.unlock() }
        handlers.removeValue(forKey: hostKey)
        recordedPaths.removeValue(forKey: hostKey)
        cancelledPaths.removeValue(forKey: hostKey)
    }

    func record(hostKey: String, request: URLRequest) -> ((Int, Data, TimeInterval))? {
        lock.lock()
        defer { lock.unlock() }
        guard let handler = handlers[hostKey] else { return nil }
        if let url = request.url {
            // Preserve raw percent-encoding from URLComponents/absoluteString
            let rawPath: String
            if let range = url.absoluteString.range(of: hostKey),
               let colon = url.absoluteString.range(of: ":", range: range.upperBound..<url.absoluteString.endIndex),
               let slash = url.absoluteString.range(of: "/", range: colon.upperBound..<url.absoluteString.endIndex) {
                rawPath = String(url.absoluteString[slash.lowerBound...])
            } else {
                rawPath = url.path
            }
            recordedPaths[hostKey, default: []].append(rawPath)
        }
        return handler(request)
    }

    func recordCancel(hostKey: String, request: URLRequest) {
        lock.lock()
        defer { lock.unlock() }
        if let url = request.url {
            cancelledPaths[hostKey, default: []].append(url.path)
        }
    }

    func paths(for hostKey: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedPaths[hostKey] ?? []
    }

    func cancelled(for hostKey: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return cancelledPaths[hostKey] ?? []
    }
}

private final class MockProPURLProtocol: URLProtocol, @unchecked Sendable {
    private var cancelled = false
    private var hostKey: String = ""
    private let stateLock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let hKey = request.url?.host ?? ""
        stateLock.lock()
        hostKey = hKey
        cancelled = false
        stateLock.unlock()

        guard let (statusCode, data, delay) = MockProPState.shared.record(hostKey: hKey, request: request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }

        let finish: @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let wasCancelled = self.cancelled
            self.stateLock.unlock()
            guard !wasCancelled else { return }
            let response = HTTPURLResponse(
                url: self.request.url!,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: data)
            self.client?.urlProtocolDidFinishLoading(self)
        }

        if delay > 0 {
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay, execute: finish)
        } else {
            finish()
        }
    }

    override func stopLoading() {
        stateLock.lock()
        cancelled = true
        let hKey = hostKey
        stateLock.unlock()
        MockProPState.shared.recordCancel(hostKey: hKey, request: request)
    }
}

private final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: TimeInterval

    init(_ start: TimeInterval = 100.0) {
        self.current = start
    }

    func now() -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by delta: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        current += delta
    }
}

@MainActor
private func makeTestClient(
    hostKey: String = "prop-\(UUID().uuidString.lowercased()).test",
    clock: FakeClock = FakeClock(),
    handler: @escaping (URLRequest) -> (Int, Data, TimeInterval) = { _ in (200, Data("{}".utf8), 0.0) }
) -> (client: ProPresenterAPIClient, defaults: UserDefaults, suiteName: String, hostKey: String) {
    let suiteName = "com.peanutbutter.tests.prop.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)

    MockProPState.shared.register(hostKey: hostKey, handler: handler)

    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [MockProPURLProtocol.self]
    cfg.timeoutIntervalForRequest = 1.5
    cfg.waitsForConnectivity = false
    let session = URLSession(configuration: cfg)

    let client = ProPresenterAPIClient(
        userDefaults: defaults,
        triggerSession: session,
        browseSession: session,
        nowProvider: { clock.now() }
    )
    client.host = hostKey
    client.port = 50001
    client.isEnabled = true
    return (client, defaults, suiteName, hostKey)
}

@MainActor
private func cleanupTestClient(hostKey: String, defaults: UserDefaults, suiteName: String) {
    MockProPState.shared.unregister(hostKey: hostKey)
    defaults.removePersistentDomain(forName: suiteName)
}

@Suite("ProPresenter 7+ Native API Integration")
struct ProPresenterAPITests {

    // MARK: 1. OpenAPI Endpoint & Strict URL Encoding

    @Test("Playlist Focus Only stays in playlist and Library Focus Only targets presentation")
    @MainActor
    func focusEndpointAvoidsPlaylistItemFocus() async {
        let (client, defaults, suiteName, hostKey) = makeTestClient()
        defer { cleanupTestClient(hostKey: hostKey, defaults: defaults, suiteName: suiteName) }

        let playlistTarget = ProPresenterSongTarget(
            playlistUUID: "pl-123",
            playlistName: "Sunday",
            playlistItemUUID: "item-abc",
            playlistItemIndex: 2,
            presentationUUID: "pres-xyz",
            presentationName: "Amazing Grace",
            triggerMode: .focusOnly,
            songStartLookId: "look-1",
            songStartMacroId: "macro-1"
        )

        client.fireSongStart(target: playlistTarget, isMidSongStart: false)
        await client.waitForTriggerQueueIdle()

        var paths = MockProPState.shared.paths(for: hostKey)
        #expect(paths == [
            "/v1/look/look-1/trigger",
            "/v1/macro/macro-1/trigger",
            "/v1/playlist/pl-123/focus"
        ])
        #expect(!paths.contains(where: { $0.contains("/v1/playlist/pl-123/2/focus") }))
        #expect(!paths.contains("/v1/presentation/pres-xyz/focus"))
        #expect(client.lastTriggerDebugStatus == "200 GET /v1/playlist/pl-123/focus")

        let libraryTarget = ProPresenterSongTarget(
            libraryName: "Songs",
            presentationUUID: "pres-lib",
            presentationName: "Library Song",
            triggerMode: .focusOnly
        )
        client.fireSongStart(target: libraryTarget, isMidSongStart: false)
        await client.waitForTriggerQueueIdle()

        paths = MockProPState.shared.paths(for: hostKey)
        #expect(paths.last == "/v1/presentation/pres-lib/focus")
    }

    @Test("Playlist trigger dynamically re-resolves item index and encodes special characters")
    @MainActor
    func dynamicPlaylistIndexAndStrictEncoding() async throws {
        let playlistJSON = """
        {
          "id": { "uuid": "pl-1", "name": "Sunday", "index": 0 },
          "items": [
            { "id": { "uuid": "hdr-1", "name": "Worship Header", "index": 0 }, "type": "header", "presentation_info": null },
            { "id": { "uuid": "ins-1", "name": "Inserted Song", "index": 1 }, "type": "presentation", "presentation_info": { "presentation_uuid": "pres-ins", "arrangement_name": null } },
            { "id": { "uuid": "target-item", "name": "Great Are You Lord", "index": 2 }, "type": "presentation", "presentation_info": { "presentation_uuid": "pres-target", "arrangement_name": "Sunday" } }
          ]
        }
        """
        let (client, defaults, suiteName, hostKey) = makeTestClient { req in
            if req.url?.path == "/v1/playlist/pl-1" {
                return (200, Data(playlistJSON.utf8), 0.0)
            }
            return (200, Data("{}".utf8), 0.0)
        }
        defer { cleanupTestClient(hostKey: hostKey, defaults: defaults, suiteName: suiteName) }

        _ = try await client.fetchPlaylistItems(playlistUUID: "pl-1")

        // Stale index 1 should dynamically resolve to live index 2 via playlistItemUUID
        let target = ProPresenterSongTarget(
            playlistUUID: "pl-1",
            playlistName: "Sunday",
            playlistItemUUID: "target-item",
            playlistItemIndex: 1,
            presentationUUID: "pres-target",
            presentationName: "Great Are You Lord",
            triggerMode: .triggerFirstSlide
        )
        client.fireSongStart(target: target, isMidSongStart: false)

        let cues: [ProPresenterCue] = [
            ProPresenterCue(time: 0.5, action: .triggerSlide(presentationUUID: "pres-target", slideIndex: 3, groupName: nil, groupSlideIndex: nil, slidePreviewText: nil)),
            ProPresenterCue(time: 1.0, action: .triggerGroup(presentationUUID: "pres-target", groupName: "Verse 1")),
            ProPresenterCue(time: 2.0, action: .triggerGroup(presentationUUID: "pres-target", groupName: "Bridge 1/2")),
            ProPresenterCue(time: 3.0, action: .triggerMacro(macroId: "macro id/1", macroName: "Lights")),
            ProPresenterCue(time: 4.0, action: .triggerLook(lookId: "look?a#b", lookName: "Worship")),
            ProPresenterCue(time: 5.0, action: .clearLayer(.videoInput))
        ]
        for cue in cues {
            client.fire(cue: cue, songTarget: target)
        }
        await client.waitForTriggerQueueIdle()

        let paths = MockProPState.shared.paths(for: hostKey)
        #expect(paths.dropFirst().starts(with: [
            "/v1/playlist/pl-1/focus",
            "/v1/playlist/pl-1/2/trigger",
            "/v1/playlist/active/presentation/focus",
            "/v1/playlist/pl-1/2/3/trigger"
        ]))
        #expect(paths.contains("/v1/presentation/active/group/Verse%201/trigger"))
        #expect(paths.contains("/v1/presentation/active/group/Bridge%201%2F2/trigger"))
        #expect(paths.contains("/v1/macro/macro%20id%2F1/trigger"))
        #expect(paths.contains("/v1/look/look%3Fa%23b/trigger"))
        #expect(paths.contains("/v1/clear/layer/video_input"))
        #expect(client.lastTriggerDebugStatus == "200 GET /v1/clear/layer/video_input")
    }

    // MARK: 2. OpenAPI 3.0.2 Decoding, Disabled Slides & Drift Resolution

    @Test("OpenAPI DTOs decode real-world payloads and preserve disabled slide indices")
    func openAPIDecodingAndDisabledSlideIndexing() throws {
        let versionJSON = """
        { "name": "FOH Mac", "platform": "mac", "os_version": "15.2", "host_description": "ProPresenter 7.16.3", "api_version": "v1" }
        """
        let version = try JSONDecoder().decode(ProPVersionResponse.self, from: Data(versionJSON.utf8))
        #expect(version.hostDescription == "ProPresenter 7.16.3")

        let playlistsJSON = """
        [
          {
            "id": { "uuid": "grp-1", "name": "Services", "index": 0 },
            "type": "group",
            "playlists": [
              { "id": { "uuid": "pl-a", "name": "Sunday AM", "index": 0 }, "type": "playlist" }
            ]
          },
          {
            "id": { "uuid": "grp-2", "name": "Archive", "index": 1 },
            "type": "group",
            "children": [
              { "id": { "uuid": "pl-b", "name": "Easter", "index": 0 }, "type": "playlist" }
            ]
          }
        ]
        """
        let tree = try JSONDecoder().decode([ProPPlaylistNode].self, from: Data(playlistsJSON.utf8))
        let flat = tree.flatMap { $0.flattenedPlaylists() }
        #expect(flat.count == 2)
        #expect(flat[0].uuid == "pl-a")
        #expect(flat[1].uuid == "pl-b")

        let playlistDetailJSON = """
        {
          "id": { "uuid": "pl-a", "name": "Sunday AM", "index": 0 },
          "items": [
            { "id": { "uuid": "h1", "name": "Pre-Service", "index": 0 }, "type": "header" },
            { "id": { "uuid": "p1", "name": "PCO Placeholder", "index": 1 }, "type": "presentation", "presentation_info": null, "target_uuid": null },
            { "id": { "uuid": "s1", "name": "Praise", "index": 2 }, "type": "presentation", "presentation_info": { "presentation_uuid": "pres-praise", "arrangement_name": "Full" } }
          ]
        }
        """
        let plDetail = try JSONDecoder().decode(ProPPlaylistDetail.self, from: Data(playlistDetailJSON.utf8))
        #expect(!plDetail.items[0].isSelectablePresentation)
        #expect(!plDetail.items[1].isSelectablePresentation)
        #expect(plDetail.items[2].isSelectablePresentation)
        #expect(plDetail.items[2].resolvedPresentationUUID == "pres-praise")
        #expect(plDetail.items[2].arrangementName == "Full")

        let wrappedPresJSON = """
        {
          "presentation": {
            "id": { "uuid": "pres-1", "name": "Praise", "index": 0 },
            "has_timeline": false,
            "groups": [
              {
                "name": "Verse 1",
                "color": { "red": 0.1, "green": 0.4, "blue": 0.9, "alpha": 1.0 },
                "slides": [
                  { "enabled": true, "text": "Line A", "label": "V1a", "notes": "" },
                  { "enabled": false, "text": "Disabled Slide", "label": "Skip", "notes": "" },
                  { "enabled": true, "text": "Line B", "label": "V1b", "notes": "" }
                ]
              },
              {
                "name": "Chorus",
                "color": { "red": 0.9, "green": 0.2, "blue": 0.2, "alpha": 1.0 },
                "slides": [
                  { "enabled": true, "text": "Chorus Hook", "label": "C1", "notes": "" }
                ]
              }
            ]
          }
        }
        """
        let pres = try JSONDecoder().decode(ProPPresentation.self, from: Data(wrappedPresJSON.utf8))
        #expect(pres.uuid == "pres-1")
        #expect(pres.groups[0].slides[0].slideIndex == 0)
        #expect(pres.groups[0].slides[1].slideIndex == 1)
        #expect(!pres.groups[0].slides[1].enabled)
        // Disabled slide MUST keep its flat slot so Line B is index 2 and Chorus Hook is index 3
        #expect(pres.groups[0].slides[2].slideIndex == 2)
        #expect(pres.groups[0].slides[2].groupSlideIndex == 2)
        #expect(pres.groups[1].slides[0].slideIndex == 3)
        #expect(pres.groups[1].slides[0].groupSlideIndex == 0)

        // Nested and flat /v1/looks payloads
        let looksJSON = """
        [
          { "id": { "uuid": "look-nested", "name": "Worship", "index": 0 } },
          { "uuid": "look-flat", "name": "Announcement", "index": 1 }
        ]
        """
        let looks = try JSONDecoder().decode([ProPLook].self, from: Data(looksJSON.utf8))
        #expect(looks.map(\.uuid) == ["look-nested", "look-flat"])
    }

    @Test("4-step slide drift resolution handles inserted slide and in-place typo edit")
    func slideDriftResolutionOrder() {
        let pres = ProPPresentation(
            id: ProPIdentifier(uuid: "p1", name: "Song"),
            groups: [
                ProPGroup(name: "Intro", slides: [
                    ProPSlide(enabled: true, text: "New Title Slide"),
                    ProPSlide(enabled: true, text: "Blank")
                ]),
                ProPGroup(name: "Verse 1", slides: [
                    ProPSlide(enabled: true, text: "Inserted Opening"),
                    ProPSlide(enabled: true, text: "Amazing grace how sweet"),
                    ProPSlide(enabled: true, text: "Typo Fixed Lyric!")
                ])
            ]
        )

        // 1. Exact (group, groupSlideIndex) + matching preview text
        let r1 = ProPresenterAPIClient.resolveSlideIndex(
            presentation: pres,
            storedSlideIndex: 0,
            groupName: "Verse 1",
            groupSlideIndex: 1,
            slidePreviewText: "Amazing grace how sweet"
        )
        #expect(r1 == 3)

        // 2. Slide inserted earlier in same group -> preview text match wins over old groupSlideIndex 0
        let r2 = ProPresenterAPIClient.resolveSlideIndex(
            presentation: pres,
            storedSlideIndex: 1,
            groupName: "Verse 1",
            groupSlideIndex: 0,
            slidePreviewText: "Amazing grace how sweet"
        )
        #expect(r2 == 3)

        // 3. In-place typo edit -> unverified (group, groupSlideIndex) wins over stale flat slideIndex
        let r3 = ProPresenterAPIClient.resolveSlideIndex(
            presentation: pres,
            storedSlideIndex: 99,
            groupName: "Verse 1",
            groupSlideIndex: 2,
            slidePreviewText: "Old Typoo Lyric"
        )
        #expect(r3 == 4)

        // 4. Unknown group -> falls back to stored slideIndex
        let r4 = ProPresenterAPIClient.resolveSlideIndex(
            presentation: pres,
            storedSlideIndex: 7,
            groupName: "Missing Bridge",
            groupSlideIndex: 0,
            slidePreviewText: "Missing"
        )
        #expect(r4 == 7)
    }

    // MARK: 3. Serial FIFO, 1.2s TTL, Superseding & Stage-Safety Guardrails

    @Test("Mid-song start forces /focus and preserves both songStart and chaseCue in FIFO order")
    @MainActor
    func midSongStartForcesFocusAndRunsChase() async {
        let (client, defaults, suiteName, hostKey) = makeTestClient()
        defer { cleanupTestClient(hostKey: hostKey, defaults: defaults, suiteName: suiteName) }

        let target = ProPresenterSongTarget(
            presentationUUID: "pres-mid",
            presentationName: "Mid Song",
            triggerMode: .triggerFirstSlide,
            songStartLookId: "look-start"
        )

        client.fireSongStart(target: target, isMidSongStart: true)
        client.fireChaseBatch(cues: [
            ProPresenterCue(time: 10.0, action: .triggerLook(lookId: "look-bridge", lookName: "Bridge")),
            ProPresenterCue(time: 12.0, action: .triggerGroup(presentationUUID: "pres-mid", groupName: "Chorus"))
        ], songTarget: target)
        await client.waitForTriggerQueueIdle()

        let paths = MockProPState.shared.paths(for: hostKey)
        #expect(paths == [
            "/v1/look/look-start/trigger",
            "/v1/presentation/pres-mid/focus",
            "/v1/look/look-bridge/trigger",
            "/v1/presentation/pres-mid/group/Chorus/trigger"
        ])
    }

    @Test("Stale timeline cues older than 1.2s are dropped while manual tests run immediately")
    @MainActor
    func staleTimelineCueTTLDrop() async {
        let clock = FakeClock(50.0)
        let (client, defaults, suiteName, hostKey) = makeTestClient(clock: clock) { _ in
            // Advance fake clock when the first request executes so the second queued cue ages > 1.2s
            clock.advance(by: 1.5)
            return (200, Data("{}".utf8), 0.0)
        }
        defer { cleanupTestClient(hostKey: hostKey, defaults: defaults, suiteName: suiteName) }

        let target = ProPresenterSongTarget(presentationUUID: "pres-ttl", presentationName: "TTL")
        client.fire(cue: ProPresenterCue(time: 0, action: .triggerSlide(presentationUUID: "pres-ttl", slideIndex: 0, groupName: nil, groupSlideIndex: nil, slidePreviewText: nil)), songTarget: target)
        client.fire(cue: ProPresenterCue(time: 1, action: .triggerSlide(presentationUUID: "pres-ttl", slideIndex: 1, groupName: nil, groupSlideIndex: nil, slidePreviewText: nil)), songTarget: target)
        client.fire(cue: ProPresenterCue(time: 2, action: .triggerSlide(presentationUUID: "pres-ttl", slideIndex: 2, groupName: nil, groupSlideIndex: nil, slidePreviewText: nil)), songTarget: target, kind: .manualTest)
        await client.waitForTriggerQueueIdle()

        let paths = MockProPState.shared.paths(for: hostKey)
        #expect(paths.contains("/v1/presentation/pres-ttl/0/trigger"))
        #expect(!paths.contains("/v1/presentation/pres-ttl/1/trigger"))
        #expect(paths.contains("/v1/presentation/pres-ttl/2/trigger"))
    }

    @Test("Backup Rig Mode and disabled client emit zero automatic HTTP requests")
    @MainActor
    func backupRigAndDisabledGuard() async {
        let (client, defaults, suiteName, hostKey) = makeTestClient()
        defer { cleanupTestClient(hostKey: hostKey, defaults: defaults, suiteName: suiteName) }

        let target = ProPresenterSongTarget(presentationUUID: "pres-safe", presentationName: "Safe")
        client.isEnabled = false
        client.fireSongStart(target: target, isMidSongStart: false)
        client.fire(cue: ProPresenterCue(time: 1, action: .nextSlide), songTarget: target)
        await client.waitForTriggerQueueIdle()
        #expect(MockProPState.shared.paths(for: hostKey).isEmpty)

        client.isEnabled = true
        client.suppressOutputForBackupRig = true
        client.fireSongStart(target: target, isMidSongStart: false)
        client.fire(cue: ProPresenterCue(time: 2, action: .nextSlide), songTarget: target)
        await client.waitForTriggerQueueIdle()
        #expect(MockProPState.shared.paths(for: hostKey).isEmpty)
    }

    // MARK: 4. Persistence & Backward Compatibility

    @Test("Legacy SongPackageMetadata decodes cleanly and preserves legacy MIDI ProPresenter fields")
    func legacyMetadataBackwardCompatibility() throws {
        let legacyJSON = """
        {
          "version": 2,
          "id": "11111111-1111-1111-1111-111111111111",
          "title": "Old Song",
          "artist": "Old Artist",
          "bpm": 120.0,
          "timeSignatureNumerator": 4,
          "timeSignatureDenominator": 4,
          "musicalKey": "G",
          "proPresenterPlaylist": 5,
          "proPresenterPlaylistItem": 12
        }
        """
        let meta = try JSONDecoder().decode(SongPackageMetadata.self, from: Data(legacyJSON.utf8))
        #expect(meta.proPresenterPlaylist == 5)
        #expect(meta.proPresenterPlaylistItem == 12)
        #expect(meta.proPresenterTarget == nil)
        #expect(meta.proPresenterCues.isEmpty)
        #expect(meta.defaultProPresenterCues == nil)
    }

    @Test("Song, SavedArrangement, and SongPackageMetadata round-trip all 7 ProPresenterCueAction cases")
    func persistenceRoundTripAllActions() throws {
        let secId = UUID()
        let cues: [ProPresenterCue] = [
            ProPresenterCue(time: 0.0, sectionId: secId, action: .triggerSlide(presentationUUID: "p", slideIndex: 2, groupName: "Verse 1", groupSlideIndex: 1, slidePreviewText: "Amazing")),
            ProPresenterCue(time: 2.0, sectionId: secId, action: .triggerGroup(presentationUUID: "p", groupName: "Chorus")),
            ProPresenterCue(time: 4.0, sectionId: secId, action: .nextSlide, disableLoop: true),
            ProPresenterCue(time: 6.0, sectionId: secId, action: .previousSlide),
            ProPresenterCue(time: 8.0, sectionId: secId, action: .triggerMacro(macroId: "m1", macroName: "Lights Up")),
            ProPresenterCue(time: 10.0, sectionId: secId, action: .triggerLook(lookId: "l1", lookName: "Worship")),
            ProPresenterCue(time: 12.0, sectionId: secId, action: .clearLayer(.videoInput), cueDescription: "Clear Cam")
        ]
        let target = ProPresenterSongTarget(
            playlistUUID: "pl-1",
            playlistName: "Sunday",
            playlistItemUUID: "pi-1",
            playlistItemIndex: 0,
            presentationUUID: "p",
            presentationName: "Amazing Grace",
            arrangementName: "Full",
            triggerMode: .triggerFirstSlide,
            songStartLookId: "l1",
            songStartLookName: "Worship",
            songStartMacroId: "m1",
            songStartMacroName: "Lights Up"
        )
        let sec = SongSection(id: secId, name: "Verse 1", abbreviation: "V1", startTime: 0, duration: 20, startMeasure: 1, measureCount: 8)
        let arr = SavedArrangement(name: "Acoustic", sections: [sec], proPresenterCues: cues, hasCustomProPresenterCues: true)
        let song = Song(
            title: "Amazing Grace",
            artist: "Traditional",
            bpm: 120,
            sections: [sec],
            savedArrangements: [arr],
            proPresenterTarget: target,
            proPresenterCues: cues
        )

        let songData = try JSONEncoder().encode(song)
        let decodedSong = try JSONDecoder().decode(Song.self, from: songData)
        #expect(decodedSong.proPresenterTarget == target)
        #expect(decodedSong.proPresenterCues.count == 7)
        #expect(decodedSong.defaultProPresenterCues.count == 7)
        #expect(decodedSong.savedArrangements[0].usesCustomProPresenterCues)
        #expect(decodedSong.savedArrangements[0].proPresenterCues.count == 7)

        let meta = SongPackageMetadata(
            title: song.title,
            artist: song.artist,
            bpm: song.bpm,
            sections: [sec],
            savedArrangements: [arr],
            proPresenterTarget: target,
            proPresenterCues: cues,
            defaultProPresenterCues: cues
        )
        let metaDecoded = try JSONDecoder().decode(SongPackageMetadata.self, from: try JSONEncoder().encode(meta))
        #expect(metaDecoded.proPresenterTarget == target)
        #expect(metaDecoded.proPresenterCues.count == 7)
        #expect(metaDecoded.defaultProPresenterCues?.count == 7)
    }

    // MARK: 5. Playback Filtering, Chasing & Non-Destructive Lifecycle

    @Test("chaseProPresenterCue picks latest Look and Slide/Group and skips imminent cues")
    @MainActor
    func chaseLogicAndTickFiltering() async {
        let (client, defaults, suiteName, hostKey) = makeTestClient()
        defer { cleanupTestClient(hostKey: hostKey, defaults: defaults, suiteName: suiteName) }

        let engine = MultitrackAudioEngine()
        let sec = SongSection(name: "Verse", abbreviation: "V1", startTime: 0, duration: 40, startMeasure: 1, measureCount: 16)
        engine.currentSong = Song(
            title: "Chase Test",
            artist: "Test",
            bpm: 120,
            sections: [sec],
            proPresenterTarget: ProPresenterSongTarget(presentationUUID: "pres-c", presentationName: "Chase"),
            proPresenterCues: [
                ProPresenterCue(time: 2.0, sectionId: sec.id, action: .triggerLook(lookId: "look-1", lookName: "L1")),
                ProPresenterCue(time: 5.0, sectionId: sec.id, action: .triggerGroup(presentationUUID: "pres-c", groupName: "Verse 1")),
                ProPresenterCue(time: 6.0, sectionId: sec.id, action: .nextSlide),
                ProPresenterCue(time: 7.0, sectionId: sec.id, action: .clearLayer(.slide)),
                ProPresenterCue(time: 8.0, sectionId: sec.id, action: .triggerMacro(macroId: "m-skip", macroName: "Skip")),
                ProPresenterCue(time: 10.0, sectionId: sec.id, action: .triggerGroup(presentationUUID: "pres-c", groupName: "Chorus"), disableLoop: true),
                ProPresenterCue(time: 15.0, sectionId: sec.id, action: .triggerLook(lookId: "look-imminent", lookName: "Imminent"))
            ]
        )

        // Jumping to 15.0s: Look sits right at 15.0s (skipped), latest Slide/Group before 15.0s is Chorus (10.0s)
        engine.chaseProPresenterCue(at: 15.0, client: client)
        await client.waitForTriggerQueueIdle()
        var paths = MockProPState.shared.paths(for: hostKey)
        #expect(paths == ["/v1/presentation/pres-c/group/Chorus/trigger"])

        // While looping, disableLoop cue at 10.0s must not fire in range
        let beforeLoopCount = paths.count
        engine.fireProPresenterCuesInRange(from: 9.0, to: 11.0, includeStart: false, isLooping: true, loopSection: sec, client: client)
        await client.waitForTriggerQueueIdle()
        paths = MockProPState.shared.paths(for: hostKey)
        #expect(paths.count == beforeLoopCount)

        // MUTE MIDI suppresses when muteFollowsMIDIMute == true, allows when false
        engine.isMIDIMuted = true
        client.muteFollowsMIDIMute = true
        engine.fireProPresenterCuesInRange(from: 9.0, to: 11.0, includeStart: false, isLooping: false, loopSection: nil, client: client)
        await client.waitForTriggerQueueIdle()
        #expect(MockProPState.shared.paths(for: hostKey).count == beforeLoopCount)

        client.muteFollowsMIDIMute = false
        engine.fireProPresenterCuesInRange(from: 9.0, to: 11.0, includeStart: false, isLooping: false, loopSection: nil, client: client)
        await client.waitForTriggerQueueIdle()
        #expect(MockProPState.shared.paths(for: hostKey).count == beforeLoopCount + 1)
    }

    @Test("resetToDefaultSongMap restores defaultProPresenterCues")
    @MainActor
    func resetToDefaultSongMapRestoresProPresenterCues() {
        let engine = MultitrackAudioEngine()
        let sec = SongSection(name: "Intro", abbreviation: "I", startTime: 0, duration: 10, startMeasure: 1, measureCount: 4)
        let defaultCue = ProPresenterCue(time: 1.0, sectionId: sec.id, action: .triggerGroup(presentationUUID: "p1", groupName: "Intro"))
        let customCue = ProPresenterCue(time: 5.0, sectionId: sec.id, action: .triggerGroup(presentationUUID: "p1", groupName: "Tag"))
        engine.currentSong = Song(
            title: "Reset Test",
            artist: "Test",
            bpm: 120,
            sections: [sec],
            defaultSections: [sec],
            defaultProPresenterCues: [defaultCue],
            proPresenterCues: [customCue]
        )

        engine.resetToDefaultSongMap()
        #expect(engine.currentSong.proPresenterCues.count == 1)
        #expect(engine.currentSong.proPresenterCues[0].id == defaultCue.id)
    }

    @Test("Song start supersedes pending timeline cues and cancels hung in-flight timeline request")
    @MainActor
    func songStartSupersedesAndCancelsInFlightTimelineCue() async {
        let (client, defaults, suiteName, hostKey) = makeTestClient { req in
            if req.url?.path == "/v1/presentation/pres-old/0/trigger" {
                return (200, Data("{}".utf8), 1.0)
            }
            return (200, Data("{}".utf8), 0.0)
        }
        defer { cleanupTestClient(hostKey: hostKey, defaults: defaults, suiteName: suiteName) }

        let oldTarget = ProPresenterSongTarget(presentationUUID: "pres-old", presentationName: "Old")
        let newTarget = ProPresenterSongTarget(presentationUUID: "pres-new", presentationName: "New", triggerMode: .focusOnly)

        // Enqueue a slow timeline cue (starts in-flight) and a second pending timeline cue
        client.fire(cue: ProPresenterCue(time: 0, action: .triggerSlide(presentationUUID: "pres-old", slideIndex: 0, groupName: nil, groupSlideIndex: nil, slidePreviewText: nil)), songTarget: oldTarget)
        client.fire(cue: ProPresenterCue(time: 1, action: .triggerSlide(presentationUUID: "pres-old", slideIndex: 1, groupName: nil, groupSlideIndex: nil, slidePreviewText: nil)), songTarget: oldTarget)

        // Let the drain loop start the first request
        try? await Task.sleep(nanoseconds: 30_000_000)

        // New songStart must purge slide 1, cancel hung slide 0, and fire /v1/presentation/pres-new/focus promptly
        client.fireSongStart(target: newTarget, isMidSongStart: false)
        await client.waitForTriggerQueueIdle()

        let paths = MockProPState.shared.paths(for: hostKey)
        let cancelled = MockProPState.shared.cancelled(for: hostKey)
        #expect(!paths.contains("/v1/presentation/pres-old/1/trigger"))
        #expect(paths.contains("/v1/presentation/pres-new/focus"))
        #expect(cancelled.contains("/v1/presentation/pres-old/0/trigger"))
    }

    @Test("syncLibraryArrangements hydrates ProPresenter target and cues even with no arrangements or charts")
    @MainActor
    func libraryHydrationWithoutArrangementsOrCharts() async throws {
        let songsDir = FileManager.default.temporaryDirectory.appendingPathComponent("pb_prop_lib_\(UUID().uuidString)", isDirectory: true)
        let pkgDir = songsDir.appendingPathComponent("HydrateMe.pbsong", isDirectory: true)
        try FileManager.default.createDirectory(at: pkgDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: songsDir) }

        let songId = UUID()
        let sec = SongSection(name: "Verse 1", abbreviation: "V1", startTime: 0, duration: 20, startMeasure: 1, measureCount: 8)
        let libTarget = ProPresenterSongTarget(libraryName: "Default", presentationUUID: "pres-lib-1", presentationName: "Library Song")
        let libCue = ProPresenterCue(time: 4.0, sectionId: sec.id, action: .triggerGroup(presentationUUID: "pres-lib-1", groupName: "Verse 1"))
        let meta = SongPackageMetadata(
            id: songId,
            title: "Hydrate Me",
            artist: "Artist",
            bpm: 120,
            sections: [sec],
            defaultSections: [sec],
            proPresenterTarget: libTarget,
            proPresenterCues: [libCue],
            defaultProPresenterCues: [libCue]
        )
        let data = try JSONEncoder().encode(meta)
        try data.write(to: pkgDir.appendingPathComponent("song.json"))

        let engine = MultitrackAudioEngine()
        let song = Song(id: songId, title: "Hydrate Me", artist: "Artist", bpm: 120, sections: [sec], defaultSections: [sec])
        engine.currentSetlist = Setlist(name: "Test", songs: [song])
        engine.currentSongIndex = 0
        engine.currentSong = song

        engine.syncLibraryArrangements(forSongIndex: 0, cloudSongsDirOverride: songsDir, localSongsDirOverride: songsDir)
        #expect(engine.currentSong.proPresenterTarget == libTarget)
        #expect(engine.currentSong.proPresenterCues.count == 1)
        #expect(engine.currentSong.defaultProPresenterCues.count == 1)
    }

    @Test("BPM tempo-shift scales proPresenterCues, defaultProPresenterCues, and SavedArrangement cues")
    func tempoShiftScalesProPresenterCues() {
        let sec = SongSection(name: "Chorus", abbreviation: "C1", startTime: 0, duration: 20, startMeasure: 1, measureCount: 8)
        let cue = ProPresenterCue(time: 8.0, sectionId: sec.id, action: .triggerGroup(presentationUUID: "p1", groupName: "Chorus"))
        let arrCue = ProPresenterCue(time: 12.0, sectionId: sec.id, action: .triggerLook(lookId: "l1", lookName: "Bright"))
        let arr = SavedArrangement(name: "Live", sections: [sec], proPresenterCues: [arrCue], hasCustomProPresenterCues: true)
        var song = Song(
            title: "Tempo Scale",
            artist: "Test",
            bpm: 100.0,
            sections: [sec],
            defaultSections: [sec],
            savedArrangements: [arr],
            defaultProPresenterCues: [cue],
            proPresenterCues: [cue]
        )

        MultitrackAudioEngine.scaleSongTimeline(&song, from: 100.0, to: 125.0)
        // scale = 100 / 125 = 0.8
        #expect(abs(song.proPresenterCues[0].time - 6.4) < 0.001)
        #expect(abs(song.defaultProPresenterCues[0].time - 6.4) < 0.001)
        #expect(abs(song.savedArrangements[0].proPresenterCues[0].time - 9.6) < 0.001)
    }

    @Test("Section reorder, trim detection, and copyCues preserve ProPresenter cues accurately")
    @MainActor
    func sectionReorderTrimAndDuplication() {
        let engine = MultitrackAudioEngine()
        let v1 = SongSection(name: "Verse 1", abbreviation: "V1", startTime: 0, duration: 10, startMeasure: 1, measureCount: 4)
        let c1 = SongSection(name: "Chorus", abbreviation: "C1", startTime: 10, duration: 10, startMeasure: 5, measureCount: 4)
        let c2 = SongSection(name: "Chorus", abbreviation: "C2", startTime: 20, duration: 10, startMeasure: 9, measureCount: 4)

        let cueInC1 = ProPresenterCue(time: 12.5, sectionId: c1.id, action: .triggerGroup(presentationUUID: "p1", groupName: "Chorus"))
        let trimmedCueInV1 = ProPresenterCue(time: -1.0, sectionId: v1.id, action: .nextSlide)
        var v1Trimmed = v1
        v1Trimmed.leadingTrimDuration = 2.0
        v1Trimmed.duration = 8.0
        v1Trimmed.originalDuration = 10.0

        engine.currentSong = Song(
            title: "Reorder Test",
            artist: "Test",
            bpm: 120,
            sections: [v1Trimmed, c1, c2],
            defaultSections: [v1, c1, c2],
            proPresenterCues: [trimmedCueInV1, cueInC1]
        )
        engine.currentSetlist = Setlist(name: "Test", songs: [engine.currentSong])
        engine.currentSongIndex = 0

        #expect(engine.isProPresenterCueTrimmedOut(trimmedCueInV1))
        #expect(!engine.isProPresenterCueTrimmedOut(cueInC1))

        // Reindexing shifts c1 from 10.0 -> 8.0 (delta -2.0), so cueInC1 moves from 12.5 -> 10.5
        engine.reindexArrangement()
        let shifted = engine.currentSong.proPresenterCues.first(where: { $0.id == cueInC1.id })!
        #expect(abs(shifted.time - 10.5) < 0.01)

        // Duplicating cues from c1 (now at 8.0) into c2 (now at 18.0) preserves relative offset 2.5 -> 20.5
        let updatedC1 = engine.currentSong.sections[1]
        let updatedC2 = engine.currentSong.sections[2]
        engine.copyCues(from: updatedC1, to: updatedC2)
        let cloned = engine.currentSong.proPresenterCues.filter { $0.sectionId == updatedC2.id }
        #expect(cloned.count == 1)
        #expect(abs(cloned[0].time - (updatedC2.startTime + 2.5)) < 0.01)
    }

    @Test("SavedArrangement projection and custom flag round-trip across save/select")
    @MainActor
    func savedArrangementProjectionAndCustomFlag() {
        let engine = MultitrackAudioEngine()
        let v1 = SongSection(name: "Verse 1", abbreviation: "V1", startTime: 0, duration: 10, startMeasure: 1, measureCount: 4)
        let c1 = SongSection(name: "Chorus", abbreviation: "C1", startTime: 10, duration: 10, startMeasure: 5, measureCount: 4)
        let defCue = ProPresenterCue(time: 2.0, sectionId: v1.id, action: .triggerGroup(presentationUUID: "p1", groupName: "Verse 1"))
        let song = Song(
            title: "Arr Test",
            artist: "Test",
            bpm: 120,
            sections: [v1, c1],
            defaultSections: [v1, c1],
            defaultProPresenterCues: [defCue],
            proPresenterCues: [defCue]
        )
        engine.currentSong = song
        engine.currentSetlist = Setlist(name: "Test", songs: [song])
        engine.currentSongIndex = 0

        let arrId = engine.saveAsNewArrangement(name: "Custom ProP", forSongIndex: 0)
        #expect(engine.currentSong.savedArrangements[0].usesCustomProPresenterCues == false)

        // Add custom cue in saved arrangement and save it
        let extraCue = ProPresenterCue(time: 12.0, sectionId: c1.id, action: .triggerLook(lookId: "look-c", lookName: "Chorus"))
        engine.addProPresenterCue(extraCue)
        engine.saveCurrentArrangement(forSongIndex: 0)
        #expect(engine.currentSong.savedArrangements[0].usesCustomProPresenterCues == true)
        #expect(engine.currentSong.savedArrangements[0].proPresenterCues.count == 2)

        // Switch back to Default, then re-select custom arrangement
        engine.selectArrangement(id: nil, forSongIndex: 0)
        #expect(engine.currentSong.proPresenterCues.count == 1)

        engine.selectArrangement(id: arrId, forSongIndex: 0)
        #expect(engine.currentSong.proPresenterCues.count == 2)
    }

    @Test("Section ProPresenter copy/paste clipboard preserves relative offsets")
    @MainActor
    func sectionClipboardCopyPaste() {
        let engine = MultitrackAudioEngine()
        let v1 = SongSection(name: "Verse 1", abbreviation: "V1", startTime: 0, duration: 10, startMeasure: 1, measureCount: 4)
        let v2 = SongSection(name: "Verse 2", abbreviation: "V2", startTime: 10, duration: 10, startMeasure: 5, measureCount: 4)
        let cue1 = ProPresenterCue(time: 1.5, sectionId: v1.id, action: .triggerGroup(presentationUUID: "p1", groupName: "Verse 1"))
        let cue2 = ProPresenterCue(time: 6.0, sectionId: v1.id, action: .nextSlide, disableLoop: true)
        let song = Song(
            title: "Clipboard Test",
            artist: "Test",
            bpm: 120,
            sections: [v1, v2],
            defaultSections: [v1, v2],
            proPresenterCues: [cue1, cue2]
        )
        engine.currentSong = song
        engine.currentSetlist = Setlist(name: "Test", songs: [song])
        engine.currentSongIndex = 0

        engine.copyProPresenterCues(from: v1)
        engine.pasteProPresenterCues(to: v2)

        let pasted = engine.proPresenterCues(in: v2)
        #expect(pasted.count == 2)
        #expect(abs(pasted[0].time - 11.5) < 0.001)
        #expect(abs(pasted[1].time - 16.0) < 0.001)
        #expect(pasted[1].disableLoop == true)
    }

    @Test("expandedForArrangement expands repeated groups and assigns sequential flat slide indices")
    func arrangementExpansionAndSlideIndexResponse() throws {
        let json = """
        {
          "id": { "uuid": "pres-arr", "name": "Praise", "index": 0 },
          "groups": [
            { "uuid": { "uuid": "g-v1" }, "name": "Verse 1", "slides": [{ "enabled": true, "text": "V1 Line 1" }] },
            { "uuid": "g-ch", "name": "Chorus", "slides": [{ "enabled": true, "text": "Ch Line 1" }, { "enabled": true, "text": "Ch Line 2" }] }
          ],
          "arrangements": [
            {
              "id": { "uuid": "arr-1", "name": "Sunday", "index": 0 },
              "groups": ["g-ch", "g-v1", "g-ch"]
            }
          ]
        }
        """
        let master = try JSONDecoder().decode(ProPPresentation.self, from: Data(json.utf8))
        let expanded = master.expandedForArrangement(named: "Sunday")
        #expect(expanded.isExpandedArrangement)
        #expect(expanded.groups.map(\.name) == ["Chorus", "Verse 1", "Chorus"])
        #expect(expanded.groups[0].slides[0].slideIndex == 0)
        #expect(expanded.groups[0].slides[1].slideIndex == 1)
        #expect(expanded.groups[1].slides[0].slideIndex == 2)
        #expect(expanded.groups[2].slides[0].slideIndex == 3)
        #expect(expanded.groups[2].slides[1].slideIndex == 4)

        // Repeated group resolution picks closest occurrence (second Chorus index 4 instead of first Chorus index 1)
        let resolved = ProPresenterAPIClient.resolveSlideIndex(
            presentation: expanded,
            storedSlideIndex: 4,
            groupName: "Chorus",
            groupSlideIndex: 1,
            slidePreviewText: "Ch Line 2"
        )
        #expect(resolved == 4)

        let slideIdxJSON = """
        { "presentation_index": { "index": 4, "presentation_id": { "uuid": "pres-arr", "name": "Praise", "index": 0 } } }
        """
        let slideIdx = try JSONDecoder().decode(ProPSlideIndexResponse.self, from: Data(slideIdxJSON.utf8))
        #expect(slideIdx.slideIndex == 4)
        #expect(slideIdx.presentationUUID == "pres-arr")
    }

    @Test("Custom arrangement with Master-only cache preserves stored slide index verbatim")
    @MainActor
    func customArrangementDoesNotRewriteToMasterIndex() async throws {
        let presJSON = """
        {
          "id": { "uuid": "pres-master", "name": "Song", "index": 0 },
          "groups": [
            { "name": "Intro", "slides": [{ "enabled": true, "text": "Intro" }, { "enabled": true, "text": "Intro 2" }] },
            { "name": "Chorus", "slides": [{ "enabled": true, "text": "Hook" }] }
          ]
        }
        """
        let (client, defaults, suiteName, hostKey) = makeTestClient { req in
            if req.url?.path == "/v1/presentation/pres-master" {
                return (200, Data(presJSON.utf8), 0.0)
            }
            return (200, Data("{}".utf8), 0.0)
        }
        defer { cleanupTestClient(hostKey: hostKey, defaults: defaults, suiteName: suiteName) }

        _ = try await client.fetchPresentation(uuid: "pres-master")

        let target = ProPresenterSongTarget(
            playlistUUID: "pl-cust",
            playlistName: "Sunday",
            playlistItemUUID: "pi-1",
            playlistItemIndex: 0,
            presentationUUID: "pres-master",
            presentationName: "Song",
            arrangementName: "Custom Sunday"
        )
        // Stored slideIndex 5 (from custom arrangement) must NOT be rewritten to Master Chorus index 2
        let cue = ProPresenterCue(
            time: 10.0,
            action: .triggerSlide(
                presentationUUID: "pres-master",
                slideIndex: 5,
                groupName: "Chorus",
                groupSlideIndex: 0,
                slidePreviewText: "Hook"
            )
        )
        let req = client.buildRequest(for: cue.action, songTarget: target)
        #expect(req?.url?.path == "/v1/playlist/pl-cust/0/5/trigger")

        let groupReq = client.buildRequest(for: .triggerGroup(presentationUUID: "pres-master", groupName: "Chorus"), songTarget: target)
        #expect(groupReq?.url?.path == "/v1/presentation/active/group/Chorus/trigger")
    }
}
