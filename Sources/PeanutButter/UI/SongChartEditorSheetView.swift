import SwiftUI
import AppKit
import PDFKit
import UniformTypeIdentifiers
import JellyChartKit

/// Windowed editor for importing, editing, mapping, and previewing a song's Jelly charts & instrument parts.
public struct SongChartEditorSheetView: View {
    @ObservedObject var engine: MultitrackAudioEngine
    let songId: UUID
    let onSongChanged: ((Song) -> Void)?
    let onDismiss: () -> Void

    private enum EditorTab: String, CaseIterable {
        case editAndMap = "Edit & Map"
        case livePreview = "Live Preview"
    }

    @State private var selectedTab: EditorTab = .editAndMap
    @State private var activeSongId: UUID
    @State private var variants: [SongChartVariant] = []
    @State private var selectedVariantId: UUID? = nil

    @State private var sourceText: String = ""
    @State private var workingChart: SongChart
    @State private var workingPdfData: Data?
    @State private var workingMusicXmlData: Data?
    @State private var workingMusicXmlInfo: MusicXMLImportResult? = nil
    @State private var variantNameText: String = ""
    @State private var variantPartNames: [String] = []
    @State private var cachedPdfPageImages: [NSImage] = []
    @State private var cachedPdfDataHash: Int = 0

    @State private var baseKeyText: String
    @State private var previewTargetKey: String
    @State private var previewCapo: Int = 0
    @State private var previewNotation: ChordNotationMode = .chords
    @State private var statusMessage: String? = nil
    @State private var reparseTask: Task<Void, Never>? = nil
    @State private var autoSaveTask: Task<Void, Never>? = nil
    @State private var isDirty: Bool = false
    @State private var isHydrating: Bool = false
    @State private var lastSavedTargetLabel: String = "Auto-saved"
    @State private var applyBindingToAllMatchingNames: Bool = false
    @State private var showTrackSidebar: Bool = true

    public init(
        engine: MultitrackAudioEngine,
        songId: UUID,
        onSongChanged: ((Song) -> Void)? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.engine = engine
        self.songId = songId
        self.onSongChanged = onSongChanged
        self.onDismiss = onDismiss
        _activeSongId = State(initialValue: songId)

        let song = engine.currentSetlist.songs.first(where: { $0.id == songId }) ?? engine.currentSong
        let initialChart = song.defaultChartVariant?.chart ?? song.chart ?? SongChart(
            title: song.title,
            artist: song.artist,
            baseKey: song.musicalKey,
            sourceFormat: .structured,
            sections: []
        )
        _workingChart = State(initialValue: initialChart)
        _workingPdfData = State(initialValue: song.defaultChartVariant?.pdfData ?? song.chartPdfData)
        _workingMusicXmlData = State(initialValue: song.defaultChartVariant?.musicXmlData)
        _baseKeyText = State(initialValue: initialChart.baseKey.isEmpty ? song.musicalKey : initialChart.baseKey)
        _previewTargetKey = State(initialValue: song.currentTransposedKey)
        _sourceText = State(initialValue: initialChart.sourceFormat == .structured && !initialChart.sections.isEmpty
            ? ChordProSerializer.serialize(initialChart)
            : "")
    }

    private var resolvedSongIndex: Int? {
        engine.currentSetlist.songs.firstIndex(where: { $0.id == activeSongId })
    }

    private var songStillExists: Bool {
        resolvedSongIndex != nil || engine.currentSong.id == activeSongId
    }

    private var targetSong: Song {
        if let idx = resolvedSongIndex {
            return engine.currentSetlist.songs[idx]
        }
        return engine.currentSong
    }

    private var arrangementRefs: [ArrangementSectionRef] {
        targetSong.jellyArrangementSectionRefs()
    }

    private var selectedVariantIndex: Int? {
        guard let id = selectedVariantId else { return nil }
        return variants.firstIndex(where: { $0.id == id })
    }

