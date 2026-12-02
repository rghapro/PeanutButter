import SwiftUI
import AppKit
import UniformTypeIdentifiers
import JellyChartKit

/// Windowed editor for importing, editing, mapping, and previewing a song's Jelly chord chart.
public struct SongChartEditorSheetView: View {
    @ObservedObject var engine: MultitrackAudioEngine
    let songId: UUID
    let onDismiss: () -> Void

    private enum EditorTab: String, CaseIterable {
        case editSource = "Edit Source"
        case sectionMap = "Section Map"
        case livePreview = "Live Preview"
    }

    @State private var selectedTab: EditorTab = .editSource
    @State private var sourceText: String = ""
    @State private var workingChart: SongChart
    @State private var workingPdfData: Data?
    @State private var baseKeyText: String
    @State private var previewTargetKey: String
    @State private var previewCapo: Int = 0
    @State private var previewNotation: ChordNotationMode = .chords
    @State private var statusMessage: String? = nil
    @State private var reparseTask: Task<Void, Never>? = nil
    @State private var autoSaveTask: Task<Void, Never>? = nil
    @State private var isDirty: Bool = false
    @State private var isHydrating: Bool = false

    public init(engine: MultitrackAudioEngine, songId: UUID, onDismiss: @escaping () -> Void) {
        self.engine = engine
        self.songId = songId
        self.onDismiss = onDismiss

        let song = engine.currentSetlist.songs.first(where: { $0.id == songId }) ?? engine.currentSong

        let initialChart = song.chart ?? SongChart(
            title: song.title,
            artist: song.artist,
            baseKey: song.musicalKey,
            sourceFormat: .structured,
            sections: []
        )
        _workingChart = State(initialValue: initialChart)
        _workingPdfData = State(initialValue: song.chartPdfData)
        _baseKeyText = State(initialValue: initialChart.baseKey.isEmpty ? song.musicalKey : initialChart.baseKey)
        _previewTargetKey = State(initialValue: song.currentTransposedKey)
        _sourceText = State(initialValue: initialChart.sourceFormat == .structured && !initialChart.sections.isEmpty
            ? ChordProSerializer.serialize(initialChart)
            : "")
    }

    private var resolvedSongIndex: Int? {
        engine.currentSetlist.songs.firstIndex(where: { $0.id == songId })
    }

    private var songStillExists: Bool {
        resolvedSongIndex != nil || engine.currentSong.id == songId
    }

    private var targetSong: Song {
        if let idx = resolvedSongIndex {
            return engine.currentSetlist.songs[idx]
        }
        return engine.currentSong
    }

