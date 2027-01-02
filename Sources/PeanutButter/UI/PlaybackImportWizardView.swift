import SwiftUI
import AppKit
import UniformTypeIdentifiers

public struct PlaybackImportWizardView: View {
    @ObservedObject var engine: MultitrackAudioEngine
    var onDismiss: () -> Void
    
    private enum WizardStep: Int, CaseIterable {
        case selectSetlists = 0
        case audioFolder = 1
        case reviewMatches = 2
        case importing = 3
        
        var title: String {
            switch self {
            case .selectSetlists: return "1. Choose Playlists"
            case .audioFolder: return "2. Audio Folder"
            case .reviewMatches: return "3. Match Songs"
            case .importing: return "4. Import"
            }
        }
    }
    
    @State private var currentStep: WizardStep = .selectSetlists
    @State private var dbURL: URL? = nil
    @State private var songsDirURL: URL? = nil
    @State private var loadError: String? = nil
    @State private var isLoadingDB: Bool = true
    
    // Step 1 state
    @State private var allSetlists: [PlaybackSetlistSummary] = []
    @State private var scope: PlaybackImportScope = .upcoming
    @State private var selectedSinglePK: Int64? = nil
    @State private var selectedMultiplePKs: Set<Int64> = []
    @State private var searchText: String = ""
    @State private var cachedLibrarySongsCount: Int? = nil
    @State private var cachedLibraryReadySongsCount: Int? = nil
    @State private var setlistReadinessByPK: [Int64: PlaybackSetlistAudioReadiness] = [:]
    @State private var isCountingLibrarySongs: Bool = false
    
    // Step 2 state
    @State private var selectedAudioRootURL: URL? = nil
    @State private var isDropTargeted: Bool = false
    @State private var isScanningAudio: Bool = false
    @State private var isPreparingStep2: Bool = false
    @State private var autoSkippedAudioFolder: Bool = false
    @State private var preMatchResults: [PlaybackSongMatch] = []
    
    // Step 3 state
    @State private var uniqueSongs: [PlaybackUniqueSong] = []
    @State private var songMatches: [PlaybackSongMatch] = []
    @State private var expandedSongIds: Set<String> = []
    
    // Step 4 state
    @State private var isImporting: Bool = false
    @State private var importProgress: Double = 0.0
    @State private var importStatusText: String = "Preparing import..."
    @State private var importResult: PlaybackImportResult? = nil
    @State private var importError: String? = nil
    @State private var alsoSaveSongsToLibrary: Bool = false
    @State private var saveToCloudLibrary: Bool = LibraryBrowserManager.shared.isCloudConnected
    @State private var libraryCandidates: [LibrarySongCandidate] = []
    @State private var preMatchedLibraryCount: Int = 0

    // Arrangement Recovery state
    @State private var isRecoveryMode: Bool = false
    @State private var isScanningRecovery: Bool = false
    @State private var recoveryCandidates: [PlaybackArrangementRecoveryCandidate] = []
    @State private var selectedRecoveryIds: Set<URL> = []
    @State private var isApplyingRecovery: Bool = false
    @State private var recoveryStatusText: String = ""
    @State private var recoveryResult: PlaybackArrangementRecoveryResult? = nil
    @State private var recoveryError: String? = nil
    
    private let bgDark = Color(red: 0.11, green: 0.12, blue: 0.13)
    private let cardBg = Color(red: 0.16, green: 0.17, blue: 0.19)
    private let accentBlue = Color(red: 0.28, green: 0.68, blue: 0.98)
    
    public init(engine: MultitrackAudioEngine, onDismiss: @escaping () -> Void) {
        self.engine = engine
        self.onDismiss = onDismiss
    }
    
    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().background(Color.white.opacity(0.12))
            if !isRecoveryMode {
                stepIndicatorBar
                Divider().background(Color.white.opacity(0.08))
            }
            
