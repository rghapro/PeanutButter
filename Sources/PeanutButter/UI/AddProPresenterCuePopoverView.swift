import SwiftUI
import AppKit

/// Drill-down popover for adding or editing timeline ProPresenter 7+ API cues
/// (Slide, Slide Group, Next/Previous Slide, Macro, Audience Look, Clear Layer).
public struct AddProPresenterCuePopoverView: View {
    public static let popoverSize = NSSize(width: 320, height: 420)

    @ObservedObject var engine: MultitrackAudioEngine
    @ObservedObject private var proPresenter = ProPresenterAPIClient.shared
    let atTime: TimeInterval
    let existingCue: ProPresenterCue?
    let onClose: () -> Void

    private enum ActionKind: String, CaseIterable, Identifiable {
        case triggerSlide
        case triggerGroup
        case nextSlide
        case previousSlide
        case triggerMacro
        case triggerLook
        case clearLayer

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .triggerSlide: return "Specific Slide"
            case .triggerGroup: return "Slide Group"
            case .nextSlide: return "Next Slide"
            case .previousSlide: return "Previous Slide"
            case .triggerMacro: return "Macro"
            case .triggerLook: return "Audience Look"
            case .clearLayer: return "Clear Layer"
            }
        }
    }

    private enum PickerSubpage: Equatable {
        case none
        case actionType
        case slidePicker
        case groupPicker
        case macroPicker
        case lookPicker
        case clearLayerPicker

        var title: String {
            switch self {
            case .none: return ""
            case .actionType: return "Action"
            case .slidePicker: return "Select Slide"
            case .groupPicker: return "Slide Group"
            case .macroPicker: return "Select Macro"
            case .lookPicker: return "Audience Look"
            case .clearLayerPicker: return "Clear Layer"
            }
        }
    }

    private let accentColor = Color(red: 0.22, green: 0.78, blue: 0.92)
    private let bgColor = Color(red: 0.04, green: 0.04, blue: 0.05)
    private let cardColor = Color(red: 0.10, green: 0.11, blue: 0.13)

    @State private var activeSubpage: PickerSubpage = .none
    @State private var isNavigatingForward: Bool = true

    @State private var selectedKind: ActionKind
    @State private var slidePresUUID: String?
    @State private var slideIndex: Int
    @State private var slideGroupName: String?
    @State private var slideGroupIndex: Int?
    @State private var slidePreviewText: String?
    @State private var manualSlideNumberText: String

    @State private var groupName: String
    @State private var macroId: String
    @State private var macroName: String
    @State private var lookId: String
    @State private var lookName: String
    @State private var clearLayer: ProPresenterClearLayer

    @State private var disableLoop: Bool
    @State private var cueDescription: String

    @State private var searchText: String = ""
    @State private var manualEntryText: String = ""
    @State private var isLoadingPresentation: Bool = false
    @State private var activePresentationOverride: ProPPresentation? = nil
    @State private var slidePickerStatusMessage: String? = nil

    public init(
        engine: MultitrackAudioEngine,
        atTime: TimeInterval,
        existingCue: ProPresenterCue? = nil,
        onClose: @escaping () -> Void
    ) {
        self.engine = engine
        self.atTime = atTime
        self.existingCue = existingCue
        self.onClose = onClose

        let targetPresUUID = engine.currentSong.proPresenterTarget?.presentationUUID

        if let cue = existingCue {
            _disableLoop = State(initialValue: cue.disableLoop)
            _cueDescription = State(initialValue: cue.cueDescription)
            switch cue.action {
            case let .triggerSlide(pUUID, sIdx, gName, gIdx, preview):
                _selectedKind = State(initialValue: .triggerSlide)
                _slidePresUUID = State(initialValue: pUUID ?? targetPresUUID)
                _slideIndex = State(initialValue: sIdx)
                _slideGroupName = State(initialValue: gName)
                _slideGroupIndex = State(initialValue: gIdx)
                _slidePreviewText = State(initialValue: preview)
                _manualSlideNumberText = State(initialValue: "\(sIdx + 1)")
                _groupName = State(initialValue: gName ?? "")
                _macroId = State(initialValue: ""); _macroName = State(initialValue: "")
                _lookId = State(initialValue: ""); _lookName = State(initialValue: "")
                _clearLayer = State(initialValue: .slide)
            case let .triggerGroup(pUUID, gName):
                _selectedKind = State(initialValue: .triggerGroup)
                _slidePresUUID = State(initialValue: pUUID ?? targetPresUUID)
                _slideIndex = State(initialValue: 0)
                _slideGroupName = State(initialValue: gName)
                _slideGroupIndex = State(initialValue: nil)
                _slidePreviewText = State(initialValue: nil)
                _manualSlideNumberText = State(initialValue: "1")
                _groupName = State(initialValue: gName)
                _macroId = State(initialValue: ""); _macroName = State(initialValue: "")
                _lookId = State(initialValue: ""); _lookName = State(initialValue: "")
                _clearLayer = State(initialValue: .slide)
            case .nextSlide:
                _selectedKind = State(initialValue: .nextSlide)
                _slidePresUUID = State(initialValue: targetPresUUID)
                _slideIndex = State(initialValue: 0)
                _slideGroupName = State(initialValue: nil)
                _slideGroupIndex = State(initialValue: nil)
                _slidePreviewText = State(initialValue: nil)
                _manualSlideNumberText = State(initialValue: "1")
                _groupName = State(initialValue: "")
                _macroId = State(initialValue: ""); _macroName = State(initialValue: "")
                _lookId = State(initialValue: ""); _lookName = State(initialValue: "")
                _clearLayer = State(initialValue: .slide)
            case .previousSlide:
                _selectedKind = State(initialValue: .previousSlide)
                _slidePresUUID = State(initialValue: targetPresUUID)
                _slideIndex = State(initialValue: 0)
                _slideGroupName = State(initialValue: nil)
                _slideGroupIndex = State(initialValue: nil)
                _slidePreviewText = State(initialValue: nil)
                _manualSlideNumberText = State(initialValue: "1")
                _groupName = State(initialValue: "")
                _macroId = State(initialValue: ""); _macroName = State(initialValue: "")
                _lookId = State(initialValue: ""); _lookName = State(initialValue: "")
                _clearLayer = State(initialValue: .slide)
            case let .triggerMacro(mId, mName):
                _selectedKind = State(initialValue: .triggerMacro)
                _slidePresUUID = State(initialValue: targetPresUUID)
                _slideIndex = State(initialValue: 0)
                _slideGroupName = State(initialValue: nil)
                _slideGroupIndex = State(initialValue: nil)
                _slidePreviewText = State(initialValue: nil)
                _manualSlideNumberText = State(initialValue: "1")
                _groupName = State(initialValue: "")
                _macroId = State(initialValue: mId); _macroName = State(initialValue: mName)
                _lookId = State(initialValue: ""); _lookName = State(initialValue: "")
                _clearLayer = State(initialValue: .slide)
            case let .triggerLook(lId, lName):
                _selectedKind = State(initialValue: .triggerLook)
                _slidePresUUID = State(initialValue: targetPresUUID)
                _slideIndex = State(initialValue: 0)
                _slideGroupName = State(initialValue: nil)
                _slideGroupIndex = State(initialValue: nil)
                _slidePreviewText = State(initialValue: nil)
                _manualSlideNumberText = State(initialValue: "1")
                _groupName = State(initialValue: "")
                _macroId = State(initialValue: ""); _macroName = State(initialValue: "")
                _lookId = State(initialValue: lId); _lookName = State(initialValue: lName)
                _clearLayer = State(initialValue: .slide)
            case let .clearLayer(layer):
                _selectedKind = State(initialValue: .clearLayer)
                _slidePresUUID = State(initialValue: targetPresUUID)
                _slideIndex = State(initialValue: 0)
                _slideGroupName = State(initialValue: nil)
                _slideGroupIndex = State(initialValue: nil)
                _slidePreviewText = State(initialValue: nil)
                _manualSlideNumberText = State(initialValue: "1")
                _groupName = State(initialValue: "")
                _macroId = State(initialValue: ""); _macroName = State(initialValue: "")
                _lookId = State(initialValue: ""); _lookName = State(initialValue: "")
                _clearLayer = State(initialValue: layer)
            }
        } else {
            _selectedKind = State(initialValue: .triggerSlide)
            _slidePresUUID = State(initialValue: targetPresUUID)
            _slideIndex = State(initialValue: 0)
            _slideGroupName = State(initialValue: nil)
            _slideGroupIndex = State(initialValue: nil)
            _slidePreviewText = State(initialValue: nil)
            _manualSlideNumberText = State(initialValue: "1")
            _groupName = State(initialValue: "")
            _macroId = State(initialValue: ""); _macroName = State(initialValue: "")
            _lookId = State(initialValue: ""); _lookName = State(initialValue: "")
            _clearLayer = State(initialValue: .slide)
            _disableLoop = State(initialValue: false)
            _cueDescription = State(initialValue: "")
        }
    }

    private var activePresentation: ProPPresentation? {
        let arrName = engine.currentSong.proPresenterTarget?.arrangementName
        if let ov = activePresentationOverride {
            return ov.expandedForArrangement(named: arrName)
        }
        if let uuid = slidePresUUID ?? engine.currentSong.proPresenterTarget?.presentationUUID,
           let cached = proPresenter.presentationCache[uuid] {
            return cached.expandedForArrangement(named: arrName)
        }
        return nil
    }

    private var hasCustomArrangementWarning: Bool {
        engine.currentSong.proPresenterTarget?.hasCustomArrangement ?? false
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().background(Color(white: 0.18))

            ZStack {
                if activeSubpage == .none {
                    mainFormContent
                        .popoverSlidePage(background: bgColor, forward: isNavigatingForward)
                } else {
                    subpageContent
                        .popoverSlidePage(background: bgColor, forward: isNavigatingForward)
                }
            }
            .frame(maxHeight: .infinity)
            .clipped()
        }
        .frame(width: Self.popoverSize.width, height: Self.popoverSize.height, alignment: .top)
        .background(bgColor)
        .onAppear {
            loadPresentationIfNeeded(force: false)
        }
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        HStack {
            if activeSubpage == .none {
                Button("Cancel", action: onClose)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundColor(accentColor)
                    .buttonStyle(.plain)
            } else {
                Button(action: {
                    isNavigatingForward = false
                    withAnimation(PopoverSlideNavigation.animation) {
                        activeSubpage = .none
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .bold))
                        Text("Back")
                            .font(.system(size: 13, weight: .regular))
                    }
                    .foregroundColor(accentColor)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Text(activeSubpage == .none
                 ? (existingCue == nil ? "Add ProPresenter Cue" : "Edit ProPresenter Cue")
                 : activeSubpage.title)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)

            Spacer()

            if activeSubpage == .none {
                Button(existingCue == nil ? "Add" : "Save", action: commitCue)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(accentColor)
                    .buttonStyle(.plain)
            } else {
                Spacer().frame(width: 40)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(red: 0.08, green: 0.09, blue: 0.11))
    }

    // MARK: - Main Form

    private var mainFormContent: some View {
        VStack(spacing: 12) {
            ScrollView(showsIndicators: true) {
                VStack(spacing: 12) {
                    // Action + Parameter Card
                    VStack(spacing: 0) {
                        navigationRow(title: "Action", value: selectedKind.displayName) {
                            navigate(to: .actionType)
                        }

                        if selectedKind != .nextSlide && selectedKind != .previousSlide {
                            Divider().background(Color(white: 0.18)).padding(.leading, 12)
                            parameterNavigationRow
                        }
                    }
                    .background(cardColor)
                    .cornerRadius(8)

                    // Options Card
                    VStack(spacing: 0) {
                        HStack {
                            Text("Disable Loop")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.white)
                            Spacer()
                            Toggle("", isOn: $disableLoop)
                                .labelsHidden()
                                .toggleStyle(SwitchToggleStyle(tint: accentColor))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)

                        Divider().background(Color(white: 0.18)).padding(.leading, 12)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Label (Optional)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Color(white: 0.58))
                            TextField("Custom cue label...", text: $cueDescription)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                    }
                    .background(cardColor)
                    .cornerRadius(8)

                    if let status = proPresenter.lastTriggerDebugStatus, !status.isEmpty {
                        Text(status)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundColor(status.hasPrefix("ERR") || status.hasPrefix("4") || status.hasPrefix("5")
                                ? Color(red: 0.98, green: 0.45, blue: 0.45)
                                : Color(white: 0.50))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(14)
            }

            Divider().background(Color(white: 0.16))

            // Footer: Test Cue & Delete
            HStack(spacing: 10) {
                Button(action: {
                    let previewCue = buildCue(id: existingCue?.id ?? UUID())
                    proPresenter.fire(
                        cue: previewCue,
                        songTarget: engine.currentSong.proPresenterTarget,
                        kind: .manualTest
                    )
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 12))
                        Text("Test Cue")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(accentColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(accentColor.opacity(0.14))
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)

                Spacer()

                if let existing = existingCue {
                    Button(role: .destructive) {
                        engine.removeProPresenterCue(id: existing.id)
                        onClose()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                            Text("Delete")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundColor(Color(red: 0.98, green: 0.35, blue: 0.38))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color(red: 0.98, green: 0.35, blue: 0.38).opacity(0.12))
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color(red: 0.06, green: 0.07, blue: 0.09))
        }
    }

    @ViewBuilder
    private var parameterNavigationRow: some View {
        switch selectedKind {
        case .triggerSlide:
            let label = slidePreviewLabel
            navigationRow(title: "Slide", value: label) {
                manualSlideNumberText = "\(slideIndex + 1)"
                navigate(to: .slidePicker)
                loadPresentationIfNeeded(force: false)
            }
        case .triggerGroup:
            navigationRow(title: "Group", value: groupName.isEmpty ? "Select..." : groupName) {
                manualEntryText = groupName
                navigate(to: .groupPicker)
                loadPresentationIfNeeded(force: false)
            }
        case .triggerMacro:
            navigationRow(title: "Macro", value: macroName.isEmpty ? (macroId.isEmpty ? "Select..." : macroId) : macroName) {
                searchText = ""
                manualEntryText = macroName.isEmpty ? macroId : macroName
                navigate(to: .macroPicker)
            }
        case .triggerLook:
            navigationRow(title: "Look", value: lookName.isEmpty ? (lookId.isEmpty ? "Select..." : lookId) : lookName) {
                searchText = ""
                manualEntryText = lookName.isEmpty ? lookId : lookName
                navigate(to: .lookPicker)
            }
        case .clearLayer:
            navigationRow(title: "Layer", value: clearLayer.displayName) {
                navigate(to: .clearLayerPicker)
            }
        case .nextSlide, .previousSlide:
            EmptyView()
        }
    }

    private var slidePreviewLabel: String {
        if let preview = slidePreviewText, !preview.isEmpty {
            let trimmed = preview.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            let snippet = trimmed.count > 18 ? String(trimmed.prefix(15)) + "..." : trimmed
            return "S\(slideIndex + 1): \(snippet)"
        }
        return "Slide \(slideIndex + 1)"
    }

    private func navigationRow(title: String, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.white)
                Spacer()
                Text(value)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundColor(Color(white: 0.72))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color(white: 0.42))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Subpages

    @ViewBuilder
    private var subpageContent: some View {
        switch activeSubpage {
        case .none:
            EmptyView()
        case .actionType:
            actionTypeSubpage
        case .slidePicker:
            slidePickerSubpage
        case .groupPicker:
            groupPickerSubpage
        case .macroPicker:
            macroPickerSubpage
        case .lookPicker:
            lookPickerSubpage
        case .clearLayerPicker:
            clearLayerSubpage
        }
    }

    private var actionTypeSubpage: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(ActionKind.allCases.enumerated()), id: \.element.id) { idx, kind in
                    Button(action: {
                        selectedKind = kind
                        popSubpage()
                    }) {
                        HStack {
                            Text(kind.displayName)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.white)
                            Spacer()
                            if selectedKind == kind {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(accentColor)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if idx < ActionKind.allCases.count - 1 {
                        Divider().background(Color(white: 0.18)).padding(.leading, 12)
                    }
                }
            }
            .background(cardColor)
            .cornerRadius(8)
            .padding(14)
        }
    }

    private var slidePickerSubpage: some View {
        VStack(spacing: 8) {
            if hasCustomArrangementWarning {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(Color(red: 0.98, green: 0.72, blue: 0.25))
                        Text("Custom Arrangement: \(engine.currentSong.proPresenterTarget?.arrangementName ?? "")")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(Color(red: 0.98, green: 0.78, blue: 0.35))
                    }
                    Text("If ProPresenter shows a custom arrangement order, load the focused/active presentation or capture the live slide index directly.")
                        .font(.system(size: 10))
                        .foregroundColor(Color(white: 0.72))
                    HStack(spacing: 6) {
                        Button("Load Focused / Active") {
                            isLoadingPresentation = true
                            slidePickerStatusMessage = "Loading..."
                            let target = engine.currentSong.proPresenterTarget
                            Task { @MainActor in
                                let result = await proPresenter.fetchPresentationForSongTarget(target, forceRefresh: true)
                                if let pres = result.presentation {
                                    activePresentationOverride = pres
                                }
                                slidePickerStatusMessage = result.statusNote
                                isLoadingPresentation = false
                            }
                        }
                        .controlSize(.mini)
                        .disabled(!proPresenter.isEnabled || isLoadingPresentation)

                        Button("Capture Live Slide") {
                            captureLiveSlideIndexFromProPresenter()
                        }
                        .controlSize(.mini)
                        .disabled(!proPresenter.isEnabled || isLoadingPresentation)
                    }
                    if let msg = slidePickerStatusMessage, !msg.isEmpty {
                        Text(msg)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(accentColor)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(red: 0.22, green: 0.18, blue: 0.08))
                .cornerRadius(6)
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }

            HStack(spacing: 6) {
                Text("Slide #")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(Color(white: 0.72))
                TextField("1", text: $manualSlideNumberText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 58)
                Button("Use") {
                    if let num = Int(manualSlideNumberText.filter(\.isNumber)), num >= 1 {
                        slideIndex = num - 1
                        slideGroupName = nil
                        slideGroupIndex = nil
                        slidePreviewText = nil
                        popSubpage()
                    }
                }
                .controlSize(.small)

                Spacer()

                if !hasCustomArrangementWarning {
                    Button("Live Slide") {
                        captureLiveSlideIndexFromProPresenter()
                    }
                    .controlSize(.small)
                    .disabled(!proPresenter.isEnabled || isLoadingPresentation)
                    .help("Capture the exact slide index currently live in ProPresenter")
                }

                Button(action: { loadPresentationIfNeeded(force: true) }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color(white: 0.78))
                        .frame(width: 24, height: 22)
                        .background(Color(white: 0.18))
                        .cornerRadius(5)
                }
                .buttonStyle(.plain)
                .disabled(!proPresenter.isEnabled || isLoadingPresentation)
                .help("Refresh slides from ProPresenter")
            }
            .padding(.horizontal, 12)
            .padding(.top, hasCustomArrangementWarning ? 0 : 8)

            if !hasCustomArrangementWarning, let msg = slidePickerStatusMessage, !msg.isEmpty {
                Text(msg)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(accentColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
            }

            ScrollView(showsIndicators: true) {
                if isLoadingPresentation {
                    HStack {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Text("Loading slides...")
                            .font(.system(size: 12))
                            .foregroundColor(Color(white: 0.60))
                        Spacer()
                    }
                    .padding(.vertical, 24)
                } else if let pres = activePresentation, !pres.groups.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(pres.groups) { group in
                            let groupColor = swiftUIColor(from: group.color)
                            VStack(alignment: .leading, spacing: 0) {
                                HStack(spacing: 6) {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(groupColor)
                                        .frame(width: 10, height: 10)
                                    Text(group.name.isEmpty ? "Group" : group.name)
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(Color(white: 0.88))
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(groupColor.opacity(0.16))

                                ForEach(Array(group.slides.enumerated()), id: \.element.slideIndex) { idx, slide in
                                    let isSelected = (slideIndex == slide.slideIndex)
                                    let singleLine = slide.text
                                        .components(separatedBy: .whitespacesAndNewlines)
                                        .filter { !$0.isEmpty }
                                        .joined(separator: " ")
                                    Button(action: {
                                        slidePresUUID = pres.uuid.isEmpty ? slidePresUUID : pres.uuid
                                        slideIndex = slide.slideIndex
                                        slideGroupName = group.name
                                        slideGroupIndex = slide.groupSlideIndex
                                        slidePreviewText = singleLine.isEmpty ? (slide.label.isEmpty ? nil : slide.label) : singleLine
                                        manualSlideNumberText = "\(slide.slideIndex + 1)"
                                        popSubpage()
                                    }) {
                                        HStack(spacing: 8) {
                                            Text("S\(slide.slideIndex + 1)")
                                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                                .foregroundColor(accentColor)
                                                .frame(width: 28, alignment: .leading)
                                            Text(singleLine.isEmpty ? (slide.label.isEmpty ? "(No Text)" : slide.label) : singleLine)
                                                .font(.system(size: 11.5))
                                                .foregroundColor(.white)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                            Spacer()
                                            if !slide.enabled {
                                                Text("Disabled")
                                                    .font(.system(size: 9, weight: .bold))
                                                    .foregroundColor(Color(white: 0.72))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 2)
                                                    .background(Color(white: 0.24))
                                                    .cornerRadius(3)
                                            }
                                            if isSelected {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 10.5, weight: .bold))
                                                    .foregroundColor(accentColor)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .opacity(slide.enabled ? 1.0 : 0.45)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    if idx < group.slides.count - 1 {
                                        Divider().background(Color(white: 0.16)).padding(.leading, 38)
                                    }
                                }
                            }
                            .background(cardColor)
                            .cornerRadius(8)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                } else {
                    VStack(spacing: 6) {
                        Text("No cached slides available.")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color(white: 0.62))
                        Text("Enter a slide number above or link this song to a ProPresenter presentation while connected.")
                            .font(.system(size: 10.5))
                            .foregroundColor(Color(white: 0.46))
                            .multilineTextAlignment(.center)
                    }
                    .padding(20)
                }
            }
        }
    }

    private var groupPickerSubpage: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                TextField("Group name (e.g. Chorus)", text: $manualEntryText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                Button("Use") {
                    let trimmed = manualEntryText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    groupName = trimmed
                    popSubpage()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            ScrollView {
                let groups = activePresentation?.groups ?? []
                if groups.isEmpty {
                    Text("Connect to ProPresenter to list groups, or enter a group name above.")
                        .font(.system(size: 11.5))
                        .foregroundColor(Color(white: 0.50))
                        .multilineTextAlignment(.center)
                        .padding(20)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(groups.enumerated()), id: \.element.id) { idx, group in
                            let color = swiftUIColor(from: group.color)
                            Button(action: {
                                groupName = group.name
                                popSubpage()
                            }) {
                                HStack(spacing: 8) {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(color)
                                        .frame(width: 10, height: 10)
                                    Text(group.name.isEmpty ? "Group" : group.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(.white)
                                    Spacer()
                                    if groupName.caseInsensitiveCompare(group.name) == .orderedSame {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(accentColor)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if idx < groups.count - 1 {
                                Divider().background(Color(white: 0.18)).padding(.leading, 30)
                            }
                        }
                    }
                    .background(cardColor)
                    .cornerRadius(8)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private var macroPickerSubpage: some View {
        VStack(spacing: 8) {
            TextField("Search macros...", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .padding(.horizontal, 12)
                .padding(.top, 10)

            HStack(spacing: 6) {
                TextField("Or enter macro name / UUID", text: $manualEntryText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                Button("Use") {
                    let trimmed = manualEntryText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    macroId = trimmed
                    macroName = trimmed
                    popSubpage()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 12)

            ScrollView {
                let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let filtered = proPresenter.cachedMacros.filter {
                    query.isEmpty || $0.name.lowercased().contains(query)
                }
                if filtered.isEmpty {
                    Text(proPresenter.cachedMacros.isEmpty ? "No cached macros." : "No matching macros.")
                        .font(.system(size: 11.5))
                        .foregroundColor(Color(white: 0.50))
                        .padding(20)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { idx, macro in
                            let color = swiftUIColor(from: macro.color)
                            Button(action: {
                                macroId = macro.uuid
                                macroName = macro.name
                                popSubpage()
                            }) {
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(color)
                                        .frame(width: 9, height: 9)
                                    Text(macro.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(.white)
                                    Spacer()
                                    if macroId == macro.uuid {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(accentColor)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if idx < filtered.count - 1 {
                                Divider().background(Color(white: 0.18)).padding(.leading, 30)
                            }
                        }
                    }
                    .background(cardColor)
                    .cornerRadius(8)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private var lookPickerSubpage: some View {
        VStack(spacing: 8) {
            TextField("Search looks...", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
                .padding(.horizontal, 12)
                .padding(.top, 10)

            HStack(spacing: 6) {
                TextField("Or enter look name / UUID", text: $manualEntryText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                Button("Use") {
                    let trimmed = manualEntryText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    lookId = trimmed
                    lookName = trimmed
                    popSubpage()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 12)

            ScrollView {
                let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let filtered = proPresenter.cachedLooks.filter {
                    query.isEmpty || $0.name.lowercased().contains(query)
                }
                if filtered.isEmpty {
                    Text(proPresenter.cachedLooks.isEmpty ? "No cached looks." : "No matching looks.")
                        .font(.system(size: 11.5))
                        .foregroundColor(Color(white: 0.50))
                        .padding(20)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { idx, look in
                            Button(action: {
                                lookId = look.uuid
                                lookName = look.name
                                popSubpage()
                            }) {
                                HStack(spacing: 8) {
                                    Text(look.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(.white)
                                    Spacer()
                                    if lookId == look.uuid {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(accentColor)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if idx < filtered.count - 1 {
                                Divider().background(Color(white: 0.18)).padding(.leading, 12)
                            }
                        }
                    }
                    .background(cardColor)
                    .cornerRadius(8)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private var clearLayerSubpage: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(ProPresenterClearLayer.allCases.enumerated()), id: \.element.id) { idx, layer in
                    Button(action: {
                        clearLayer = layer
                        popSubpage()
                    }) {
                        HStack {
                            Text(layer.displayName)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.white)
                            Spacer()
                            if clearLayer == layer {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(accentColor)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if idx < ProPresenterClearLayer.allCases.count - 1 {
                        Divider().background(Color(white: 0.18)).padding(.leading, 12)
                    }
                }
            }
            .background(cardColor)
            .cornerRadius(8)
            .padding(14)
        }
    }

    // MARK: - Helpers

    private func navigate(to subpage: PickerSubpage) {
        isNavigatingForward = true
        withAnimation(PopoverSlideNavigation.animation) {
            activeSubpage = subpage
        }
    }

    private func popSubpage() {
        isNavigatingForward = false
        withAnimation(PopoverSlideNavigation.animation) {
            activeSubpage = .none
        }
    }

    private func swiftUIColor(from color: ProPColor?) -> Color {
        guard let c = color else { return accentColor }
        return Color(
            red: max(0.0, min(1.0, c.red)),
            green: max(0.0, min(1.0, c.green)),
            blue: max(0.0, min(1.0, c.blue))
        )
    }

    private func captureLiveSlideIndexFromProPresenter() {
        isLoadingPresentation = true
        slidePickerStatusMessage = "Reading live slide..."
        Task { @MainActor in
            do {
                let idxResp = try await proPresenter.fetchActiveSlideIndex()
                guard let liveIdx = idxResp.slideIndex, liveIdx >= 0 else {
                    slidePickerStatusMessage = "No live slide active in ProPresenter."
                    isLoadingPresentation = false
                    return
                }
                slideIndex = liveIdx
                manualSlideNumberText = "\(liveIdx + 1)"
                // Lock to exact 0-based index when custom arrangement so drift resolution cannot shift it
                if hasCustomArrangementWarning {
                    slideGroupName = nil
                    slideGroupIndex = nil
                }
                if let active = try? await proPresenter.fetchActivePresentation() {
                    let allSlides = active.groups.flatMap(\.slides)
                    if let matched = allSlides.first(where: { $0.slideIndex == liveIdx }) {
                        let singleLine = matched.text
                            .components(separatedBy: .whitespacesAndNewlines)
                            .filter { !$0.isEmpty }
                            .joined(separator: " ")
                        slidePreviewText = singleLine.isEmpty ? (matched.label.isEmpty ? nil : matched.label) : singleLine
                    }
                }
                slidePickerStatusMessage = "Captured live slide S\(liveIdx + 1) (index \(liveIdx))"
            } catch {
                slidePickerStatusMessage = "Could not read live slide index."
            }
            isLoadingPresentation = false
        }
    }

    private func loadPresentationIfNeeded(force: Bool) {
        guard proPresenter.isEnabled else { return }
        guard let uuid = slidePresUUID ?? engine.currentSong.proPresenterTarget?.presentationUUID, !uuid.isEmpty else {
            return
        }
        if !force && proPresenter.presentationCache[uuid] != nil {
            return
        }
        isLoadingPresentation = true
        Task { @MainActor in
            if let pres = try? await proPresenter.fetchPresentation(uuid: uuid, forceRefresh: force) {
                activePresentationOverride = nil
                if slidePresUUID == nil {
                    slidePresUUID = pres.uuid
                }
            }
            isLoadingPresentation = false
        }
    }

    private func buildCue(id: UUID) -> ProPresenterCue {
        let presUUID = slidePresUUID ?? engine.currentSong.proPresenterTarget?.presentationUUID
        let action: ProPresenterCueAction
        switch selectedKind {
        case .triggerSlide:
            action = .triggerSlide(
                presentationUUID: presUUID,
                slideIndex: max(0, slideIndex),
                groupName: slideGroupName,
                groupSlideIndex: slideGroupIndex,
                slidePreviewText: slidePreviewText
            )
        case .triggerGroup:
            action = .triggerGroup(
                presentationUUID: presUUID,
                groupName: groupName.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        case .nextSlide:
            action = .nextSlide
        case .previousSlide:
            action = .previousSlide
        case .triggerMacro:
            action = .triggerMacro(
                macroId: macroId.trimmingCharacters(in: .whitespacesAndNewlines),
                macroName: macroName.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        case .triggerLook:
            action = .triggerLook(
                lookId: lookId.trimmingCharacters(in: .whitespacesAndNewlines),
                lookName: lookName.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        case .clearLayer:
            action = .clearLayer(clearLayer)
        }

        return ProPresenterCue(
            id: id,
            time: existingCue?.time ?? atTime,
            sectionId: existingCue?.sectionId,
            action: action,
            disableLoop: disableLoop,
            cueDescription: cueDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func commitCue() {
        let cue = buildCue(id: existingCue?.id ?? UUID())
        if existingCue != nil {
            engine.updateProPresenterCue(cue)
        } else {
            engine.addProPresenterCue(cue)
        }
        onClose()
    }
}
