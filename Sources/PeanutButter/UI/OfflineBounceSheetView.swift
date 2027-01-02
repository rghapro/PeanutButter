import SwiftUI
import AppKit
import UniformTypeIdentifiers

public struct OfflineBounceSheetView: View {
    @ObservedObject var engine: MultitrackAudioEngine
    let lockMode: Bool
    let targetSong: Song?
    let embeddedInPopover: Bool
    let onDismiss: () -> Void

    public enum BounceMode: String, CaseIterable {
        case sessionReference = "Session Reference Track"
        case practiceTracks = "Song Practice Tracks"
    }

    @State private var mode: BounceMode
    @State private var includeClick: Bool = true
    @State private var includeGuide: Bool = true
    @State private var ignoreMixAndAutomation: Bool = false
    @State private var selectedFormat: BounceAudioFormat = .mp3
    @State private var selectedInstruments: Set<PracticeInstrument> = Set(PracticeInstrument.allCases)
    @State private var selectedSongIds: Set<UUID>
    @State private var knownSongIds: Set<UUID>

    @State private var isBouncing: Bool = false
    @State private var progressValue: Double = 0.0
    @State private var statusText: String = ""
    @State private var errorText: String? = nil

    public init(
        engine: MultitrackAudioEngine,
        initialMode: BounceMode = .sessionReference,
        lockMode: Bool = false,
        targetSong: Song? = nil,
        embeddedInPopover: Bool = false,
        onDismiss: @escaping () -> Void
    ) {
        self.engine = engine
        self.lockMode = lockMode
        self.targetSong = targetSong
        self.embeddedInPopover = embeddedInPopover
        self.onDismiss = onDismiss
        self._mode = State(initialValue: initialMode)
        let initialIds = Set(engine.currentSetlist.songs.map(\.id))
        self._selectedSongIds = State(initialValue: initialIds)
        self._knownSongIds = State(initialValue: initialIds)
    }

    private var effectiveSong: Song {
        targetSong ?? engine.currentSong
    }

    private var selectedSongs: [Song] {
        engine.currentSetlist.songs.filter { selectedSongIds.contains($0.id) }
    }

    private var allSongsSelected: Bool {
        let songs = engine.currentSetlist.songs
        return !songs.isEmpty && songs.allSatisfy { selectedSongIds.contains($0.id) }
    }