    private var arrangementRefs: [ArrangementSectionRef] {
        targetSong.sections.map { sec in
            ArrangementSectionRef(
                id: sec.id,
                name: sec.name,
                abbreviation: sec.displayAbbreviation,
                colorHex: sec.colorHex,
                startTime: sec.startTime,
                endTime: sec.endTime
            )
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().background(Color(white: 0.20))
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
                case .editSource:
                    editSourceView
                case .sectionMap:
                    sectionMapView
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
            syncFromTargetSong()
        }
        .onChange(of: selectedTab) { newTab in
            if newTab != .editSource {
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
        HStack {
            HStack(spacing: 6) {
                Circle()
                    .fill(isDirty ? Color(red: 0.98, green: 0.72, blue: 0.22) : Color(red: 0.35, green: 0.85, blue: 0.55))
                    .frame(width: 7, height: 7)
                Text(isDirty ? "Saving..." : "Auto-saved")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color(white: 0.65))
            }

            Spacer()

            Button("Done") { saveAndClose() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(red: 0.13, green: 0.14, blue: 0.16))
    }

    private var toolbarBar: some View {
        HStack(spacing: 10) {
            Button("Import File...") { importFile() }
            Button("Paste Clipboard") { pasteFromClipboard() }
            Button("Attach PDF...") { attachPDF() }
            if !workingChart.sections.isEmpty || workingPdfData != nil {
                Button("Export .jellychart...") { exportJellyChart() }
                Button("Clear") {
                    reparseTask?.cancel()
                    reparseTask = nil
                    autoSaveTask?.cancel()
                    autoSaveTask = nil
                    workingChart = SongChart(
                        title: targetSong.title,
                        artist: targetSong.artist,
                        baseKey: targetSong.musicalKey,
                        sourceFormat: .structured,
                        sections: []
                    )
                    workingPdfData = nil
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
            if workingChart.sourceFormat == .pdf {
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
                Text("ChordPro or Plain-Text Chords-Over-Lyrics")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(Color(white: 0.72))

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
        }
        .padding(16)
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
            workingChart.pdfSectionAnchors[idx] = PDFSectionAnchor(chartSectionId: sectionId, pageIndex: pageIndex, normalizedY: normalizedY)
        } else {
            workingChart.pdfSectionAnchors.append(PDFSectionAnchor(chartSectionId: sectionId, pageIndex: pageIndex, normalizedY: normalizedY))
        }
        workingChart.refreshRevisionHash()
        scheduleAutoSave()
    }

    private var sectionMapView: some View {
        let resolved = SectionMapper.resolve(arrangementSections: arrangementRefs, chart: workingChart)
        return ScrollView {
            VStack(spacing: 8) {
                ForEach(resolved) { item in
                    HStack {
                        Text(item.arrangementSection.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 180, alignment: .leading)

                        Text(item.matchReason.rawValue)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(item.chartSection == nil ? Color(white: 0.5) : Color(red: 0.28, green: 0.75, blue: 0.98))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color(white: 0.16))
                            .cornerRadius(5)

                        Spacer()

                        Picker("", selection: Binding<UUID?>(
                            get: {
                                workingChart.sectionBindings.first(where: { $0.arrangementSectionId == item.arrangementSection.id })?.chartSectionId
                            },
                            set: { newChartId in
                                workingChart.sectionBindings.removeAll { $0.arrangementSectionId == item.arrangementSection.id }
                                if let newChartId {
                                    workingChart.sectionBindings.append(SectionBinding(
                                        arrangementSectionId: item.arrangementSection.id,
                                        arrangementSectionName: item.arrangementSection.name,
                                        chartSectionId: newChartId
                                    ))
                                }
                                workingChart.refreshRevisionHash()
                                commitChartToEngine()
                            }
                        )) {
                            Text("Auto (\(item.chartSection?.name ?? "None"))").tag(UUID?.none)
                            ForEach(workingChart.sections) { cSec in
                                Text(cSec.name).tag(Optional(cSec.id))
                            }
                        }
                        .frame(width: 220)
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

    private var livePreviewView: some View {
        let fromKey = MusicalKey(parsing: baseKeyText) ?? MusicalKey(root: .c)
        let toKey = MusicalKey(parsing: previewTargetKey) ?? fromKey
        let resolved = SectionMapper.resolve(arrangementSections: arrangementRefs, chart: workingChart)

        return VStack(spacing: 0) {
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
                    ForEach(resolved) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.arrangementSection.name.uppercased())
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Color(red: 0.28, green: 0.75, blue: 0.98))

                            if let cSec = item.chartSection {
                                ForEach(cSec.lines) { line in
                                    previewLineView(line: line, fromKey: fromKey, toKey: toKey)
                                }
                            } else {
                                Text("No chart mapped for this section")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(Color(white: 0.45))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Color(white: 0.14))
                        .cornerRadius(8)
                    }
                }
                .padding(16)
            }
        }
    }

    @ViewBuilder
    private func previewLineView(line: ChartLine, fromKey: MusicalKey, toKey: MusicalKey) -> some View {
        switch line.kind {
        case .empty:
            Spacer().frame(height: 6)
        case .comment:
            Text(line.plainLyrics)
                .font(.system(size: 11.5).italic())
                .foregroundColor(Color(white: 0.65))
        case .lyricsOnly:
            Text(line.plainLyrics)
                .font(.system(size: 13))
                .foregroundColor(.white)
        case .chordsOnly, .lyricAndChords:
            HStack(alignment: .bottom, spacing: line.kind == .chordsOnly ? 8 : 0) {
                ForEach(Array(line.segments.enumerated()), id: \.offset) { _, seg in
                    VStack(alignment: .leading, spacing: 1) {
                        if let chord = seg.chord, !chord.isEmpty {
                            let isBarToken = ["|", "||:", ":||", "."].contains(chord.trimmingCharacters(in: .whitespaces))
                            Text(isBarToken ? chord : ChordFormatter.formatToken(
                                chord,
                                fromKey: fromKey,
                                toKey: toKey,
                                capo: previewCapo,
                                notation: previewNotation
                            ))
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundColor(isBarToken ? Color(white: 0.60) : Color(red: 0.98, green: 0.75, blue: 0.28))
                        } else {
                            Text(" ")
                                .font(.system(size: 12, design: .monospaced))
                        }
                        if line.kind == .lyricAndChords {
                            Text(seg.lyric.isEmpty ? " " : seg.lyric)
                                .font(.system(size: 13))
                                .foregroundColor(.white)
                        }
                    }
                }
            }
        }
    }

    private func syncFromTargetSong() {
        reparseTask?.cancel()
        reparseTask = nil
        autoSaveTask?.cancel()
        autoSaveTask = nil
        isHydrating = true
        let song = targetSong
        let chart = song.chart ?? SongChart(
            title: song.title,
            artist: song.artist,
            baseKey: song.musicalKey,
            sourceFormat: .structured,
            sections: []
        )
        workingChart = chart
        workingPdfData = song.chartPdfData
        baseKeyText = chart.baseKey.isEmpty ? song.musicalKey : chart.baseKey
        previewTargetKey = song.currentTransposedKey
        sourceText = (chart.sourceFormat == .structured && !chart.sections.isEmpty)
            ? ChordProSerializer.serialize(chart)
            : ""
        isDirty = false
        DispatchQueue.main.async {
            isHydrating = false
        }
    }

    private func flushPendingReparse() {
        guard reparseTask != nil else { return }
        reparseTask?.cancel()
        reparseTask = nil
        if workingChart.sourceFormat != .pdf {
            reparseSourceText(sourceText)
        }
    }

    private func reparseSourceText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if workingChart.sourceFormat != .pdf {
                workingChart.sections = []
                workingChart.refreshRevisionHash()
            }
            return
        }
        let isChordPro = trimmed.contains("{") || trimmed.range(of: #"\[[A-G][#b♯♭]?[^\]]*\]"#, options: .regularExpression) != nil
        var parsed = isChordPro
            ? ChordProParser.parse(text, defaultTitle: targetSong.title, defaultKey: baseKeyText)
            : PlainTextChartParser.parse(text, defaultTitle: targetSong.title, defaultKey: baseKeyText)

        // Preserve existing ChartSection IDs by (normalizedName, occurrenceIndex) so manual sectionBindings survive edits.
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
        panel.allowedContentTypes = [.plainText, .json]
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
            commitChartToEngine()
            statusMessage = "Imported \(url.lastPathComponent)"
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
        isHydrating = true
        sourceText = text
        isHydrating = false
        reparseSourceText(text)
        commitChartToEngine()
        statusMessage = "Pasted chart from clipboard"
    }

    private func attachPDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            workingPdfData = data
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
            commitChartToEngine()
            statusMessage = "Attached PDF \(url.lastPathComponent)"
        } catch {
            statusMessage = "PDF attach failed: \(error.localizedDescription)"
        }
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
        var finalized = workingChart
        finalized.baseKey = baseKeyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? targetSong.musicalKey : baseKeyText
        finalized.refreshRevisionHash()

        let hasContent = !finalized.sections.isEmpty || (finalized.sourceFormat == .pdf && workingPdfData != nil)
        let chartToSave: SongChart? = hasContent ? finalized : nil
        let pdfToSave: Data? = (finalized.sourceFormat == .pdf && hasContent) ? workingPdfData : nil

        if let idx = resolvedSongIndex {
            engine.currentSetlist.songs[idx].chart = chartToSave
            engine.currentSetlist.songs[idx].chartPdfData = pdfToSave
        }
        if engine.currentSong.id == songId {
            engine.currentSong.chart = chartToSave
            engine.currentSong.chartPdfData = pdfToSave
        }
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