    private var selectedIsDefault: Bool {
        guard let idx = selectedVariantIndex else { return true }
        return variants[idx].isDefault
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().background(Color(white: 0.20))
            variantStripBar
            Divider().background(Color(white: 0.16))
            toolbarBar
            Divider().background(Color(white: 0.16))

            Picker("", selection: $selectedTab) {
                ForEach(EditorTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider().background(Color(white: 0.16))

            Group {
                switch selectedTab {
                case .editAndMap:
                    editSourceView
                case .livePreview:
                    livePreviewView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let msg = statusMessage {
                Text(msg)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color(red: 0.35, green: 0.85, blue: 0.55))
                    .padding(.vertical, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.10, green: 0.11, blue: 0.13))
        .onAppear {
            if let idx = resolvedSongIndex {
                engine.syncLibraryArrangements(forSongIndex: idx)
            }
            syncFromTargetSong()
        }
        .onChange(of: selectedTab) { newTab in
            if newTab != .editAndMap {
                flushPendingReparse()
            }
        }
        .onDisappear {
            autoSaveTask?.cancel()
            autoSaveTask = nil
            if isDirty || reparseTask != nil {
                flushPendingReparse()
                commitChartToEngine()
            } else {
                reparseTask?.cancel()
                reparseTask = nil
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isDirty ? Color(red: 0.98, green: 0.72, blue: 0.22) : Color(red: 0.35, green: 0.85, blue: 0.55))
                    .frame(width: 7, height: 7)
                Text(isDirty ? "Saving..." : lastSavedTargetLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color(white: 0.65))
            }
            .fixedSize()

            if engine.currentSetlist.songs.count > 1 {
                setlistSongStrip
            } else {
                Spacer()
            }

            Button("Done") { saveAndClose() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(red: 0.13, green: 0.14, blue: 0.16))
    }

    private var setlistSongStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(engine.currentSetlist.songs.enumerated()), id: \.element.id) { idx, song in
                        let isActive = (song.id == activeSongId)
                        let hasChart = songHasChart(song)
                        let keyText = song.currentTransposedKey.trimmingCharacters(in: .whitespacesAndNewlines)

                        Button(action: {
                            switchToSong(song)
                        }) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(hasChart ? Color(red: 0.27, green: 0.79, blue: 0.43) : Color.white.opacity(0.22))
                                    .frame(width: 6, height: 6)

                                Text("\(idx + 1)")
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .foregroundColor(isActive ? Color(red: 0.61, green: 0.76, blue: 0.98) : Color(white: 0.56))

                                Text(song.title)
                                    .font(.system(size: 11.5, weight: isActive ? .semibold : .medium))
                                    .foregroundColor(isActive ? .white : Color(white: 0.70))
                                    .lineLimit(1)
                                    .frame(maxWidth: 155, alignment: .leading)

                                if !keyText.isEmpty && keyText != "—" {
                                    Text(keyText)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(Color(red: 0.27, green: 0.76, blue: 0.98))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color(red: 0.27, green: 0.76, blue: 0.98).opacity(0.14))
                                        .cornerRadius(4)
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(isActive ? Color(red: 0.11, green: 0.45, blue: 0.91).opacity(0.24) : Color.white.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(isActive ? Color(red: 0.18, green: 0.51, blue: 0.97).opacity(0.75) : Color.white.opacity(0.08), lineWidth: 1)
                            )
                            .opacity(isActive ? 1.0 : 0.72)
                        }
                        .buttonStyle(.plain)
                        .id(song.id)
                    }
                }
                .padding(.horizontal, 14)
            }
            .mask(
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 10)
                    Rectangle().fill(Color.black)
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 10)
                }
            )
            .onAppear {
                DispatchQueue.main.async {
                    proxy.scrollTo(activeSongId, anchor: .center)
                }
            }
            .onChange(of: activeSongId) { newId in
                withAnimation(.easeInOut(duration: 0.18)) {
                    proxy.scrollTo(newId, anchor: .center)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func songHasChart(_ song: Song) -> Bool {
        song.chart != nil || !song.chartVariants.isEmpty || song.chartPdfData != nil
    }

    private func switchToSong(_ newSong: Song) {
        guard newSong.id != activeSongId else { return }
        autoSaveTask?.cancel()
        autoSaveTask = nil
        if isDirty || reparseTask != nil {
            flushPendingReparse()
            commitChartToEngine()
        } else {
            reparseTask?.cancel()
            reparseTask = nil
        }
        activeSongId = newSong.id
        selectedVariantId = nil
        statusMessage = nil
        cachedPdfPageImages = []
        cachedPdfDataHash = 0
        isDirty = false
        lastSavedTargetLabel = "Auto-saved"
        if let idx = resolvedSongIndex {
            engine.syncLibraryArrangements(forSongIndex: idx)
        }
        syncFromTargetSong()
        onSongChanged?(targetSong)
    }

    private var variantStripBar: some View {
        VStack(spacing: 6) {
            if variants.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(variants) { variant in
                            let isSelected = (variant.id == selectedVariantId)
                            Button(action: { selectVariant(variant.id) }) {
                                HStack(spacing: 5) {
                                    if variant.isDefault {
                                        Image(systemName: "star.fill")
                                            .font(.system(size: 9))
                                            .foregroundColor(Color(red: 0.98, green: 0.75, blue: 0.28))
                                    }
                                    Text(variant.name)
                                        .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                        .foregroundColor(.white)
                                    Text(formatShortBadge(for: variant.chart.sourceFormat))
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundColor(Color(white: 0.75))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color(white: 0.22))
                                        .cornerRadius(4)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(isSelected ? Color(red: 0.18, green: 0.42, blue: 0.68) : Color(white: 0.16))
                                .cornerRadius(6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            HStack(spacing: 8) {
                Menu("+ Add Chart / Part") {
                    Button("New ChordPro Chart") { addBlankChordProVariant() }
                    Button("New from Track Sections") {
                        addBlankChordProVariant()
                        scaffoldFromTrackSections()
                    }
                    Button("Import ChordPro / TXT...") { addChordProVariantFromFile() }
                    Button("Extract ChordPro from PDF...") {
                        addBlankChordProVariant()
                        importPDFAsChordProDraft()
                    }
                    Button("Import PDF...") { addPDFVariantFromFile() }
                    Button("Import MusicXML / MXL...") { addMusicXMLVariantFromFile() }
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize()

                if !variants.isEmpty {
                    Text("Title:")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)

                    TextField("Chart Title", text: $variantNameText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                        .font(.system(size: 11))
                        .onChange(of: variantNameText) { _ in
                            guard !isHydrating else { return }
                            updateActiveVariantInArray()
                            scheduleAutoSave()
                        }
                }

                Spacer()

                if variants.count > 1 {
                    if !selectedIsDefault {
                        Button("Set Default") { setSelectedAsDefault() }
                            .controlSize(.small)
                    } else {
                        Text("Default")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(Color(red: 0.98, green: 0.75, blue: 0.28))
                    }

                    Button("Delete") { deleteSelectedVariant() }
                        .controlSize(.small)
                        .foregroundColor(Color(red: 0.98, green: 0.45, blue: 0.48))
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 7)
        .background(Color(red: 0.11, green: 0.12, blue: 0.14))
    }

    private func formatShortBadge(for format: ChartSourceFormat) -> String {
        switch format {
        case .structured: return "ChordPro"
        case .pdf: return "PDF"
        case .musicXml: return "MusicXML"
        }
    }

    private var toolbarBar: some View {
        HStack(spacing: 10) {
            if workingChart.sourceFormat == .musicXml {
                Button("Replace MusicXML...") { attachMusicXML(createNewVariant: false) }
            } else {
                Menu("Import...") {
                    Button("Import ChordPro / TXT...") { importFile() }
                    Button("Paste from Clipboard") { pasteFromClipboard() }
                    Divider()
                    Button("Extract ChordPro from PDF...") { importPDFAsChordProDraft() }
                    Button("Attach Raw PDF...") { attachPDF() }
                    Button("Import MusicXML...") { attachMusicXML(createNewVariant: false) }
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize()

                if workingChart.sourceFormat == .structured {
                    Button("Scaffold from Tracks") { scaffoldFromTrackSections() }
                        .controlSize(.small)
                        .help("Generate a ChordPro template pre-labeled with this song's track sections")

                    let unboundCount = unboundNonClickSectionCount
                    if unboundCount > 0 {
                        Button("Auto-Map (\(unboundCount))") { runSmartAutoMap() }
                            .controlSize(.small)
                            .help("Automatically match modifiers (Down/Big), A/B splits, and aliases (Turnaround/Interlude)")
                    }
                }
            }

            if !workingChart.sections.isEmpty || workingPdfData != nil || workingMusicXmlData != nil {
                if workingChart.sourceFormat != .musicXml {
                    Button("Export .jellychart...") { exportJellyChart() }
                }
                Button("Clear") {
                    reparseTask?.cancel()
                    reparseTask = nil
                    autoSaveTask?.cancel()
                    autoSaveTask = nil
                    workingChart = SongChart(
                        id: workingChart.id,
                        title: targetSong.title,
                        artist: targetSong.artist,
                        baseKey: targetSong.musicalKey,
                        sourceFormat: .structured,
                        sections: []
                    )
                    workingPdfData = nil
                    workingMusicXmlData = nil
                    workingMusicXmlInfo = nil
                    variantPartNames = []
                    isHydrating = true
                    sourceText = ""
                    isHydrating = false
                    commitChartToEngine()
                    statusMessage = "Cleared chart"
                }
                .foregroundColor(Color(red: 0.98, green: 0.45, blue: 0.48))
            }
            Spacer()
            HStack(spacing: 6) {
                Text("Base Key:")
                    .font(.system(size: 11))
                    .foregroundColor(Color(white: 0.65))
                    .fixedSize(horizontal: true, vertical: false)
                TextField("Key", text: $baseKeyText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 56)
                    .onChange(of: baseKeyText) { newValue in
                        guard !isHydrating else { return }
                        workingChart.baseKey = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        workingChart.refreshRevisionHash()
                        scheduleAutoSave()
                    }
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var editSourceView: some View {
        VStack(alignment: .leading, spacing: 10) {
            if workingChart.sourceFormat == .musicXml {
                musicXMLOverviewView
            } else if workingChart.sourceFormat == .pdf {
                HStack {
                    Image(systemName: "doc.richtext")
                        .foregroundColor(Color(red: 0.28, green: 0.75, blue: 0.98))
                    Text("PDF Attached: \(workingChart.pdfFilename ?? "chart.pdf") (\(ByteCountFormatter.string(fromByteCount: Int64(workingPdfData?.count ?? 0), countStyle: .file)))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Button("Switch to Text Mode") {
                        workingChart.sourceFormat = .structured
                        workingChart.pdfFilename = nil
                        workingPdfData = nil
                        workingChart.refreshRevisionHash()
                        commitChartToEngine()
                    }
                }
                .padding(10)
                .background(Color(white: 0.16))
                .cornerRadius(8)

                Text("PDF Section Scroll Anchors")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)

                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(workingChart.sections) { sec in
                            pdfAnchorRow(for: sec)
                        }
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("ChordPro or Plain-Text Chords-Over-Lyrics")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(Color(white: 0.72))
                            Spacer()
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    showTrackSidebar.toggle()
                                }
                            } label: {
                                Label(showTrackSidebar ? "Hide Track Sections" : "Track Sections", systemImage: "sidebar.right")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.borderless)
                            .foregroundColor(Color(white: 0.72))
                        }

                        TextEditor(text: $sourceText)
                            .font(.system(size: 12.5, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .background(Color(red: 0.08, green: 0.09, blue: 0.11))
                            .cornerRadius(8)
                            .onChange(of: sourceText) { newValue in
                                guard !isHydrating else { return }
                                isDirty = true
                                reparseTask?.cancel()
                                reparseTask = Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(250))
                                    guard !Task.isCancelled else { return }
                                    reparseTask = nil
                                    reparseSourceText(newValue)
                                    scheduleAutoSave()
                                }
                            }
                    }

                    if showTrackSidebar {
                        trackSectionsSidebar
                            .frame(width: 330)
                    }
                }
            }
        }
        .padding(16)
    }

    private var musicXMLOverviewView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "music.note.list")
                    .font(.system(size: 16))
                    .foregroundColor(Color(red: 0.28, green: 0.75, blue: 0.98))
                VStack(alignment: .leading, spacing: 2) {
                    Text(workingChart.musicXmlFilename ?? "score.musicxml")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(workingMusicXmlData?.count ?? 0), countStyle: .file)) • \(workingMusicXmlInfo?.totalMeasures ?? 0) measures")
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.65))
                }
                Spacer()
                Button("Replace MusicXML File...") {
                    attachMusicXML(createNewVariant: false)
                }
            }
            .padding(12)
            .background(Color(white: 0.16))
            .cornerRadius(8)

            if !variantPartNames.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Detected Score Parts")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Color(white: 0.75))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(variantPartNames, id: \.self) { part in
                                Text(part)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color(white: 0.20))
                                    .cornerRadius(5)
                            }
                        }
                    }
                }
            }

            musicXMLSectionMapView
                .background(Color(red: 0.08, green: 0.09, blue: 0.11))
                .cornerRadius(8)
        }
    }

    private func pdfAnchorRow(for section: ChartSection) -> some View {
        let existing = workingChart.pdfSectionAnchors.first(where: { $0.chartSectionId == section.id })
        let pageIndex = existing?.pageIndex ?? 0
        let normalizedY = existing?.normalizedY ?? 0.0

        return HStack {
            Text(section.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white)
                .frame(width: 140, alignment: .leading)

            Stepper("Page \(pageIndex + 1)", value: Binding(
                get: { pageIndex },
                set: { newPage in upsertPDFAnchor(sectionId: section.id, pageIndex: newPage, normalizedY: normalizedY) }
            ), in: 0...99)
            .font(.system(size: 11))

            Spacer()

            Text("Scroll Y: \(Int(normalizedY * 100))%")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(Color(white: 0.7))
            Slider(value: Binding(
                get: { normalizedY },
                set: { newY in upsertPDFAnchor(sectionId: section.id, pageIndex: pageIndex, normalizedY: newY) }
            ), in: 0...1)
            .frame(width: 140)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(white: 0.14))
        .cornerRadius(6)
    }

    private func upsertPDFAnchor(sectionId: UUID, pageIndex: Int, normalizedY: Double) {
        if let idx = workingChart.pdfSectionAnchors.firstIndex(where: { $0.chartSectionId == sectionId }) {
            workingChart.pdfSectionAnchors[idx].pageIndex = pageIndex
            workingChart.pdfSectionAnchors[idx].normalizedY = normalizedY
        } else {
            workingChart.pdfSectionAnchors.append(PDFSectionAnchor(chartSectionId: sectionId, pageIndex: pageIndex, normalizedY: normalizedY))
        }
        workingChart.refreshRevisionHash()
        scheduleAutoSave()
    }

    private var pdfPreviewPagesView: some View {
        ScrollView {
            VStack(spacing: 14) {
                if cachedPdfPageImages.isEmpty {
                    Text("No PDF pages available to preview.")
                        .font(.system(size: 12))
                        .foregroundColor(Color(white: 0.55))
                        .padding(32)
                } else {
                    ForEach(Array(cachedPdfPageImages.enumerated()), id: \.offset) { pageIndex, image in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Page \(pageIndex + 1)")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(Color(white: 0.55))

                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .background(Color.white)
                                .cornerRadius(4)
                                .shadow(color: .black.opacity(0.35), radius: 6, x: 0, y: 2)
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private var trackSectionsSidebar: some View {
        let resolved = SectionMapper.resolve(arrangementSections: arrangementRefs, chart: workingChart)
        let nonClick = resolved.filter {
            let abbr = SectionAbbreviation.abbreviate($0.arrangementSection.name)
            return abbr != "Co" && abbr != "Cl"
        }
        let matchedCount = nonClick.filter { $0.chartSection != nil }.count
        let unboundCount = nonClick.count - matchedCount

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Track Sections (\(matchedCount)/\(nonClick.count))")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(Color(white: 0.85))
                Spacer()
                if unboundCount > 0 {
                    Button("Auto-Map") { runSmartAutoMap() }
                        .font(.system(size: 10.5, weight: .semibold))
                        .controlSize(.mini)
                }
                if !workingChart.sectionBindings.isEmpty {
                    Button("Reset") {
                        workingChart.sectionBindings.removeAll()
                        workingChart.refreshRevisionHash()
                        commitChartToEngine()
                        statusMessage = "Cleared manual section bindings"
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .controlSize(.mini)
                    .foregroundColor(Color(red: 0.98, green: 0.45, blue: 0.48))
                }
            }

            Toggle("Bind all matching names", isOn: $applyBindingToAllMatchingNames)
                .toggleStyle(.checkbox)
                .font(.system(size: 11))
                .foregroundColor(Color(white: 0.75))

            if nonClick.isEmpty {
                Text("No track sections detected.")
                    .font(.system(size: 11))
                    .foregroundColor(Color(white: 0.5))
                    .padding(.vertical, 12)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(nonClick) { item in
                            trackSidebarSectionCard(for: item)
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(Color(red: 0.08, green: 0.09, blue: 0.11))
        .cornerRadius(8)
    }

    @ViewBuilder
    private func trackSidebarSectionCard(for item: ResolvedChartSection) -> some View {
        let isMatched = item.chartSection != nil
        let binding = existingBinding(for: item.arrangementSection)
        let fullChartSection = item.chartSection.flatMap { cs in
            workingChart.sections.first(where: { $0.id == cs.id })
        }
        let nonEmptyLineCount = fullChartSection?.lines.filter { $0.kind != .empty }.count ?? 0

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(isMatched ? Color(red: 0.35, green: 0.85, blue: 0.55) : Color(red: 0.98, green: 0.72, blue: 0.22))
                    .frame(width: 7, height: 7)

                Text(item.arrangementSection.name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                Text(item.matchReason.rawValue)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(isMatched ? Color(red: 0.28, green: 0.75, blue: 0.98) : Color(white: 0.5))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(white: 0.18))
                    .cornerRadius(4)

                if item.isSliced, let sliceLabel = item.sliceLabel {
                    Text(sliceLabel)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Color(red: 0.98, green: 0.78, blue: 0.25))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color(red: 0.98, green: 0.78, blue: 0.25).opacity(0.15))
                        .cornerRadius(4)
                }

                Spacer()

                if !isMatched {
                    Button("+ Add") {
                        insertMissingTrackSection(item.arrangementSection)
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .controlSize(.mini)
                    .help("Insert {c: \(item.arrangementSection.name)} into the ChordPro chart")
                }
            }

            HStack(spacing: 6) {
                Picker("", selection: Binding<UUID?>(
                    get: {
                        binding?.chartSectionId
                    },
                    set: { newChartId in
                        let count = ChartWorkflowAssistant.applyBinding(
                            to: &workingChart,
                            arrangementSections: arrangementRefs,
                            targetSection: item.arrangementSection,
                            chartSectionId: newChartId,
                            applyToAllSameName: applyBindingToAllMatchingNames,
                            allSongSections: allSectionsForTargetSong
                        )
                        commitChartToEngine()
                        if applyBindingToAllMatchingNames && count > 1 {
                            statusMessage = "Applied binding to \(count) '\(item.arrangementSection.name)' sections across arrangements"
                        }
                    }
                )) {
                    Text("Auto (\(item.chartSection?.name ?? "None"))").tag(UUID?.none)
                    ForEach(workingChart.sections) { cSec in
                        Text(cSec.name).tag(Optional(cSec.id))
                    }
                }
                .labelsHidden()
                .controlSize(.small)

                if let fullCS = fullChartSection, nonEmptyLineCount > 1 {
                    sectionMapLineMenu(
                        arrangementSection: item.arrangementSection,
                        fullChartSection: fullCS,
                        existingBinding: binding,
                        nonEmptyLineCount: nonEmptyLineCount
                    )
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(Color(white: 0.14))
        .cornerRadius(7)
    }

    private var allSectionsForTargetSong: [SongSection] {
        targetSong.sections + targetSong.defaultSections + targetSong.savedArrangements.flatMap(\.sections)
    }

    private func normalizedSectionKey(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private func existingBinding(for arrangementSection: ArrangementSectionRef) -> SectionBinding? {
        if let byId = workingChart.sectionBindings.first(where: { $0.arrangementSectionId == arrangementSection.id }) {
            return byId
        }
        let targetNorm = normalizedSectionKey(arrangementSection.name)
        return workingChart.sectionBindings.first(where: {
            $0.arrangementSectionId == nil && normalizedSectionKey($0.arrangementSectionName) == targetNorm
        })
    }

    @ViewBuilder
    private func sectionMapLineMenu(
        arrangementSection: ArrangementSectionRef,
        fullChartSection: ChartSection,
        existingBinding: SectionBinding?,
        nonEmptyLineCount: Int
    ) -> some View {
        let hasLineOverride = existingBinding?.startLineIndex != nil || existingBinding?.endLineIndex != nil
        let effStart = max(0, min(nonEmptyLineCount - 1, existingBinding?.startLineIndex ?? 0))
        let effEnd = max(effStart, min(nonEmptyLineCount - 1, existingBinding?.endLineIndex ?? (nonEmptyLineCount - 1)))
        let linesLabel: String = {
            guard hasLineOverride else { return "Lines: Auto" }
            return effStart == effEnd ? "Line \(effStart + 1)" : "Lines \(effStart + 1)–\(effEnd + 1)"
        }()

        Menu {
            Button("Auto (Full / Trim)") {
                updateBindingLineRange(
                    arrangementSection: arrangementSection,
                    chartSectionId: fullChartSection.id,
                    startLineIndex: nil,
                    endLineIndex: nil
                )
            }

            Divider()

            let mid = nonEmptyLineCount / 2
            Button("First Half (1–\(mid))") {
                updateBindingLineRange(
                    arrangementSection: arrangementSection,
                    chartSectionId: fullChartSection.id,
                    startLineIndex: 0,
                    endLineIndex: max(0, mid - 1)
                )
            }
            Button("Second Half (\(mid + 1)–\(nonEmptyLineCount))") {
                updateBindingLineRange(
                    arrangementSection: arrangementSection,
                    chartSectionId: fullChartSection.id,
                    startLineIndex: min(nonEmptyLineCount - 1, mid),
                    endLineIndex: nonEmptyLineCount - 1
                )
            }

            Divider()

            Menu("Start Line (\(effStart + 1))") {
                ForEach(0..<nonEmptyLineCount, id: \.self) { idx in
                    Button("Line \(idx + 1)") {
                        let clampedEnd = max(idx, effEnd)
                        updateBindingLineRange(
                            arrangementSection: arrangementSection,
                            chartSectionId: fullChartSection.id,
                            startLineIndex: idx,
                            endLineIndex: clampedEnd
                        )
                    }
                }
            }

            Menu("End Line (\(effEnd + 1))") {
                ForEach(0..<nonEmptyLineCount, id: \.self) { idx in
                    Button("Line \(idx + 1)") {
                        let clampedStart = min(effStart, idx)
                        updateBindingLineRange(
                            arrangementSection: arrangementSection,
                            chartSectionId: fullChartSection.id,
                            startLineIndex: clampedStart,
                            endLineIndex: idx
                        )
                    }
                }
            }
        } label: {
            Text(linesLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(hasLineOverride ? Color(red: 0.98, green: 0.78, blue: 0.25) : Color(white: 0.75))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(white: 0.20))
                .cornerRadius(5)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func updateBindingLineRange(
        arrangementSection: ArrangementSectionRef,
        chartSectionId: UUID,
        startLineIndex: Int?,
        endLineIndex: Int?
    ) {
        let targetNorm = normalizedSectionKey(arrangementSection.name)
        if let idx = workingChart.sectionBindings.firstIndex(where: { $0.arrangementSectionId == arrangementSection.id }) {
            workingChart.sectionBindings[idx].startLineIndex = startLineIndex
            workingChart.sectionBindings[idx].endLineIndex = endLineIndex
        } else if let idx = workingChart.sectionBindings.firstIndex(where: {
            $0.arrangementSectionId == nil && normalizedSectionKey($0.arrangementSectionName) == targetNorm
        }) {
            workingChart.sectionBindings[idx].startLineIndex = startLineIndex
            workingChart.sectionBindings[idx].endLineIndex = endLineIndex
        } else if startLineIndex != nil || endLineIndex != nil {
            workingChart.sectionBindings.append(SectionBinding(
                arrangementSectionId: arrangementSection.id,
                arrangementSectionName: arrangementSection.name,
                chartSectionId: chartSectionId,
                startLineIndex: startLineIndex,
                endLineIndex: endLineIndex
            ))
        }
        workingChart.refreshRevisionHash()
        commitChartToEngine()
    }

    private var musicXMLSectionMapView: some View {
        let sections = targetSong.sections
        let totalMeasures = workingMusicXmlInfo?.totalMeasures ?? 0

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("Fill from Song Measures") {
                    workingChart.musicXmlSectionAnchors = MusicXMLImporter.anchorsFromSongMeasures(
                        arrangementSections: sections,
                        totalMeasures: totalMeasures
                    )
                    workingChart.refreshRevisionHash()
                    commitChartToEngine()
                    statusMessage = "Filled measure ranges from song sections"
                }
                .controlSize(.small)

                if let marks = workingMusicXmlInfo?.rehearsalMarks, !marks.isEmpty {
                    Button("Auto-Detect from Rehearsal Marks") {
                        let suggested = MusicXMLImporter.suggestedSectionAnchors(
                            rehearsalMarks: marks,
                            totalMeasures: totalMeasures,
                            arrangementSections: sections
                        )
                        if suggested.isEmpty {
                            statusMessage = "No matching rehearsal marks found"
                        } else {
                            workingChart.musicXmlSectionAnchors = suggested
                            workingChart.refreshRevisionHash()
                            commitChartToEngine()
                            statusMessage = "Mapped \(suggested.count) section(s) from rehearsal marks"
                        }
                    }
                    .controlSize(.small)
                }

                Spacer()

                if totalMeasures > 0 {
                    Text("\(totalMeasures) measures in score")
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.6))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Divider().background(Color(white: 0.16))

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(sections) { sec in
                        let anchor = existingMusicXmlAnchor(for: sec)
                        let startVal = anchor?.startMeasure ?? max(1, sec.startMeasure)
                        let endVal = anchor?.endMeasure ?? max(startVal, startVal + max(1, sec.measureCount) - 1)

                        HStack(spacing: 10) {
                            Text(sec.name)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 170, alignment: .leading)

                            Spacer()

                            HStack(spacing: 4) {
                                Text("Start:")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(white: 0.65))
                                TextField("1", value: Binding(
                                    get: { startVal },
                                    set: { newStart in
                                        let clampedStart = max(1, newStart)
                                        upsertMusicXmlAnchor(for: sec, startMeasure: clampedStart, endMeasure: max(clampedStart, endVal))
                                    }
                                ), format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 56)
                            }

                            HStack(spacing: 4) {
                                Text("End:")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(white: 0.65))
                                TextField("8", value: Binding(
                                    get: { endVal },
                                    set: { newEnd in
                                        upsertMusicXmlAnchor(for: sec, startMeasure: startVal, endMeasure: max(startVal, newEnd))
                                    }
                                ), format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 56)
                            }

                            if anchor != nil {
                                Button("Clear") {
                                    workingChart.musicXmlSectionAnchors.removeAll { $0.arrangementSectionId == sec.id || $0.arrangementSectionName == sec.name }
                                    workingChart.refreshRevisionHash()
                                    scheduleAutoSave()
                                }
                                .font(.system(size: 10.5))
                                .foregroundColor(Color(white: 0.6))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(white: 0.14))
                        .cornerRadius(8)
                    }
                }
                .padding(16)
            }
        }
    }

    private func existingMusicXmlAnchor(for section: SongSection) -> MusicXmlSectionAnchor? {
        workingChart.musicXmlSectionAnchors.first(where: { $0.arrangementSectionId == section.id })
            ?? workingChart.musicXmlSectionAnchors.first(where: { $0.arrangementSectionName.caseInsensitiveCompare(section.name) == .orderedSame })
    }

    private func upsertMusicXmlAnchor(for section: SongSection, startMeasure: Int, endMeasure: Int) {
        let newAnchor = MusicXmlSectionAnchor(
            arrangementSectionId: section.id,
            arrangementSectionName: section.name,
            startMeasure: startMeasure,
            endMeasure: endMeasure
        )
        if let idx = workingChart.musicXmlSectionAnchors.firstIndex(where: { $0.arrangementSectionId == section.id }) {
            workingChart.musicXmlSectionAnchors[idx] = newAnchor
        } else {
            workingChart.musicXmlSectionAnchors.append(newAnchor)
        }
        workingChart.refreshRevisionHash()
        scheduleAutoSave()
    }

    private var livePreviewView: some View {
        if workingChart.sourceFormat == .pdf {
            return AnyView(pdfPreviewPagesView)
        }
        if workingChart.sourceFormat == .musicXml {
            return AnyView(ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("MusicXML Section Measure Summary")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                    if workingChart.musicXmlSectionAnchors.isEmpty {
                        Text("No measure anchors assigned yet. Open the Edit & Map tab to map arrangement sections to measure numbers.")
                            .font(.system(size: 12))
                            .foregroundColor(Color(white: 0.6))
                    } else {
                        ForEach(workingChart.musicXmlSectionAnchors, id: \.arrangementSectionName) { anchor in
                            HStack {
                                Text(anchor.arrangementSectionName)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundColor(.white)
                                Spacer()
                                Text("Measures \(anchor.startMeasure)\(anchor.endMeasure.map { " - \($0)" } ?? "")")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundColor(Color(red: 0.28, green: 0.75, blue: 0.98))
                            }
                            .padding(10)
                            .background(Color(white: 0.14))
                            .cornerRadius(6)
                        }
                    }
                }
                .padding(16)
            })
        }

        let fromKey = MusicalKey(parsing: baseKeyText) ?? MusicalKey(root: .c)
        let toKey = MusicalKey(parsing: previewTargetKey) ?? fromKey
        let resolved = SectionMapper.resolve(arrangementSections: arrangementRefs, chart: workingChart)
        let grouped = SectionMapper.groupConsecutive(resolved)

        return AnyView(VStack(spacing: 0) {
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    Text("Key:")
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.65))
                    Picker("", selection: $previewTargetKey) {
                        ForEach(MusicalKeyHelper.chromaticKeys, id: \.self) { k in
                            Text(k).tag(k)
                        }
                    }
                    .frame(width: 72)
                }

                Stepper("Capo \(previewCapo)", value: $previewCapo, in: 0...7)
                    .font(.system(size: 11.5))

                Picker("", selection: $previewNotation) {
                    Text("Chords").tag(ChordNotationMode.chords)
                    Text("Nashville").tag(ChordNotationMode.nashvilleNumbers)
                }
                .pickerStyle(.segmented)
                .frame(width: 180)

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Divider().background(Color(white: 0.16))

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(grouped) { group in
                        let accent = Color.fromHex(group.primaryArrangementSection.colorHex) ?? JellyPreviewPalette.defaultAccent

                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 8) {
                                Text(group.primaryArrangementSection.name.uppercased())
                                    .font(.system(size: 12, weight: .black))
                                    .tracking(0.6)
                                    .foregroundColor(accent)

                                if let sliceLabel = group.sliceLabel {
                                    Text(sliceLabel)
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundColor(JellyPreviewPalette.sliceAmber)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(JellyPreviewPalette.sliceAmber.opacity(0.16))
                                        .cornerRadius(4)
                                }

                                if group.spanCount > 1 {
                                    Text("×\(group.spanCount)")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(.white.opacity(0.85))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.white.opacity(0.12))
                                        .cornerRadius(4)
                                }

                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(JellyPreviewPalette.cardHeader)

                            Rectangle()
                                .fill(JellyPreviewPalette.cardBorder)
                                .frame(height: 1)

                            VStack(alignment: .leading, spacing: 4) {
                                if let sec = group.chartSection {
                                    ForEach(sec.lines) { line in
                                        JellyWrappingChordLineView(
                                            line: line,
                                            fromKey: fromKey,
                                            toKey: toKey,
                                            capo: previewCapo,
                                            notation: previewNotation
                                        )
                                    }
                                } else {
                                    Text("No chart section mapped")
                                        .font(.system(size: 12))
                                        .italic()
                                        .foregroundColor(Color(white: 0.45))
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                        }
                        .background(JellyPreviewPalette.cardBody)
                        .cornerRadius(8)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(JellyPreviewPalette.cardBorder, lineWidth: 1)
                        )
                    }
                }
                .padding(16)
            }
            .background(JellyPreviewPalette.stageBackground)
        })
    }

    // MARK: - Variant Management

    private func syncFromTargetSong() {
        reparseTask?.cancel()
        reparseTask = nil
        autoSaveTask?.cancel()
        autoSaveTask = nil
        isHydrating = true

        let song = targetSong
        var resolved = song.resolvedChartVariants
        if resolved.isEmpty {
            let blank = SongChart(
                title: song.title,
                artist: song.artist,
                baseKey: song.musicalKey,
                sourceFormat: .structured,
                sections: []
            )
            resolved = [
                SongChartVariant(
                    id: blank.id,
                    name: "Chord Chart",
                    instrumentRole: .chordChart,
                    chart: blank,
                    pdfData: nil,
                    musicXmlData: nil,
                    partNames: [],
                    isDefault: true
                )
            ]
        }
        variants = resolved
        let initialVariant = resolved.first(where: { $0.isDefault }) ?? resolved[0]
        selectedVariantId = initialVariant.id
        hydrateWorkingState(from: initialVariant, fallbackKey: song.musicalKey)
        previewTargetKey = song.currentTransposedKey
        isDirty = false

        DispatchQueue.main.async {
            isHydrating = false
        }
    }

    private func hydrateWorkingState(from variant: SongChartVariant, fallbackKey: String) {
        workingChart = variant.chart
        workingPdfData = variant.pdfData
        workingMusicXmlData = variant.musicXmlData
        variantNameText = variant.name
        variantPartNames = variant.partNames
        baseKeyText = variant.chart.baseKey.isEmpty ? fallbackKey : variant.chart.baseKey
        sourceText = (variant.chart.sourceFormat == .structured && !variant.chart.sections.isEmpty)
            ? ChordProSerializer.serialize(variant.chart)
            : ""
        if variant.chart.sourceFormat == .musicXml, let xmlData = variant.musicXmlData {
            workingMusicXmlInfo = try? MusicXMLImporter.inspect(
                xmlData: xmlData,
                filename: variant.chart.musicXmlFilename ?? "score.musicxml"
            )
            if variantPartNames.isEmpty, let info = workingMusicXmlInfo {
                variantPartNames = info.partNames
            }
        } else {
            workingMusicXmlInfo = nil
        }
        refreshPdfPageImagesIfNeeded()
    }

    private func selectVariant(_ id: UUID) {
        guard id != selectedVariantId,
              let next = variants.first(where: { $0.id == id }) else { return }
        flushPendingReparse()
        updateActiveVariantInArray()
        isHydrating = true
        selectedVariantId = id
        hydrateWorkingState(from: next, fallbackKey: targetSong.musicalKey)
        DispatchQueue.main.async {
            isHydrating = false
        }
    }

    private func updateActiveVariantInArray() {
        guard let idx = selectedVariantIndex else { return }
        var finalized = workingChart
        finalized.baseKey = baseKeyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? targetSong.musicalKey : baseKeyText
        finalized.refreshRevisionHash()

        let trimmedName = variantNameText.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultName: String
        switch finalized.sourceFormat {
        case .musicXml: defaultName = "Sheet Music"
        case .pdf: defaultName = "PDF Chart"
        case .structured: defaultName = "Chord Chart"
        }
        let resolvedName = trimmedName.isEmpty ? defaultName : trimmedName
        variants[idx].name = resolvedName
        variants[idx].instrumentRole = Self.inferRole(
            from: variantPartNames,
            title: resolvedName,
            sourceFormat: finalized.sourceFormat
        )
        variants[idx].chart = finalized
        variants[idx].pdfData = (finalized.sourceFormat == .pdf) ? workingPdfData : nil
        variants[idx].musicXmlData = (finalized.sourceFormat == .musicXml) ? workingMusicXmlData : nil
        variants[idx].partNames = variantPartNames
    }

    private func setSelectedAsDefault() {
        guard let selectedId = selectedVariantId else { return }
        updateActiveVariantInArray()
        for idx in variants.indices {
            variants[idx].isDefault = (variants[idx].id == selectedId)
        }
        commitChartToEngine()
        statusMessage = "Set as default chart"
    }

    private func deleteSelectedVariant() {
        guard variants.count > 1, let idx = selectedVariantIndex else { return }
        let wasDefault = variants[idx].isDefault
        variants.remove(at: idx)
        if wasDefault && !variants.isEmpty {
            variants[0].isDefault = true
        }
        isHydrating = true
        let next = variants.first(where: { $0.isDefault }) ?? variants[0]
        selectedVariantId = next.id
        hydrateWorkingState(from: next, fallbackKey: targetSong.musicalKey)
        isHydrating = false
        commitChartToEngine()
        statusMessage = "Removed chart part"
    }

    private func addBlankChordProVariant() {
        flushPendingReparse()
        updateActiveVariantInArray()
        let newChart = SongChart(
            title: targetSong.title,
            artist: targetSong.artist,
            baseKey: targetSong.musicalKey,
            sourceFormat: .structured,
            sections: []
        )
        let newVariant = SongChartVariant(
            id: newChart.id,
            name: "Part \(variants.count + 1)",
            instrumentRole: .other,
            chart: newChart,
            isDefault: variants.isEmpty
        )
        variants.append(newVariant)
        isHydrating = true
        selectedVariantId = newVariant.id
        hydrateWorkingState(from: newVariant, fallbackKey: targetSong.musicalKey)
        isHydrating = false
        commitChartToEngine()
    }

    private func addChordProVariantFromFile() {
        addBlankChordProVariant()
        importFile()
    }

    private func addPDFVariantFromFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        flushPendingReparse()
        updateActiveVariantInArray()
        do {
            let data = try Data(contentsOf: url)
            let newId = UUID()
            let baseName = url.deletingPathExtension().lastPathComponent
            let sections = targetSong.sections.map { ChartSection(name: $0.name, abbreviation: $0.displayAbbreviation) }
            let songKey = targetSong.musicalKey
            let newChart = SongChart(
                id: newId,
                title: targetSong.title,
                artist: targetSong.artist,
                baseKey: songKey,
                sourceFormat: .pdf,
                sections: sections,
                pdfFilename: url.lastPathComponent
            )
            let resolvedTitle = baseName.isEmpty ? "PDF Chart" : baseName
            let inferredRole = Self.inferRole(from: [], title: resolvedTitle, sourceFormat: .pdf)
            let newVariant = SongChartVariant(
                id: newId,
                name: resolvedTitle,
                instrumentRole: inferredRole,
                chart: newChart,
                pdfData: data,
                isDefault: variants.isEmpty
            )
            variants.append(newVariant)
            isHydrating = true
            selectedVariantId = newVariant.id
            hydrateWorkingState(from: newVariant, fallbackKey: targetSong.musicalKey)
            isHydrating = false
            commitChartToEngine()
            statusMessage = "Added PDF part \(url.lastPathComponent)"
        } catch {
            statusMessage = "PDF import failed: \(error.localizedDescription)"
        }
    }

    private func addMusicXMLVariantFromFile() {
        attachMusicXML(createNewVariant: true)
    }

    // MARK: - Reparse, Import & Save

    private func flushPendingReparse() {
        guard reparseTask != nil else { return }
        reparseTask?.cancel()
        reparseTask = nil
        if workingChart.sourceFormat == .structured {
            reparseSourceText(sourceText)
        }
    }

    private func reparseSourceText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if workingChart.sourceFormat == .structured {
                workingChart.sections = []
                workingChart.refreshRevisionHash()
            }
            return
        }
        let isChordPro = trimmed.contains("{") || trimmed.range(of: #"\[[A-G][#b♯♭]?[^\]]*\]"#, options: .regularExpression) != nil
        let parseInput = isChordPro
            ? ChartWorkflowAssistant.normalizePlainTextSectionHeaders(
                in: text,
                trackSectionNames: targetSong.sections.map(\.name)
            )
            : text
        var parsed = isChordPro
            ? ChordProParser.parse(parseInput, defaultTitle: targetSong.title, defaultKey: baseKeyText)
            : PlainTextChartParser.parse(parseInput, defaultTitle: targetSong.title, defaultKey: baseKeyText)

        var existingByKey: [String: [UUID]] = [:]
        for sec in workingChart.sections {
            let key = sec.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            existingByKey[key, default: []].append(sec.id)
        }
        var seenCountByKey: [String: Int] = [:]
        parsed.sections = parsed.sections.map { sec in
            let key = sec.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let occ = seenCountByKey[key, default: 0]
            seenCountByKey[key] = occ + 1
            if let ids = existingByKey[key], occ < ids.count {
                return ChartSection(id: ids[occ], name: sec.name, abbreviation: sec.abbreviation, lines: sec.lines)
            }
            return sec
        }

        parsed.sectionBindings = workingChart.sectionBindings
        parsed.refreshRevisionHash()
        workingChart = parsed
        if !parsed.baseKey.isEmpty {
            baseKeyText = parsed.baseKey
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        var allowed: [UTType] = [.plainText, .json]
        for ext in ["cho", "chopro", "chordpro", "crd", "pro", "txt", "jellychart"] {
            if let t = UTType(filenameExtension: ext) {
                allowed.append(t)
            }
        }
        panel.allowedContentTypes = allowed
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if url.pathExtension.lowercased() == "jellychart" {
                let data = try Data(contentsOf: url)
                let decoded = try JSONDecoder().decode(SongChart.self, from: data)
                isHydrating = true
                workingChart = decoded
                baseKeyText = decoded.baseKey
                sourceText = decoded.sourceFormat == .structured ? ChordProSerializer.serialize(decoded) : ""
                isHydrating = false
            } else {
                let text = try String(contentsOf: url, encoding: .utf8)
                isHydrating = true
                sourceText = text
                isHydrating = false
                reparseSourceText(text)
            }
            let autoMapped = applySmartAutoMapInternal()
            commitChartToEngine()
            statusMessage = autoMapped > 0
                ? "Imported \(url.lastPathComponent) (auto-mapped \(autoMapped) section\(autoMapped == 1 ? "" : "s"))"
                : "Imported \(url.lastPathComponent)"
        } catch {
            statusMessage = "Import failed: \(error.localizedDescription)"
        }
    }

    private func pasteFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            statusMessage = "Clipboard is empty"
            return
        }
        workingChart.sourceFormat = .structured
        workingPdfData = nil
        workingMusicXmlData = nil
        workingMusicXmlInfo = nil
        isHydrating = true
        sourceText = text
        isHydrating = false
        reparseSourceText(text)
        let autoMapped = applySmartAutoMapInternal()
        commitChartToEngine()
        statusMessage = autoMapped > 0
            ? "Pasted chart (auto-mapped \(autoMapped) section\(autoMapped == 1 ? "" : "s"))"
            : "Pasted chart from clipboard"
    }

    private var unboundNonClickSectionCount: Int {
        let resolved = SectionMapper.resolve(arrangementSections: arrangementRefs, chart: workingChart)
        return resolved.filter { item in
            guard item.chartSection == nil else { return false }
            let abbr = SectionAbbreviation.abbreviate(item.arrangementSection.name)
            return abbr != "Co" && abbr != "Cl"
        }.count
    }

    @discardableResult
    private func applySmartAutoMapInternal() -> Int {
        let suggestions = ChartWorkflowAssistant.smartAutoBindings(
            arrangementSections: arrangementRefs,
            chart: workingChart
        )
        guard !suggestions.isEmpty else { return 0 }
        workingChart.sectionBindings.append(contentsOf: suggestions)
        workingChart.refreshRevisionHash()
        return suggestions.count
    }

    private func runSmartAutoMap() {
        flushPendingReparse()
        let added = applySmartAutoMapInternal()
        if added > 0 {
            commitChartToEngine()
            statusMessage = "Auto-mapped \(added) section\(added == 1 ? "" : "s")"
        } else {
            statusMessage = "No additional section matches found"
        }
    }

    private func scaffoldFromTrackSections() {
        reparseTask?.cancel()
        reparseTask = nil
        let scaffold = ChartWorkflowAssistant.scaffoldChordPro(for: targetSong)
        workingChart.sourceFormat = .structured
        workingPdfData = nil
        workingMusicXmlData = nil
        workingMusicXmlInfo = nil
        isHydrating = true
        sourceText = scaffold
        isHydrating = false
        reparseSourceText(scaffold)
        commitChartToEngine()
        statusMessage = "Scaffolded \(workingChart.sections.count) section\(workingChart.sections.count == 1 ? "" : "s") from track map"
    }

    private func insertMissingTrackSection(_ section: ArrangementSectionRef) {
        flushPendingReparse()
        let matchingSongSection = targetSong.sections.first(where: { $0.id == section.id })
        let bars = matchingSongSection.flatMap { ChartWorkflowAssistant.estimatedBarCount(for: $0, song: targetSong) }
        let updated = ChartWorkflowAssistant.appendMissingSection(
            named: section.name,
            barCount: bars,
            to: sourceText
        )
        isHydrating = true
        sourceText = updated
        isHydrating = false
        reparseSourceText(updated)
        commitChartToEngine()
        statusMessage = "Added {c: \(section.name)} to chart"
    }

    private func importPDFAsChordProDraft() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard let result = ChartWorkflowAssistant.extractChordProDraft(fromPDFData: data, song: targetSong) else {
                statusMessage = "No selectable text found in PDF (scanned image). Use Attach Raw PDF or Scaffold from Tracks."
                return
            }
            reparseTask?.cancel()
            reparseTask = nil
            workingChart.sourceFormat = .structured
            workingPdfData = nil
            workingMusicXmlData = nil
            workingMusicXmlInfo = nil
            isHydrating = true
            sourceText = result.chordPro
            isHydrating = false
            reparseSourceText(result.chordPro)
            let autoMapped = applySmartAutoMapInternal()
            commitChartToEngine()
            statusMessage = "Extracted ChordPro draft (\(result.detectedSectionCount) sections, \(autoMapped) auto-mapped) from \(url.lastPathComponent)"
        } catch {
            statusMessage = "PDF extraction failed: \(error.localizedDescription)"
        }
    }

    private func attachPDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            workingPdfData = data
            workingMusicXmlData = nil
            workingMusicXmlInfo = nil
            var sections = workingChart.sections
            if sections.isEmpty {
                sections = targetSong.sections.map { ChartSection(name: $0.name, abbreviation: $0.displayAbbreviation) }
            }
            workingChart = SongChart(
                id: workingChart.id,
                title: targetSong.title,
                artist: targetSong.artist,
                baseKey: baseKeyText,
                sourceFormat: .pdf,
                sections: sections,
                sectionBindings: workingChart.sectionBindings,
                pdfFilename: url.lastPathComponent,
                pdfSectionAnchors: workingChart.pdfSectionAnchors
            )
            refreshPdfPageImagesIfNeeded()
            commitChartToEngine()
            statusMessage = "Attached PDF \(url.lastPathComponent)"
        } catch {
            statusMessage = "PDF attach failed: \(error.localizedDescription)"
        }
    }

    private func refreshPdfPageImagesIfNeeded() {
        guard workingChart.sourceFormat == .pdf, let pdfData = workingPdfData else {
            cachedPdfPageImages = []
            cachedPdfDataHash = 0
            return
        }
        let hash = pdfData.hashValue
        guard hash != cachedPdfDataHash || cachedPdfPageImages.isEmpty else { return }
        cachedPdfDataHash = hash

        guard let document = PDFDocument(data: pdfData) else {
            cachedPdfPageImages = []
            return
        }

        var images: [NSImage] = []
        images.reserveCapacity(document.pageCount)
        let targetWidth: CGFloat = 960
        for idx in 0..<document.pageCount {
            guard let page = document.page(at: idx) else { continue }
            let cropBox = page.bounds(for: .cropBox)
            let aspect = cropBox.width > 0 ? (cropBox.height / cropBox.width) : (11.0 / 8.5)
            let size = NSSize(width: targetWidth, height: max(100, targetWidth * aspect))
            images.append(page.thumbnail(of: size, for: .cropBox))
        }
        cachedPdfPageImages = images
    }

    private func attachMusicXML(createNewVariant: Bool) {
        let panel = NSOpenPanel()
        var allowed: [UTType] = [.xml]
        if let mxl = UTType(filenameExtension: "mxl") { allowed.append(mxl) }
        if let musicxml = UTType(filenameExtension: "musicxml") { allowed.append(musicxml) }
        panel.allowedContentTypes = allowed
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let result = try MusicXMLImporter.importFile(at: url)
            if createNewVariant {
                flushPendingReparse()
                updateActiveVariantInArray()
            }

            let existingAnchors = createNewVariant ? [] : workingChart.musicXmlSectionAnchors
            let anchors: [MusicXmlSectionAnchor] = existingAnchors.isEmpty
                ? MusicXMLImporter.suggestedSectionAnchors(
                    rehearsalMarks: result.rehearsalMarks,
                    totalMeasures: result.totalMeasures,
                    arrangementSections: targetSong.sections
                )
                : existingAnchors

            let resolvedBaseKey = result.detectedBaseKey ?? (baseKeyText.isEmpty ? targetSong.musicalKey : baseKeyText)
            let newChartId = createNewVariant ? UUID() : workingChart.id
            let newChart = SongChart(
                id: newChartId,
                title: targetSong.title,
                artist: targetSong.artist,
                baseKey: resolvedBaseKey,
                sourceFormat: .musicXml,
                sections: targetSong.sections.map { ChartSection(name: $0.name, abbreviation: $0.displayAbbreviation) },
                musicXmlFilename: result.filename,
                musicXmlSectionAnchors: anchors
            )

            if createNewVariant {
                let baseName = url.deletingPathExtension().lastPathComponent
                let inferredRole = Self.inferRole(from: result.partNames, title: baseName, sourceFormat: .musicXml)
                let newVariant = SongChartVariant(
                    id: newChartId,
                    name: baseName.isEmpty ? "Sheet Music" : baseName,
                    instrumentRole: inferredRole,
                    chart: newChart,
                    pdfData: nil,
                    musicXmlData: result.xmlData,
                    partNames: result.partNames,
                    isDefault: variants.isEmpty
                )
                variants.append(newVariant)
                isHydrating = true
                selectedVariantId = newVariant.id
                hydrateWorkingState(from: newVariant, fallbackKey: targetSong.musicalKey)
                isHydrating = false
            } else {
                isHydrating = true
                workingChart = newChart
                workingPdfData = nil
                workingMusicXmlData = result.xmlData
                workingMusicXmlInfo = result
                variantPartNames = result.partNames
                baseKeyText = resolvedBaseKey
                sourceText = ""
                isHydrating = false
            }

            commitChartToEngine()
            statusMessage = "Imported MusicXML \(result.filename)"
        } catch {
            statusMessage = "MusicXML import failed: \(error.localizedDescription)"
        }
    }

    private static func inferRole(
        from partNames: [String],
        title: String,
        sourceFormat: ChartSourceFormat
    ) -> ChartInstrumentRole {
        let joined = (partNames.joined(separator: " ") + " " + title).lowercased()
        if joined.contains("chord") { return .chordChart }
        if joined.contains("piano") { return .piano }
        if joined.contains("key") || joined.contains("synth") { return .keys }
        if joined.contains("vocal") || joined.contains("satb") || joined.contains("choir") { return .vocals }
        if joined.contains("acoustic") { return .acousticGuitar }
        if joined.contains("electric") || joined.contains("guitar") { return .electricGuitar }
        if joined.contains("bass") { return .bass }
        if joined.contains("drum") || joined.contains("percussion") { return .drums }
        if joined.contains("brass") || joined.contains("trumpet") || joined.contains("sax") || joined.contains("horn") { return .brass }
        if joined.contains("string") || joined.contains("violin") || joined.contains("cello") { return .strings }
        if joined.contains("lead") { return .leadSheet }
        return sourceFormat == .structured ? .chordChart : .other
    }

    private func exportJellyChart() {
        flushPendingReparse()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(targetSong.title).jellychart"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            workingChart.refreshRevisionHash()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(workingChart)
            try data.write(to: url, options: .atomic)
            statusMessage = "Exported \(url.lastPathComponent)"
        } catch {
            statusMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    private func scheduleAutoSave() {
        isDirty = true
        autoSaveTask?.cancel()
        autoSaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            autoSaveTask = nil
            commitChartToEngine()
        }
    }

    private func commitChartToEngine() {
        flushPendingReparse()
        guard songStillExists else {
            isDirty = false
            return
        }
        updateActiveVariantInArray()

        let nonEmptyVariants = variants.filter { variant in
            !variant.chart.sections.isEmpty ||
            (variant.chart.sourceFormat == .pdf && variant.pdfData != nil) ||
            (variant.chart.sourceFormat == .musicXml && variant.musicXmlData != nil)
        }

        let now = Date()
        if let idx = resolvedSongIndex {
            engine.currentSetlist.songs[idx].chartVariants = nonEmptyVariants
            if nonEmptyVariants.isEmpty {
                engine.currentSetlist.songs[idx].chart = nil
                engine.currentSetlist.songs[idx].chartPdfData = nil
            }
            engine.currentSetlist.songs[idx].chartsUpdatedAt = now
            engine.currentSetlist.songs[idx].normalizeChartVariants()
            _ = ChartWorkflowAssistant.propagateSectionBindingsAcrossArrangements(in: &engine.currentSetlist.songs[idx])
        }
        if engine.currentSong.id == activeSongId {
            engine.currentSong.chartVariants = nonEmptyVariants
            if nonEmptyVariants.isEmpty {
                engine.currentSong.chart = nil
                engine.currentSong.chartPdfData = nil
            }
            engine.currentSong.chartsUpdatedAt = now
            engine.currentSong.normalizeChartVariants()
            _ = ChartWorkflowAssistant.propagateSectionBindingsAcrossArrangements(in: &engine.currentSong)
        }
        let updatedSong: Song = resolvedSongIndex.map { engine.currentSetlist.songs[$0] } ?? engine.currentSong
        let savedLocations = LibraryBrowserManager.shared.persistSongChartsToExistingLibraries(song: updatedSong)
        lastSavedTargetLabel = savedLocations.isEmpty
            ? "Saved to Setlist"
            : "Saved to \(savedLocations.joined(separator: " & "))"
        engine.markSessionChanged()
        engine.remoteServer.broadcastChartsSetlistUpdated()
        isDirty = false
    }

    private func saveAndClose() {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        commitChartToEngine()
        onDismiss()
    }
}