    public var body: some View {
        Group {
            if embeddedInPopover {
                VStack(spacing: 0) {
                    ZStack {
                        Text("Export Reference")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(1)

                        HStack {
                            Button(action: onDismiss) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                                    .frame(minWidth: 24, minHeight: 28, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(isBouncing)

                            Spacer()
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 43)

                    Divider().background(Color.white.opacity(0.12))

                    VStack(alignment: .leading, spacing: 10) {
                        bounceBodyContent
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Image(systemName: "waveform.and.magnifyingglass")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                        Text(lockMode ? mode.rawValue : "Offline Bounce & Rehearsal Mixes")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                        Spacer()
                        Button(action: onDismiss) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundColor(Color(white: 0.5))
                        }
                        .buttonStyle(.plain)
                        .disabled(isBouncing)
                    }

                    if !lockMode {
                        Picker("", selection: $mode) {
                            ForEach(BounceMode.allCases, id: \.self) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .pickerStyle(.segmented)
                        .disabled(isBouncing)
                    }

                    Divider().background(Color.white.opacity(0.12))

                    bounceBodyContent
                }
                .padding(lockMode && mode == .sessionReference ? 16 : 18)
            }
        }
        .frame(
            width: embeddedInPopover ? 325 : (lockMode && mode == .sessionReference ? 380 : 420),
            height: embeddedInPopover ? 496 : (lockMode && mode == .sessionReference ? 476 : 504)
        )
        .background(Color(red: 0.12, green: 0.13, blue: 0.15))
        .onChange(of: engine.currentSetlist.songs.map(\.id)) { _, newIds in
            let newSet = Set(newIds)
            let addedIds = newSet.subtracting(knownSongIds)
            selectedSongIds = selectedSongIds.intersection(newSet).union(addedIds)
            knownSongIds = newSet
        }
    }

    @ViewBuilder
    private var bounceBodyContent: some View {
            if mode == .sessionReference {
                sessionReferenceSection
            } else {
                practiceTracksSection
            }

            // Common Options
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Include Click Track", isOn: $includeClick)
                    .toggleStyle(.checkbox)
                    .foregroundColor(.white)
                Toggle("Include Guide Track", isOn: $includeGuide)
                    .toggleStyle(.checkbox)
                    .foregroundColor(.white)

                if mode == .sessionReference {
                    VStack(alignment: .leading, spacing: 2) {
                        Toggle("Ignore Mix & Automation", isOn: $ignoreMixAndAutomation)
                            .toggleStyle(.checkbox)
                            .foregroundColor(.white)
                        Text("Exports included tracks unmuted at 0 dB / center with automation bypassed.")
                            .font(.system(size: 10.5))
                            .foregroundColor(Color(white: 0.55))
                            .padding(.leading, 18)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack {
                    Text("Export Format:")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color(white: 0.75))
                    Picker("", selection: $selectedFormat) {
                        ForEach(BounceAudioFormat.allCases) { fmt in
                            Text(fmt.rawValue).tag(fmt)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 160)
                }
            }
            .font(.system(size: 12.5))
            .disabled(isBouncing)

            if isBouncing || !statusText.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: progressValue, total: 1.0)
                    Text(isBouncing ? "Exporting..." : statusText)
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.7))
                }
            }

            if let err = errorText {
                Text(err)
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(red: 0.98, green: 0.35, blue: 0.38))
            }

            Spacer()

            // Action Footer
            HStack {
                Button("Close") {
                    onDismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isBouncing)

                Spacer()

                if mode == .sessionReference {
                    Button(action: startSessionReferenceBounce) {
                        Label("Bounce Reference Track...", systemImage: "arrow.down.doc")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBouncing || selectedSongs.isEmpty)
                } else {
                    Button(action: startPracticeTracksBounce) {
                        Label("Bounce Practice Tracks...", systemImage: "folder.badge.plus")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBouncing || selectedInstruments.isEmpty || effectiveSong.title.isEmpty)
                }
            }
    }

    private var sessionReferenceSection: some View {
        let songs = engine.currentSetlist.songs
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Songs to Include (\(selectedSongs.count)/\(songs.count))")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white)

                Spacer()

                if !songs.isEmpty {
                    Button(allSongsSelected ? "Select None" : "Select All") {
                        if allSongsSelected {
                            selectedSongIds.removeAll()
                        } else {
                            selectedSongIds = Set(songs.map(\.id))
                        }
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                    .buttonStyle(.plain)
                    .disabled(isBouncing)
                }
            }

            if songs.isEmpty {
                Text("No songs in current setlist.")
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(white: 0.55))
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { idx, song in
                            let isChecked = selectedSongIds.contains(song.id)
                            let displayKey = (!song.currentTransposedKey.isEmpty && song.currentTransposedKey != "—")
                                ? song.currentTransposedKey
                                : song.musicalKey
                            Button(action: {
                                if isChecked {
                                    selectedSongIds.remove(song.id)
                                } else {
                                    selectedSongIds.insert(song.id)
                                }
                            }) {
                                HStack(spacing: 8) {
                                    Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(isChecked ? Color(red: 0.28, green: 0.68, blue: 0.98) : Color(white: 0.45))

                                    Text("\(idx + 1). \(song.title.isEmpty ? "Untitled" : song.title)")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(isChecked ? .white : Color(white: 0.55))
                                        .lineLimit(1)
                                        .truncationMode(.tail)

                                    Spacer()

                                    if !displayKey.isEmpty && displayKey != "—" {
                                        Text(displayKey)
                                            .font(.system(size: 10.5, weight: .bold))
                                            .foregroundColor(isChecked ? Color(red: 0.28, green: 0.68, blue: 0.98) : Color(white: 0.45))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(Color.white.opacity(0.07))
                                            .cornerRadius(4)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(isChecked ? 0.05 : 0.02))
                                .cornerRadius(5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(isBouncing)
                        }
                    }
                }
                .frame(maxHeight: embeddedInPopover ? 118 : 165)
            }

            Text("Songs set to \"Stay In Song\" or \"Cue Next Song\" automatically insert a 5-second gap before the next song.")
                .font(.system(size: 10.5))
                .foregroundColor(Color(white: 0.58))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.16))
        .cornerRadius(6)
    }

    private var practiceTracksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Song: \(effectiveSong.title.isEmpty ? "Untitled" : effectiveSong.title)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                Spacer()
                Text("Key of \(effectiveSong.currentTransposedKey)")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
            }

            Text("Target part 0 dB • Click/Guide 0 dB • Core instruments -10 dB • Keys/Synth/BG -20 dB")
                .font(.system(size: 10.5))
                .foregroundColor(Color(white: 0.60))

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                ForEach(PracticeInstrument.allCases) { instrument in
                    Toggle(instrument.rawValue, isOn: Binding(
                        get: { selectedInstruments.contains(instrument) },
                        set: { checked in
                            if checked {
                                selectedInstruments.insert(instrument)
                            } else {
                                selectedInstruments.remove(instrument)
                            }
                        }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                    .foregroundColor(.white)
                }
            }
            .disabled(isBouncing)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.16))
        .cornerRadius(6)
    }

    private func startSessionReferenceBounce() {
        let panel = NSSavePanel()
        let baseName = engine.currentSetlist.name.isEmpty ? "Service" : engine.currentSetlist.name
        panel.nameFieldStringValue = LibraryBrowserManager.sanitizedPackageFilename("\(baseName) Reference", ext: selectedFormat.fileExtension)
        panel.allowedContentTypes = [UTType(filenameExtension: selectedFormat.fileExtension) ?? .audio]
        panel.message = "Choose destination for Session Reference Track"

        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                let chosenIds = selectedSongIds
                let ignoreMix = ignoreMixAndAutomation
                errorText = nil
                isBouncing = true
                progressValue = 0.0
                statusText = "Preparing offline bounce..."
                engine.referenceBounceError = nil
                engine.isBouncingReference = true
                engine.referenceBounceProgress = 0.0
                engine.referenceBounceStatus = "Preparing offline bounce..."

                do {
                    try await OfflineBounceEngine.bounceSessionReference(
                        engine: engine,
                        includedSongIds: chosenIds,
                        includeClick: includeClick,
                        includeGuide: includeGuide,
                        ignoreMixAndAutomation: ignoreMix,
                        format: selectedFormat,
                        outputURL: url,
                        progress: { p, msg in
                            Task { @MainActor in
                                self.progressValue = p
                                self.statusText = msg
                                engine.referenceBounceProgress = p
                                engine.referenceBounceStatus = msg
                            }
                        }
                    )
                    isBouncing = false
                    engine.isBouncingReference = false
                    engine.referenceBounceProgress = 1.0
                    engine.referenceBounceStatus = "Reference Export Complete!"
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    if !engine.isBouncingReference {
                        engine.referenceBounceStatus = ""
                    }
                } catch {
                    isBouncing = false
                    errorText = error.localizedDescription
                    engine.isBouncingReference = false
                    engine.referenceBounceError = error.localizedDescription
                    engine.referenceBounceStatus = "Export failed: \(error.localizedDescription)"
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    if !engine.isBouncingReference {
                        engine.referenceBounceStatus = ""
                        engine.referenceBounceError = nil
                    }
                }
            }
        }
    }

    private func startPracticeTracksBounce() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Export Practice Tracks"
        panel.message = "Choose a folder for the song practice mixes"

        panel.begin { response in
            guard response == .OK, let folderURL = panel.url else { return }
            Task { @MainActor in
                let song = effectiveSong
                let instruments = PracticeInstrument.allCases.filter { selectedInstruments.contains($0) }

                errorText = nil
                isBouncing = true
                progressValue = 0.0
                statusText = "Rendering practice tracks..."

                do {
                    let trackBuffers = await engine.resolveTracksWithBuffersForBounce(song: song)
                    let urls = try await OfflineBounceEngine.bouncePracticeTracks(
                        song: song,
                        trackBuffers: trackBuffers,
                        instruments: instruments,
                        includeClick: includeClick,
                        includeGuide: includeGuide,
                        format: selectedFormat,
                        outputDirectory: folderURL,
                        progress: { p, msg in
                            Task { @MainActor in
                                self.progressValue = p
                                self.statusText = msg
                            }
                        }
                    )
                    isBouncing = false
                    if let first = urls.first {
                        NSWorkspace.shared.activateFileViewerSelecting([first])
                    }
                } catch {
                    isBouncing = false
                    errorText = error.localizedDescription
                }
            }
        }
    }
}