            Group {
                if isRecoveryMode {
                    recoveryView
                } else {
                    switch currentStep {
                    case .selectSetlists:
                        step1SelectSetlists
                    case .audioFolder:
                        step2AudioFolder
                    case .reviewMatches:
                        step3ReviewMatches
                    case .importing:
                        step4Importing
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            
            Divider().background(Color.white.opacity(0.12))
            footerBar
        }
        .frame(width: 720, height: 560)
        .background(bgDark)
        .onAppear {
            loadPlaybackDatabase()
        }
    }
    
    // MARK: - Header & Step Bar
    
    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Import from Playback")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                Text("Bring over setlists, arrangements, trimmed sections, MIDI cues, artwork, and stems")
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(white: 0.6))
            }
            Spacer()
            if currentStep == .selectSetlists && dbURL != nil && !isRecoveryMode {
                Button {
                    isRecoveryMode = true
                    scanForRecoverableArrangements()
                } label: {
                    Label("Recover Arrangements", systemImage: "arrow.counterclockwise.circle")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .padding(.trailing, 8)
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundColor(Color(white: 0.45))
            }
            .buttonStyle(.plain)
            .disabled(isImporting || isApplyingRecovery)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
    
    private var stepIndicatorBar: some View {
        HStack(spacing: 12) {
            ForEach(WizardStep.allCases, id: \.rawValue) { step in
                let isActive = step == currentStep
                let isDone = step.rawValue < currentStep.rawValue || (step == .importing && importResult != nil)
                HStack(spacing: 6) {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle.fill")
                        .font(.system(size: isDone ? 12 : 7))
                        .foregroundColor(isDone ? .green : (isActive ? accentBlue : Color(white: 0.35)))
                    Text(step.title)
                        .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                        .foregroundColor(isActive ? .white : (isDone ? Color(white: 0.8) : Color(white: 0.45)))
                }
                if step != .importing {
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color(red: 0.13, green: 0.14, blue: 0.16))
    }
    
    // MARK: - Step 1: Select Setlists
    
    private var filteredSetlists: [PlaybackSetlistSummary] {
        let base: [PlaybackSetlistSummary]
        switch scope {
        case .upcoming:
            base = allSetlists.filter { $0.isUpcoming }
        case .single, .all:
            base = allSetlists
        case .songsToLibrary:
            base = []
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { $0.title.lowercased().contains(q) }
    }
    
    private var chosenSetlists: [PlaybackSetlistSummary] {
        switch scope {
        case .single:
            guard let pk = selectedSinglePK,
                  let found = allSetlists.first(where: { $0.pk == pk }) else { return [] }
            return [found]
        case .upcoming:
            return allSetlists.filter { $0.isUpcoming && selectedMultiplePKs.contains($0.pk) }
        case .all:
            return allSetlists.filter { selectedMultiplePKs.contains($0.pk) }
        case .songsToLibrary:
            return []
        }
    }
    
    private var step1SelectSetlists: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isLoadingDB {
                Spacer()
                HStack {
                    Spacer()
                    ProgressView("Reading Playback library...")
                        .foregroundColor(.white)
                    Spacer()
                }
                Spacer()
            } else if let error = loadError {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "externaldrive.badge.exclamationmark")
                        .font(.system(size: 36))
                        .foregroundColor(.orange)
                    Text("Could Not Access Playback Library")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundColor(Color(white: 0.65))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                    Button("Locate Playback Folder or AppData.storedata...") {
                        pickPlaybackContainerManually()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                Picker("Import Scope", selection: $scope) {
                    ForEach(PlaybackImportScope.allCases) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: scope) { newScope in
                    syncSelectionForScope(newScope)
                }

                if LibraryBrowserManager.shared.isCloudConnected {
                    HStack(spacing: 8) {
                        Text("Save to:")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color(white: 0.72))
                        Picker("Save Destination", selection: $saveToCloudLibrary) {
                            Text("Local").tag(false)
                            Text("Cloud").tag(true)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 170)
                        Spacer()
                    }
                }
                
                if scope == .songsToLibrary {
                    libraryImportSummaryCard
                } else {
                    HStack(spacing: 8) {
                        HStack {
                            Image(systemName: "magnifyingglass")
                                .foregroundColor(Color(white: 0.5))
                            TextField("Search Playback setlists...", text: $searchText)
                                .textFieldStyle(.plain)
                                .foregroundColor(.white)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(cardBg)
                        .cornerRadius(6)
                        
                        if scope != .single {
                            Button("Select All") {
                                selectedMultiplePKs = Set(filteredSetlists.map { $0.pk })
                            }
                            .buttonStyle(.bordered)
                            Button("Clear") {
                                selectedMultiplePKs.removeAll()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    
                    if filteredSetlists.isEmpty {
                        Spacer()
                        Text(scope == .upcoming ? "No upcoming playlists found in Playback. Try 'Single Playlist' or 'All Playlists'." : "No matching playlists found.")
                            .font(.system(size: 13))
                            .foregroundColor(Color(white: 0.6))
                            .frame(maxWidth: .infinity, alignment: .center)
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(filteredSetlists) { item in
                                    setlistRow(item)
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(18)
    }
    
    private var libraryImportSummaryCard: some View {
        VStack(spacing: 14) {
            Spacer()
            VStack(spacing: 10) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 34))
                    .foregroundColor(accentBlue)
                
                if isCountingLibrarySongs {
                    ProgressView("Scanning Playback's local song cache...")
                        .foregroundColor(.white)
                } else if let count = cachedLibrarySongsCount {
                    Text("\(count) Unique \(count == 1 ? "Song" : "Songs") Found in Playback")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                    if let readyCount = cachedLibraryReadySongsCount, count > 0 {
                        let missingCount = max(0, count - readyCount)
                        HStack(spacing: 8) {
                            if readyCount > 0 {
                                HStack(spacing: 4) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 10.5))
                                    Text("\(readyCount) ready from Playback / Library")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .foregroundColor(.green)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.green.opacity(0.15))
                                .cornerRadius(999)
                            }
                            if missingCount > 0 {
                                Text("\(missingCount) need stem folders")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.orange)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Color.orange.opacity(0.16))
                                    .cornerRadius(999)
                            }
                        }
                        .padding(.top, 2)
                    }
                } else {
                    Text("Import All Cached Playback Songs")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                }
                
                Text("Scans every song cached in Playback's local database, deduplicates repeated songs across playlists, lets you match your stem audio folder once, and exports each song as a .pbsong package into your PeanutButter Song Library (+ Add a Song).")
                    .font(.system(size: 12.5))
                    .foregroundColor(Color(white: 0.72))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
                
                Text("Note: Only songs that have been opened in a Playback setlist exist in Playback's local database. Cloud-only MultiTracks songs that were never downloaded to Playback are not stored locally.")
                    .font(.system(size: 11))
                    .foregroundColor(Color(white: 0.55))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .padding(.top, 2)
            }
            .padding(22)
            .frame(maxWidth: .infinity)
            .background(cardBg)
            .cornerRadius(10)
            Spacer()
        }
    }

    private func setlistRow(_ item: PlaybackSetlistSummary) -> some View {
        let isSelected: Bool = {
            switch scope {
            case .single: return selectedSinglePK == item.pk
            case .upcoming, .all: return selectedMultiplePKs.contains(item.pk)
            case .songsToLibrary: return false
            }
        }()
        
        return Button(action: {
            switch scope {
            case .single:
                selectedSinglePK = item.pk
            case .upcoming, .all:
                if selectedMultiplePKs.contains(item.pk) {
                    selectedMultiplePKs.remove(item.pk)
                } else {
                    selectedMultiplePKs.insert(item.pk)
                }
            case .songsToLibrary:
                break
            }
        }) {
            HStack(spacing: 12) {
                Image(systemName: scope == .single
                      ? (isSelected ? "largecircle.fill.circle" : "circle")
                      : (isSelected ? "checkmark.square.fill" : "square"))
                    .font(.system(size: 16))
                    .foregroundColor(isSelected ? accentBlue : Color(white: 0.45))
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                    Text(item.formattedDate)
                        .font(.system(size: 11.5))
                        .foregroundColor(Color(white: 0.6))
                }
                
                Spacer()
                
                if let readiness = setlistReadinessByPK[item.pk] {
                    if readiness.allReady {
                        HStack(spacing: 3) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("Audio Ready")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.15))
                        .cornerRadius(4)
                    } else if readiness.readySongCount > 0 {
                        Text("\(readiness.readySongCount)/\(readiness.totalSongCount) Audio")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.16))
                            .cornerRadius(4)
                    } else {
                        Text("Needs Stems")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Color(white: 0.6))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.06))
                            .cornerRadius(4)
                    }
                }
                
                Text("\(item.songCount) \(item.songCount == 1 ? "song" : "songs")")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(Color(white: 0.7))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.07))
                    .cornerRadius(4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(isSelected ? accentBlue.opacity(0.14) : cardBg)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? accentBlue.opacity(0.6) : Color.clear, lineWidth: 1)
            )
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Step 2: Audio Folder

    private var originalKeyAudioTipBanner: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lightbulb.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(accentBlue)
                .padding(.top, 1)
            (
                Text("Tip: ").fontWeight(.semibold).foregroundColor(accentBlue)
                + Text("Use each song's ")
                + Text("original-key").fontWeight(.semibold).foregroundColor(.white)
                + Text(" audio stems when matching. PeanutButter will automatically transpose the song to your setlist's target key on import.")
            )
            .font(.system(size: 11.5))
            .foregroundColor(Color.white.opacity(0.88))
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(accentBlue.opacity(0.10))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(accentBlue.opacity(0.30), lineWidth: 1)
        )
        .cornerRadius(8)
    }
    
    private var step2AudioFolder: some View {
        VStack(spacing: 12) {
            if isPreparingStep2 {
                Spacer()
                HStack {
                    Spacer()
                    ProgressView("Checking song audio...")
                        .foregroundColor(.white)
                    Spacer()
                }
                Spacer()
            } else {
                let readyCount = preMatchResults.filter { $0.isAudioSatisfied }.count
                let missingMatches = preMatchResults.filter { !$0.isAudioSatisfied }
                
                VStack(spacing: 6) {
                    Text("Point to Your Song Audio Folder")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                    Text("Select or drop a parent folder containing subfolders for your songs (e.g. Song Name/Drums.wav, Keys.wav). We'll automatically match them to your \(uniqueSongs.count) unique songs.")
                        .font(.system(size: 12))
                        .foregroundColor(Color(white: 0.65))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 520)
                }
                
                if readyCount > 0 && !missingMatches.isEmpty {
                    let previewNames = missingMatches.prefix(3).map { $0.song.title }.joined(separator: ", ")
                    let remaining = missingMatches.count - 3
                    let namesLabel = remaining > 0 ? "\(previewNames) + \(remaining) more" : previewNames
                    HStack(spacing: 10) {
                        HStack(spacing: 5) {
                            Text("\(readyCount) ready")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.green)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.16))
                                .cornerRadius(4)
                            Text("Playback / Library")
                                .font(.system(size: 11))
                                .foregroundColor(Color(white: 0.72))
                        }
                        Spacer()
                        HStack(spacing: 5) {
                            Text("\(missingMatches.count) need \(missingMatches.count == 1 ? "folder" : "folders"):")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.orange)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.16))
                                .cornerRadius(4)
                            Text(namesLabel)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Color(white: 0.85))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(cardBg)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.white.opacity(0.1), lineWidth: 1)
                    )
                    .cornerRadius(8)
                }
                
                VStack(spacing: 12) {
                    Image(systemName: selectedAudioRootURL != nil ? "folder.fill.badge.checkmark" : "folder.badge.plus")
                        .font(.system(size: 40))
                        .foregroundColor(selectedAudioRootURL != nil ? .green : accentBlue)
                    
                    if let url = selectedAudioRootURL {
                        Text(url.lastPathComponent)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                        Text(url.path)
                            .font(.system(size: 11))
                            .foregroundColor(Color(white: 0.55))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text("Drag & drop your stems folder here")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(.white)
                    }
                    
                    HStack(spacing: 12) {
                        Button(selectedAudioRootURL == nil ? "Choose Audio Folder..." : "Change Folder...") {
                            pickAudioLibraryFolder()
                        }
                        .buttonStyle(.borderedProminent)
                        
                        if selectedAudioRootURL != nil {
                            Button("Clear") {
                                selectedAudioRootURL = nil
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 175)
                .background(isDropTargeted ? accentBlue.opacity(0.18) : cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(
                            style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                        )
                        .foregroundColor(isDropTargeted ? accentBlue : Color.white.opacity(0.2))
                )
                .cornerRadius(12)
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleAudioFolderDrop(providers)
                }

                originalKeyAudioTipBanner
                
                Spacer()
            }
        }
        .padding(20)
    }
    
    // MARK: - Step 3: Review Matches
    
    private var step3ReviewMatches: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isScanningAudio {
                Spacer()
                HStack {
                    Spacer()
                    ProgressView("Scanning audio folders and matching tracks...")
                        .foregroundColor(.white)
                    Spacer()
                }
                Spacer()
            } else {
                HStack {
                    let matchedSongs = songMatches.filter { $0.isAudioSatisfied }.count
                    let ambiguousCount = songMatches.filter { $0.libraryMatchConfidence == .ambiguous && $0.matchedLibrarySong == nil }.count
                    Text("\(matchedSongs) of \(songMatches.count) unique songs have audio matched")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                    if ambiguousCount > 0 {
                        Text("• \(ambiguousCount) need version review")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.orange)
                    }
                    Spacer()
                    Text("Click a song to inspect individual tracks")
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.55))
                }

                if autoSkippedAudioFolder {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundColor(.green)
                        Text("All \(songMatches.count) \(songMatches.count == 1 ? "song already has" : "songs already have") audio ready. You can still pick a custom WAV folder on any song below.")
                            .font(.system(size: 11.5))
                            .foregroundColor(.white)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Bulk Audio Folder...") {
                            autoSkippedAudioFolder = false
                            currentStep = .audioFolder
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.green.opacity(0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.green.opacity(0.35), lineWidth: 1)
                    )
                    .cornerRadius(8)
                }

                if !autoSkippedAudioFolder || songMatches.contains(where: { $0.matchedFolderURL != nil || !$0.isAudioSatisfied }) {
                    originalKeyAudioTipBanner
                }
                
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(songMatches.enumerated()), id: \.element.id) { idx, match in
                            songMatchCard(index: idx, match: match)
                        }
                    }
                }
            }
        }
        .padding(18)
    }
    
    private func songMatchCard(index: Int, match: PlaybackSongMatch) -> some View {
        let isExpanded = expandedSongIds.contains(match.id)
        let song = match.song
        let needsCount = song.needsAudioCount
        let matchedCount = match.matchedUserTrackCount
        let allSatisfied = needsCount == 0 || matchedCount == needsCount
        
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                if song.isClickAndPad {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(accentBlue.opacity(0.16))
                        .frame(width: 42, height: 42)
                        .overlay(Image(systemName: "metronome").foregroundColor(accentBlue))
                } else if let artData = song.artworkData, let img = NSImage(data: artData) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 42, height: 42)
                        .cornerRadius(6)
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 42, height: 42)
                        .overlay(Image(systemName: "music.note").foregroundColor(Color(white: 0.5)))
                }
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    if song.isClickAndPad {
                        let decimals = Song.tempoDecimalPrecision(for: song.bpm)
                        let bpmLabel = Song.formatBPM(song.bpm, decimals: decimals)
                        Text("\(bpmLabel) BPM • \(song.timeSignatureNumerator)/\(song.timeSignatureDenominator)" + (song.musicalKey.isEmpty ? " • Click Only" : " • Pad in \(song.musicalKey)"))
                            .font(.system(size: 11))
                            .foregroundColor(Color(white: 0.6))
                            .lineLimit(1)
                    } else {
                        HStack(spacing: 6) {
                            if !song.artist.isEmpty {
                                Text(song.artist)
                            }
                            Text("• \(Int(song.bpm.rounded())) BPM • Key \(song.musicalKey)")
                        }
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.6))
                        .lineLimit(1)
                    }
                }
                
                Spacer()
                
                if song.isClickAndPad {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("Click & Pad ready")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.green.opacity(0.15))
                    .cornerRadius(4)
                } else {
                    if let lib = match.matchedLibrarySong {
                        VStack(alignment: .trailing, spacing: 2) {
                            HStack(spacing: 4) {
                                Image(systemName: lib.source == .cloud ? "icloud.fill" : "internaldrive")
                                    .font(.system(size: 10))
                                Text("\(lib.source.rawValue) Library")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundColor(lib.source == .cloud ? Color(red: 0.30, green: 0.88, blue: 0.98) : .green)
                            Text(lib.displaySubtitle)
                                .font(.system(size: 10))
                                .foregroundColor(Color(white: 0.6))
                                .lineLimit(1)
                        }
                    } else if let folder = match.matchedFolderURL {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Folder (\(matchedCount)/\(needsCount))")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(allSatisfied ? .green : .orange)
                            Text(folder.lastPathComponent)
                                .font(.system(size: 10))
                                .foregroundColor(Color(white: 0.55))
                                .lineLimit(1)
                        }
                    } else if song.hasCompletePlaybackAudio {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("Playback Audio (\(song.embeddedM4ACount) \(song.embeddedM4ACount == 1 ? "stem" : "stems"))")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundColor(.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.15))
                        .cornerRadius(4)
                    } else if match.libraryMatchConfidence == .ambiguous {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Multiple Matches - Pick Version")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.orange)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.orange.opacity(0.16))
                                .cornerRadius(4)
                            if song.embeddedM4ACount > 0 {
                                Text("\(song.embeddedM4ACount) Playback .m4a available")
                                    .font(.system(size: 10))
                                    .foregroundColor(Color(white: 0.6))
                            }
                        }
                    } else if song.embeddedM4ACount > 0 {
                        let totalMusical = song.embeddedM4ACount + song.missingMusicalAudioCount
                        Text("Playback Audio (\(song.embeddedM4ACount)/\(totalMusical)) • \(song.missingMusicalAudioCount) missing")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.16))
                            .cornerRadius(4)
                    } else {
                        Text("Needs Audio Folder")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.16))
                            .cornerRadius(4)
                    }

                    if !libraryCandidates.isEmpty {
                        Menu(match.matchedLibrarySong != nil ? "Change Library..." : "Library...") {
                            if !match.libraryCandidates.isEmpty {
                                Section("Suggested Matches") {
                                    ForEach(match.libraryCandidates) { cand in
                                        Button("\(cand.title) (\(cand.displaySubtitle))") {
                                            songMatches[index].matchedLibrarySong = cand
                                            songMatches[index].libraryMatchConfidence = .high
                                            songMatches[index].matchedFolderURL = nil
                                        }
                                    }
                                }
                            }
                            Menu("All Library Songs") {
                                ForEach(libraryCandidates) { cand in
                                    Button("\(cand.title) (\(cand.displaySubtitle))") {
                                        songMatches[index].matchedLibrarySong = cand
                                        songMatches[index].libraryMatchConfidence = .high
                                        songMatches[index].matchedFolderURL = nil
                                    }
                                }
                            }
                            if match.matchedLibrarySong != nil {
                                Divider()
                                Button("None (Use Audio Folder)") {
                                    songMatches[index].matchedLibrarySong = nil
                                    songMatches[index].libraryMatchConfidence = match.libraryCandidates.isEmpty ? .none : .ambiguous
                                }
                            }
                        }
                        .controlSize(.small)
                    }
                    
                    Button("Pick Folder...") {
                        pickFolderForSong(at: index)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    
                    Button(action: {
                        if isExpanded {
                            expandedSongIds.remove(match.id)
                        } else {
                            expandedSongIds.insert(match.id)
                        }
                    }) {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Color(white: 0.6))
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            
            if isExpanded && !song.isClickAndPad {
                Divider().background(Color.white.opacity(0.08))
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(song.tracks.filter { !$0.isGeneratedClickSubdivision }) { track in
                        HStack {
                            Text(track.title)
                                .font(.system(size: 11.5))
                                .foregroundColor(.white)
                                .frame(width: 170, alignment: .leading)
                                .lineLimit(1)
                            
                            if let localM4A = track.localM4AURL {
                                Text("Playback .m4a (\(localM4A.lastPathComponent))")
                                    .font(.system(size: 11))
                                    .foregroundColor(.green)
                            } else if !match.availableAudioFiles.isEmpty {
                                Picker("", selection: Binding<URL?>(
                                    get: { songMatches[index].trackFileMatches[track.pk] },
                                    set: { newVal in
                                        if let url = newVal {
                                            songMatches[index].trackFileMatches[track.pk] = url
                                        } else {
                                            songMatches[index].trackFileMatches.removeValue(forKey: track.pk)
                                        }
                                    }
                                )) {
                                    Text("- Unlinked -").tag(URL?.none)
                                    ForEach(match.availableAudioFiles, id: \.self) { fileURL in
                                        Text(fileURL.lastPathComponent).tag(URL?.some(fileURL))
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)
                            } else if track.isClickOrGuide || StemTrack.autoDetectRole(for: track.title) == .click || StemTrack.autoDetectRole(for: track.title) == .guide {
                                Text("Generated automatically by PeanutButter")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(white: 0.5))
                            } else {
                                Text("Unlinked (pick a folder above)")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(white: 0.5))
                            }
                            Spacer()
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.2))
            }
        }
        .background(cardBg)
        .cornerRadius(8)
    }
    
    // MARK: - Step 4: Importing / Done
    
    private var step4Importing: some View {
        VStack(spacing: 16) {
            Spacer()
            if isImporting {
                ProgressView(value: importProgress)
                    .progressViewStyle(.linear)
                    .frame(width: 360)
                Text(importStatusText)
                    .font(.system(size: 13))
                    .foregroundColor(Color(white: 0.75))
            } else if let err = importError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 38))
                    .foregroundColor(.red)
                Text("Import Failed")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                Text(err)
                    .font(.system(size: 12))
                    .foregroundColor(Color(white: 0.7))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            } else if let res = importResult {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 44))
                    .foregroundColor(.green)
                Text("Import Complete")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                if res.isLibrarySongImport {
                    Text("Imported \(res.songCount) \(res.songCount == 1 ? "song" : "songs") (\(res.linkedAudioFilesCount) audio tracks linked) into your Song Library (+ Add a Song).")
                        .font(.system(size: 12.5))
                        .foregroundColor(Color(white: 0.75))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                } else {
                    let savedSongsSuffix = res.importedSongURLs.isEmpty
                        ? ""
                        : " and saved \(res.importedSongURLs.count) \(res.importedSongURLs.count == 1 ? "song" : "songs") to your Song Library."
                    let setlistsSuffix = res.importedSongURLs.isEmpty ? " into your Local Setlists." : ""
                    Text("Imported \(res.setlistCount) \(res.setlistCount == 1 ? "setlist" : "setlists") (\(res.songCount) songs, \(res.linkedAudioFilesCount) audio tracks linked)\(setlistsSuffix)\(savedSongsSuffix)")
                        .font(.system(size: 12.5))
                        .foregroundColor(Color(white: 0.75))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                    
                    if let firstURL = res.importedSessionURLs.first {
                        Button("Open First Imported Setlist") {
                            try? engine.loadSession(from: firstURL)
                            onDismiss()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            Spacer()
        }
        .padding(20)
    }
    
    // MARK: - Recovery View

    private var selectedRecoverableArrangementsCount: Int {
        recoveryCandidates
            .filter { selectedRecoveryIds.contains($0.id) }
            .reduce(0) { $0 + $1.recoverableArrangements.count }
    }

    private var recoveryView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if isScanningRecovery {
                Spacer()
                HStack {
                    Spacer()
                    ProgressView("Scanning Playback database for missing arrangements...")
                        .foregroundColor(.white)
                    Spacer()
                }
                Spacer()
            } else if isApplyingRecovery {
                Spacer()
                VStack(spacing: 12) {
                    ProgressView()
                        .scaleEffect(1.1)
                    Text(recoveryStatusText.isEmpty ? "Restoring arrangements..." : recoveryStatusText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else if let error = recoveryError {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 36))
                        .foregroundColor(.orange)
                    Text("Arrangement Scan Failed")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundColor(Color(white: 0.65))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                    Button("Retry") {
                        scanForRecoverableArrangements()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else if let res = recoveryResult {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 40))
                        .foregroundColor(.green)
                    Text("Arrangements Restored")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                    Text("Restored \(res.restoredArrangementsCount) \(res.restoredArrangementsCount == 1 ? "arrangement" : "arrangements") across \(res.updatedSongsCount) \(res.updatedSongsCount == 1 ? "song" : "songs").")
                        .font(.system(size: 13))
                        .foregroundColor(Color(white: 0.78))
                    if !res.updatedSongTitles.isEmpty {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(res.updatedSongTitles, id: \.self) { title in
                                    HStack(spacing: 6) {
                                        Image(systemName: "music.note")
                                            .font(.system(size: 11))
                                            .foregroundColor(accentBlue)
                                        Text(title)
                                            .font(.system(size: 12))
                                            .foregroundColor(.white)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                        }
                        .frame(maxWidth: 440, maxHeight: 160)
                        .background(cardBg)
                        .cornerRadius(8)
                    }
                    if !res.failedSongs.isEmpty {
                        Text("\(res.failedSongs.count) song(s) could not be updated.")
                            .font(.system(size: 11.5))
                            .foregroundColor(.orange)
                    }
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else if recoveryCandidates.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 36))
                        .foregroundColor(.green)
                    Text("No Missing Arrangements Found")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                    Text("All of your Local and Cloud Library songs already have every arrangement found in Playback.")
                        .font(.system(size: 12))
                        .foregroundColor(Color(white: 0.65))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                let totalArrs = recoveryCandidates.reduce(0) { $0 + $1.recoverableArrangements.count }
                HStack {
                    Text("Found \(totalArrs) missing \(totalArrs == 1 ? "arrangement" : "arrangements") across \(recoveryCandidates.count) library \(recoveryCandidates.count == 1 ? "song" : "songs")")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Color(white: 0.85))
                    Spacer()
                    Button("Select All") {
                        selectedRecoveryIds = Set(recoveryCandidates.map(\.id))
                    }
                    .buttonStyle(.bordered)
                    Button("Clear") {
                        selectedRecoveryIds.removeAll()
                    }
                    .buttonStyle(.bordered)
                }

                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(recoveryCandidates) { cand in
                            let isSelected = selectedRecoveryIds.contains(cand.id)
                            Button {
                                if isSelected {
                                    selectedRecoveryIds.remove(cand.id)
                                } else {
                                    selectedRecoveryIds.insert(cand.id)
                                }
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 16))
                                        .foregroundColor(isSelected ? accentBlue : Color(white: 0.45))
                                        .padding(.top, 2)

                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 6) {
                                            Text(cand.librarySong.title)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundColor(.white)
                                            if !cand.librarySong.artist.isEmpty {
                                                Text(cand.librarySong.artist)
                                                    .font(.system(size: 11.5))
                                                    .foregroundColor(Color(white: 0.6))
                                                    .lineLimit(1)
                                            }
                                            Spacer()
                                            Text(cand.librarySong.source == .cloud ? "Cloud" : "Local")
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundColor(cand.librarySong.source == .cloud ? accentBlue : .green)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background((cand.librarySong.source == .cloud ? accentBlue : Color.green).opacity(0.16))
                                                .cornerRadius(4)
                                        }

                                        Text(cand.existingArrangementNames.isEmpty
                                             ? "Currently: Default only"
                                             : "Currently: \(cand.existingArrangementNames.count) saved")
                                            .font(.system(size: 11))
                                            .foregroundColor(Color(white: 0.55))

                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 6) {
                                                let enrichedSet = Set(cand.enrichedArrangementNames.map { $0.lowercased() })
                                                ForEach(cand.recoverableArrangements) { arr in
                                                    let isEnriched = enrichedSet.contains(arr.name.lowercased())
                                                    Text(isEnriched
                                                         ? "↻ \(arr.name) (mix/cues/labels)"
                                                         : "+ \(arr.name) (\(arr.sections.count) sections)")
                                                        .font(.system(size: 11, weight: .medium))
                                                        .foregroundColor(.white)
                                                        .padding(.horizontal, 8)
                                                        .padding(.vertical, 3)
                                                        .background((isEnriched ? Color.orange : accentBlue).opacity(0.24))
                                                        .cornerRadius(5)
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(cardBg)
                                .cornerRadius(8)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(isSelected ? accentBlue.opacity(0.55) : Color.white.opacity(0.06), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(18)
    }

    // MARK: - Footer Navigation
    
    private var footerBar: some View {
        HStack {
            if isRecoveryMode {
                if !isApplyingRecovery && recoveryResult == nil {
                    Button("Back") {
                        isRecoveryMode = false
                        recoveryError = nil
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                if recoveryResult != nil {
                    Button("Done") {
                        onDismiss()
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    let songCount = selectedRecoveryIds.count
                    let arrCount = selectedRecoverableArrangementsCount
                    Button("Restore \(arrCount) \(arrCount == 1 ? "Arrangement" : "Arrangements") to \(songCount) \(songCount == 1 ? "Song" : "Songs")") {
                        applySelectedRecoveries()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedRecoveryIds.isEmpty || isScanningRecovery || isApplyingRecovery || recoveryCandidates.isEmpty)
                }
            } else {
                if currentStep == .audioFolder || currentStep == .reviewMatches {
                Button("Back") {
                    if currentStep == .reviewMatches {
                        if autoSkippedAudioFolder {
                            autoSkippedAudioFolder = false
                            currentStep = .selectSetlists
                        } else {
                            currentStep = .audioFolder
                        }
                    } else if currentStep == .audioFolder {
                        currentStep = .selectSetlists
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isPreparingStep2)
            }
            
            Spacer()
            
            switch currentStep {
            case .selectSetlists:
                if scope == .songsToLibrary {
                    let countLabel = cachedLibrarySongsCount.map { "\($0) \($0 == 1 ? "song" : "songs")" } ?? "All Songs"
                    Button("Next (\(countLabel))") {
                        advanceFromStep1()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(dbURL == nil || isLoadingDB || isCountingLibrarySongs || cachedLibrarySongsCount == 0)
                } else {
                    let count = chosenSetlists.count
                    Button("Next (\(count) selected)") {
                        advanceFromStep1()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(count == 0 || isLoadingDB)
                }
                
            case .audioFolder:
                let readyCount = preMatchResults.filter { $0.isAudioSatisfied }.count
                Button(readyCount > 0 ? "Continue Without Folder" : "Skip Missing Audio") {
                    selectedAudioRootURL = nil
                    advanceFromStep2()
                }
                .buttonStyle(.bordered)
                .disabled(isPreparingStep2)
                
                Button("Match Songs") {
                    advanceFromStep2()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isPreparingStep2 || selectedAudioRootURL == nil)
                
            case .reviewMatches:
                if scope == .songsToLibrary {
                    Button("Import \(uniqueSongs.count) \(uniqueSongs.count == 1 ? "Song" : "Songs") to Library") {
                        startImport()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isScanningAudio || uniqueSongs.isEmpty)
                } else {
                    Toggle("Also save songs to Song Library", isOn: $alsoSaveSongsToLibrary)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                        .foregroundColor(Color(white: 0.82))
                        .padding(.trailing, 8)
                    
                    Button("Import \(chosenSetlists.count) \(chosenSetlists.count == 1 ? "Playlist" : "Playlists")") {
                        startImport()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isScanningAudio)
                }
                
            case .importing:
                Button("Done") {
                    onDismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isImporting)
            }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
    
    // MARK: - Actions
    
    private func loadPlaybackDatabase(customURL: URL? = nil) {
        isLoadingDB = true
        loadError = nil
        
        Task.detached(priority: .userInitiated) {
            guard let resolved = PlaybackImporter.shared.resolveDefaultDatabase(customContainerOrDB: customURL) else {
                await MainActor.run {
                    self.isLoadingDB = false
                    self.loadError = "Playback's local database was not readable at ~/Library/Containers/com.multitracks.custommixplayer/. Click below to grant access to that folder or pick AppData.storedata."
                }
                return
            }
            
            do {
                let setlists = try PlaybackImporter.shared.fetchSetlists(dbURL: resolved.dbURL)
                let cloudSongsDir = await MainActor.run { LibraryBrowserManager.shared.cloudSongsDirectory }
                let localSongsDir = await MainActor.run { LibraryBrowserManager.shared.songsDirectory }
                await MainActor.run {
                    self.dbURL = resolved.dbURL
                    self.songsDirURL = resolved.songsURL
                    self.allSetlists = setlists
                    self.syncSelectionForScope(self.scope)
                    self.isLoadingDB = false
                }
                let summary = PlaybackImporter.shared.fetchAudioReadinessSummary(
                    dbURL: resolved.dbURL,
                    songsDirURL: resolved.songsURL,
                    cloudSongsDir: cloudSongsDir,
                    localSongsDir: localSongsDir
                )
                await MainActor.run {
                    self.setlistReadinessByPK = summary.bySetlistPK
                    self.libraryCandidates = summary.libraryCandidates
                    self.cachedLibrarySongsCount = summary.uniqueLibrarySongCount
                    self.cachedLibraryReadySongsCount = summary.readyLibrarySongCount
                }
            } catch {
                await MainActor.run {
                    self.isLoadingDB = false
                    self.loadError = error.localizedDescription
                }
            }
        }
    }
    
    private func syncSelectionForScope(_ newScope: PlaybackImportScope) {
        switch newScope {
        case .single:
            if selectedSinglePK == nil {
                selectedSinglePK = allSetlists.first?.pk
            }
        case .upcoming:
            selectedMultiplePKs = Set(allSetlists.filter { $0.isUpcoming }.map { $0.pk })
        case .all:
            selectedMultiplePKs = Set(allSetlists.map { $0.pk })
        case .songsToLibrary:
            loadCachedLibrarySongCountIfNeeded()
        }
    }

    private func loadCachedLibrarySongCountIfNeeded() {
        guard cachedLibrarySongsCount == nil, !isCountingLibrarySongs,
              let dbURL = dbURL, let songsDirURL = songsDirURL else { return }
        isCountingLibrarySongs = true
        let cloudSongsDir = LibraryBrowserManager.shared.cloudSongsDirectory
        let localSongsDir = LibraryBrowserManager.shared.songsDirectory
        Task.detached(priority: .userInitiated) {
            let summary = PlaybackImporter.shared.fetchAudioReadinessSummary(
                dbURL: dbURL,
                songsDirURL: songsDirURL,
                cloudSongsDir: cloudSongsDir,
                localSongsDir: localSongsDir
            )
            await MainActor.run {
                if self.setlistReadinessByPK.isEmpty {
                    self.setlistReadinessByPK = summary.bySetlistPK
                }
                if self.libraryCandidates.isEmpty {
                    self.libraryCandidates = summary.libraryCandidates
                }
                self.cachedLibrarySongsCount = summary.uniqueLibrarySongCount
                self.cachedLibraryReadySongsCount = summary.readyLibrarySongCount
                self.isCountingLibrarySongs = false
            }
        }
    }
    
    private func pickPlaybackContainerManually() {
        let panel = NSOpenPanel()
        panel.title = "Select Playback Data Folder or AppData.storedata"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = PlaybackImporter.defaultContainerURL
        if panel.runModal() == .OK, let url = panel.url {
            loadPlaybackDatabase(customURL: url)
        }
    }
    
    private func advanceFromStep1() {
        guard let dbURL = dbURL, let songsDirURL = songsDirURL else { return }
        let pks = chosenSetlists.map { $0.pk }
        let isLibraryScope = (scope == .songsToLibrary)
        let cloudSongsDir = LibraryBrowserManager.shared.cloudSongsDirectory
        let localSongsDir = LibraryBrowserManager.shared.songsDirectory
        isPreparingStep2 = true
        autoSkippedAudioFolder = false
        currentStep = .audioFolder
        
        Task.detached(priority: .userInitiated) {
            let unique: [PlaybackUniqueSong]
            if isLibraryScope {
                unique = (try? PlaybackImporter.shared.fetchAllUniqueSongs(dbURL: dbURL, songsDirURL: songsDirURL)) ?? []
            } else {
                unique = (try? PlaybackImporter.shared.fetchUniqueSongs(dbURL: dbURL, songsDirURL: songsDirURL, forSetlistPKs: pks)) ?? []
            }
            let candidates = PlaybackImporter.shared.loadLibrarySongCandidates(
                cloudSongsDir: cloudSongsDir,
                localSongsDir: localSongsDir
            )
            let preMatches = PlaybackImporter.shared.matchLibrarySongs(
                for: unique,
                candidates: candidates,
                fallbackFolderRoot: nil
            )
            let libMatchCount = preMatches.filter { !$0.song.isClickAndPad && $0.matchedLibrarySong != nil }.count
            let allReadyWithoutFolder = !preMatches.isEmpty && preMatches.allSatisfy { $0.isAudioSatisfied }
            await MainActor.run {
                self.uniqueSongs = unique
                self.libraryCandidates = candidates
                self.preMatchResults = preMatches
                self.preMatchedLibraryCount = libMatchCount
                if isLibraryScope {
                    self.cachedLibrarySongsCount = unique.count
                    self.cachedLibraryReadySongsCount = preMatches.filter { $0.isAudioSatisfied }.count
                }
                self.isPreparingStep2 = false
                if allReadyWithoutFolder {
                    self.songMatches = preMatches
                    self.autoSkippedAudioFolder = true
                    self.isScanningAudio = false
                    self.currentStep = .reviewMatches
                }
            }
        }
    }
    
    private func pickAudioLibraryFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Folder Containing Song Audio Subfolders"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            selectedAudioRootURL = url
        }
    }
    
    private func handleAudioFolderDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url = url else { return }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                DispatchQueue.main.async {
                    self.selectedAudioRootURL = url
                }
            }
        }
        return true
    }
    
    private func advanceFromStep2() {
        currentStep = .reviewMatches
        isScanningAudio = true
        let songsSnapshot = uniqueSongs
        let rootURL = selectedAudioRootURL
        let candidatesSnapshot = libraryCandidates
        
        Task.detached(priority: .userInitiated) {
            let matches = PlaybackImporter.shared.matchLibrarySongs(
                for: songsSnapshot,
                candidates: candidatesSnapshot,
                fallbackFolderRoot: rootURL
            )
            await MainActor.run {
                self.songMatches = matches
                self.isScanningAudio = false
            }
        }
    }
    
    private func pickFolderForSong(at index: Int) {
        let song = songMatches[index].song
        let panel = NSOpenPanel()
        panel.title = "Select Audio Stems Folder for \"\(song.title)\""
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = selectedAudioRootURL
        if panel.runModal() == .OK, let url = panel.url {
            var updated = PlaybackImporter.shared.buildMatchState(for: song, folderURL: url)
            updated.libraryCandidates = songMatches[index].libraryCandidates
            updated.libraryMatchConfidence = songMatches[index].libraryCandidates.isEmpty ? .none : .ambiguous
            songMatches[index] = updated
            expandedSongIds.insert(song.id)
        }
    }
    
    private func startImport() {
        guard let dbURL = dbURL, let songsDirURL = songsDirURL else { return }
        currentStep = .importing
        isImporting = true
        importProgress = 0.0
        importError = nil
        importResult = nil
        
        let isLibraryScope = (scope == .songsToLibrary)
        let saveSongsToLibrary = alsoSaveSongsToLibrary
        let setlistsToImport = chosenSetlists
        let songsToImport = uniqueSongs
        let matchMap = Dictionary(uniqueKeysWithValues: songMatches.map { ($0.song.id, $0) })
        let destSetlistsDir = (saveToCloudLibrary ? LibraryBrowserManager.shared.cloudSetlistsDirectory : nil) ?? LibraryBrowserManager.shared.setlistsDirectory
        let destSongsDir = (saveToCloudLibrary ? LibraryBrowserManager.shared.cloudSongsDirectory : nil) ?? LibraryBrowserManager.shared.songsDirectory
        
        Task.detached(priority: .userInitiated) {
            do {
                let res: PlaybackImportResult
                if isLibraryScope {
                    res = try PlaybackImporter.shared.performSongLibraryImport(
                        dbURL: dbURL,
                        songsDirURL: songsDirURL,
                        uniqueSongs: songsToImport,
                        matchByContentKey: matchMap,
                        destinationSongsDir: destSongsDir
                    ) { prog, status in
                        DispatchQueue.main.async {
                            self.importProgress = prog
                            self.importStatusText = status
                        }
                    }
                } else {
                    res = try PlaybackImporter.shared.performImport(
                        dbURL: dbURL,
                        songsDirURL: songsDirURL,
                        selectedSetlists: setlistsToImport,
                        matchByContentKey: matchMap,
                        destinationDirectory: destSetlistsDir,
                        alsoSaveSongsToLibrary: saveSongsToLibrary,
                        destinationSongsDirectory: destSongsDir
                    ) { prog, status in
                        DispatchQueue.main.async {
                            self.importProgress = prog
                            self.importStatusText = status
                        }
                    }
                }
                await MainActor.run {
                    if isLibraryScope {
                        LibraryBrowserManager.shared.refreshSongs()
                    } else {
                        LibraryBrowserManager.shared.refreshSetlists()
                        if !res.importedSongURLs.isEmpty {
                            LibraryBrowserManager.shared.refreshSongs()
                        }
                    }
                    self.importResult = res
                    self.isImporting = false
                }
            } catch {
                await MainActor.run {
                    self.importError = error.localizedDescription
                    self.isImporting = false
                }
            }
        }
    }

    private func scanForRecoverableArrangements() {
        guard let dbURL = dbURL else { return }
        isScanningRecovery = true
        recoveryError = nil
        recoveryResult = nil
        recoveryCandidates = []
        selectedRecoveryIds = []

        let localDir = LibraryBrowserManager.shared.songsDirectory
        let cloudDir = LibraryBrowserManager.shared.cloudSongsDirectory

        Task.detached(priority: .userInitiated) {
            do {
                let found = try PlaybackImporter.shared.scanRecoverableArrangements(
                    dbURL: dbURL,
                    localSongsDir: localDir,
                    cloudSongsDir: cloudDir
                )
                await MainActor.run {
                    self.recoveryCandidates = found
                    self.selectedRecoveryIds = Set(found.map(\.id))
                    self.isScanningRecovery = false
                }
            } catch {
                await MainActor.run {
                    self.recoveryError = error.localizedDescription
                    self.isScanningRecovery = false
                }
            }
        }
    }

    private func applySelectedRecoveries() {
        let chosen = recoveryCandidates.filter { selectedRecoveryIds.contains($0.id) }
        guard !chosen.isEmpty else { return }

        isApplyingRecovery = true
        recoveryStatusText = "Restoring arrangements..."

        Task.detached(priority: .userInitiated) {
            let result = PlaybackImporter.shared.applyRecoveredArrangements(chosen) { _, status in
                DispatchQueue.main.async {
                    self.recoveryStatusText = status
                }
            }
            await MainActor.run {
                LibraryBrowserManager.shared.refreshSongs()
                engine.syncLibraryArrangementsForCurrentSetlist()
                self.recoveryResult = result
                self.isApplyingRecovery = false
            }
        }
    }
}
