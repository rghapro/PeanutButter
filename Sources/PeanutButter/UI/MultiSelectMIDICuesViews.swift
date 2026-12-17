import SwiftUI

/// Reusable floating action bar for multi-selected timeline items (e.g. MIDI Cues).
public struct TimelineMultiSelectActionBar: View {
    public let isNudging: Bool
    public let onEdit: () -> Void
    public let onNudge: () -> Void
    public let onDelete: () -> Void
    public let onDeselectAll: () -> Void

    public init(
        isNudging: Bool,
        onEdit: @escaping () -> Void,
        onNudge: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onDeselectAll: @escaping () -> Void
    ) {
        self.isNudging = isNudging
        self.onEdit = onEdit
        self.onNudge = onNudge
        self.onDelete = onDelete
        self.onDeselectAll = onDeselectAll
    }

    public var body: some View {
        HStack(spacing: 0) {
            barButton(title: "Edit", color: .white, isHighlighted: false, action: onEdit)
            barDivider
            barButton(
                title: "Nudge",
                color: isNudging ? .cyan : .white,
                isHighlighted: isNudging,
                action: onNudge
            )
            barDivider
            barButton(
                title: "Delete",
                color: Color(red: 0.98, green: 0.30, blue: 0.34),
                isHighlighted: false,
                action: onDelete
            )
            barDivider
            barButton(title: "Deselect All", color: .white, isHighlighted: false, action: onDeselectAll)
        }
        .background(Color(red: 0.14, green: 0.15, blue: 0.18))
        .cornerRadius(7)
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.75), radius: 10, x: 0, y: 4)
    }

    private var barDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.12))
            .frame(width: 1, height: 16)
    }

    private func barButton(
        title: String,
        color: Color,
        isHighlighted: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(color)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(isHighlighted ? Color.cyan.opacity(0.14) : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Batch editor popover for multiple selected MIDI cues (`Edit MIDI Cues`).
public struct BatchEditMIDICuesPopoverView: View {
    @ObservedObject var engine: MultitrackAudioEngine
    let selectedCues: [MIDICue]
    let onDismiss: () -> Void

    private enum Subpage: Equatable {
        case main
        case bus
        case value
        case velocity

        var title: String {
            switch self {
            case .main: return "Edit MIDI Cues"
            case .bus: return "MIDI Bus"
            case .value: return "Value"
            case .velocity: return "Velocity Offset"
            }
        }
    }

    @State private var activeSubpage: Subpage = .main
    @State private var isNavigatingForward: Bool = true
    @State private var pendingBus: MIDIBus? = nil
    @State private var pendingPrimaryValue: Int? = nil
    @State private var pendingVelocityOffset: Int = 0
    @State private var valueInputText: String = ""
    @State private var velocityInputText: String = "+0"

    private let bgColor = Color(red: 0.08, green: 0.09, blue: 0.11)
    private let accentBlue = Color(red: 0.25, green: 0.65, blue: 1.0)

    public init(engine: MultitrackAudioEngine, selectedCues: [MIDICue], onDismiss: @escaping () -> Void) {
        self.engine = engine
        self.selectedCues = selectedCues
        self.onDismiss = onDismiss
    }

    private var sharedBus: MIDIBus? {
        if let pending = pendingBus { return pending }
        let unique = Set(selectedCues.map(\.bus))
        return unique.count == 1 ? unique.first : nil
    }

    private var sharedPrimaryValue: Int? {
        if let pending = pendingPrimaryValue { return pending }
        let unique = Set(selectedCues.map(\.primaryValue))
        return unique.count == 1 ? unique.first : nil
    }

    private var hasPendingChanges: Bool {
        pendingBus != nil || pendingPrimaryValue != nil || pendingVelocityOffset != 0
    }

    private var formattedVelocityOffset: String {
        pendingVelocityOffset > 0 ? "+\(pendingVelocityOffset)" : "\(pendingVelocityOffset)"
    }

    private func navigate(to subpage: Subpage, forward: Bool) {
        isNavigatingForward = forward
        withAnimation(PopoverSlideNavigation.animation) {
            activeSubpage = subpage
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().background(Color(white: 0.20))

            ZStack {
                switch activeSubpage {
                case .main:
                    mainContent
                        .popoverSlidePage(background: bgColor, forward: isNavigatingForward)
                case .bus:
                    busPickerContent
                        .popoverSlidePage(background: bgColor, forward: isNavigatingForward)
                case .value:
                    valuePickerContent
                        .popoverSlidePage(background: bgColor, forward: isNavigatingForward)
                case .velocity:
                    velocityOffsetContent
                        .popoverSlidePage(background: bgColor, forward: isNavigatingForward)
                }
            }
            .frame(maxHeight: .infinity)
            .clipped()
        }
        .frame(width: 248, height: 208)
        .background(bgColor)
    }

    private var headerBar: some View {
        HStack {
            if activeSubpage == .main {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(accentBlue)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.09)))
                }
                .buttonStyle(.plain)
            } else {
                Button(action: {
                    if activeSubpage == .value {
                        commitTypedValueInput()
                    } else if activeSubpage == .velocity {
                        commitTypedVelocityInput()
                    }
                    navigate(to: .main, forward: false)
                }) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(accentBlue)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.09)))
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Text(activeSubpage.title)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)

            Spacer()

            if activeSubpage == .main {
                Button(action: {
                    let ids = Set(selectedCues.map(\.id))
                    engine.batchUpdateMIDICues(
                        ids: ids,
                        bus: pendingBus,
                        primaryValue: pendingPrimaryValue,
                        velocityOffset: pendingVelocityOffset
                    )
                    onDismiss()
                }) {
                    Text("Update")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(hasPendingChanges ? .white : Color(white: 0.45))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(hasPendingChanges ? accentBlue : Color.white.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
                .disabled(!hasPendingChanges)
            } else {
                Color.clear.frame(width: 24, height: 24)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(red: 0.11, green: 0.12, blue: 0.14))
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            rowButton(
                label: "MIDI Bus",
                value: sharedBus?.rawValue ?? "Multiple",
                isModified: pendingBus != nil
            ) {
                navigate(to: .bus, forward: true)
            }

            Divider().background(Color(white: 0.18))

            rowButton(
                label: "Value",
                value: sharedPrimaryValue.map { MIDICue.noteName(for: $0) } ?? "Multiple",
                isModified: pendingPrimaryValue != nil
            ) {
                valueInputText = sharedPrimaryValue.map { "\($0)" } ?? ""
                navigate(to: .value, forward: true)
            }

            Divider().background(Color(white: 0.18))

            rowButton(
                label: "Velocity",
                value: formattedVelocityOffset,
                isModified: pendingVelocityOffset != 0
            ) {
                velocityInputText = formattedVelocityOffset
                navigate(to: .velocity, forward: true)
            }

            Spacer(minLength: 0)

            Text("Editing \(selectedCues.count) selected MIDI \(selectedCues.count == 1 ? "cue" : "cues")")
                .font(.system(size: 10.5))
                .foregroundColor(Color(white: 0.48))
                .padding(.bottom, 10)
        }
    }

    private var busPickerContent: some View {
        ScrollView(showsIndicators: true) {
            VStack(spacing: 0) {
                ForEach(MIDIBus.allCases, id: \.self) { bus in
                    Button(action: {
                        pendingBus = bus
                        navigate(to: .main, forward: false)
                    }) {
                        HStack {
                            Circle()
                                .fill(bus.color)
                                .frame(width: 8, height: 8)
                            Text(bus.rawValue)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.white)
                            Spacer()
                            if sharedBus == bus {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(accentBlue)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().background(Color(white: 0.16))
                }
            }
        }
    }

    private var valuePickerContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Value (0-127):")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color(white: 0.65))
                TextField("0-127", text: $valueInputText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(white: 0.14))
                    .cornerRadius(5)
                    .onSubmit {
                        commitTypedValueInput()
                        navigate(to: .main, forward: false)
                    }
                Button("Set") {
                    commitTypedValueInput()
                    navigate(to: .main, forward: false)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(accentBlue)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().background(Color(white: 0.18))

            ScrollView(showsIndicators: true) {
                VStack(spacing: 0) {
                    ForEach(0...127, id: \.self) { val in
                        Button(action: {
                            pendingPrimaryValue = val
                            navigate(to: .main, forward: false)
                        }) {
                            HStack {
                                Text("\(MIDICue.noteName(for: val)) (\(val))")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.white)
                                Spacer()
                                if sharedPrimaryValue == val {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(accentBlue)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().background(Color(white: 0.15))
                    }
                }
            }
        }
    }

    private var velocityOffsetContent: some View {
        VStack(spacing: 7) {
            Text("Relative Velocity Offset (-127 to +127)")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color(white: 0.62))

            TextField("+0", text: $velocityInputText)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(accentBlue)
                .frame(width: 96)
                .padding(.vertical, 6)
                .background(Color(white: 0.12))
                .cornerRadius(7)
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(accentBlue.opacity(0.45), lineWidth: 1)
                )
                .onSubmit {
                    commitTypedVelocityInput()
                }
                .onChange(of: velocityInputText) { _, newValue in
                    let trimmed = newValue.trimmingCharacters(in: .whitespaces)
                    if let parsed = Int(trimmed) {
                        pendingVelocityOffset = max(-127, min(127, parsed))
                    }
                }

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    offsetStepButton("+1", delta: 1)
                    offsetStepButton("+5", delta: 5)
                    offsetStepButton("+10", delta: 10)
                }
                HStack(spacing: 6) {
                    offsetStepButton("-1", delta: -1)
                    offsetStepButton("-5", delta: -5)
                    offsetStepButton("-10", delta: -10)
                }
            }

            if pendingVelocityOffset != 0 {
                Button("Reset to 0") {
                    pendingVelocityOffset = 0
                    velocityInputText = "0"
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Color(white: 0.65))
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private func offsetStepButton(_ title: String, delta: Int) -> some View {
        Button(action: {
            pendingVelocityOffset = max(-127, min(127, pendingVelocityOffset + delta))
            velocityInputText = formattedVelocityOffset
        }) {
            Text(title)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.09))
                .cornerRadius(6)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.white.opacity(0.10), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func rowButton(
        label: String,
        value: String,
        isModified: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Text(label)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.white)
                Spacer()
                HStack(spacing: 5) {
                    Text(value)
                        .font(.system(size: 12, weight: isModified ? .semibold : .regular))
                        .foregroundColor(isModified ? accentBlue : Color(white: 0.62))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(Color(white: 0.42))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func commitTypedValueInput() {
        let trimmed = valueInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Int(trimmed) {
            pendingPrimaryValue = max(0, min(127, parsed))
        }
    }

    private func commitTypedVelocityInput() {
        let trimmed = velocityInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = Int(trimmed) {
            pendingVelocityOffset = max(-127, min(127, parsed))
            velocityInputText = formattedVelocityOffset
        }
    }
}

/// Centered modal for choosing how to multi-select MIDI cues (`Select Multiple MIDI Cues`).
public struct SelectMultipleMIDICuesModal: View {
    public let onSelectIndividually: () -> Void
    public let onSelectInCurrentSection: () -> Void
    public let onSelectAllCues: () -> Void
    public let onCancel: () -> Void

    public var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture(perform: onCancel)

            VStack(spacing: 12) {
                Text("Select Multiple MIDI Cues")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)

                Text("Use the following options to select multiple MIDI cues for editing or nudging.")
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(white: 0.72))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 7) {
                    modalButton("Select Multiple Cues Individually", action: onSelectIndividually)
                    modalButton("Select Cues in Current Section", action: onSelectInCurrentSection)
                    modalButton("Select All Cues", action: onSelectAllCues)
                    modalButton("Cancel", isSecondary: true, action: onCancel)
                }
            }
            .padding(16)
            .frame(width: 274)
            .background(Color(red: 0.15, green: 0.16, blue: 0.19))
            .cornerRadius(14)
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.white.opacity(0.16), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.85), radius: 24, x: 0, y: 10)
        }
    }

    private func modalButton(_ title: String, isSecondary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(Color.white.opacity(isSecondary ? 0.06 : 0.11))
                .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }
}

/// Bus checklist popover for selecting MIDI cues in the current section or entire song (`Select Buses`).
public struct SelectMIDIBusesPopoverView: View {
    @State private var selectedBuses: Set<MIDIBus>
    public let onCancel: () -> Void
    public let onConfirm: (Set<MIDIBus>) -> Void

    private let accentBlue = Color(red: 0.25, green: 0.65, blue: 1.0)

    public init(
        initialBuses: Set<MIDIBus> = Set(MIDIBus.allCases),
        onCancel: @escaping () -> Void,
        onConfirm: @escaping (Set<MIDIBus>) -> Void
    ) {
        self._selectedBuses = State(initialValue: initialBuses)
        self.onCancel = onCancel
        self.onConfirm = onConfirm
    }

    private var allSelected: Bool {
        selectedBuses.count == MIDIBus.allCases.count
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(accentBlue)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.09)))
                }
                .buttonStyle(.plain)

                Spacer()

                Text("Select Buses")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)

                Spacer()

                Button(action: {
                    onConfirm(selectedBuses)
                }) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(selectedBuses.isEmpty ? Color(white: 0.40) : .white)
                        .frame(width: 24, height: 24)
                        .background(
                            Circle()
                                .fill(selectedBuses.isEmpty ? Color.white.opacity(0.06) : accentBlue)
                        )
                }
                .buttonStyle(.plain)
                .disabled(selectedBuses.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(red: 0.13, green: 0.14, blue: 0.17))

            Divider().background(Color(white: 0.20))

            ScrollView(showsIndicators: true) {
                VStack(spacing: 0) {
                    ForEach(MIDIBus.allCases, id: \.self) { bus in
                        let isChecked = selectedBuses.contains(bus)
                        Button(action: {
                            if isChecked {
                                selectedBuses.remove(bus)
                            } else {
                                selectedBuses.insert(bus)
                            }
                        }) {
                            HStack {
                                Text(bus.rawValue)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(.white)
                                Spacer()
                                ZStack {
                                    Circle()
                                        .stroke(isChecked ? accentBlue : Color.white.opacity(0.35), lineWidth: 1.5)
                                        .frame(width: 16, height: 16)
                                    if isChecked {
                                        Circle()
                                            .fill(accentBlue)
                                            .frame(width: 16, height: 16)
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundColor(.white)
                                    }
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().background(Color(white: 0.16))
                    }
                }
            }
            .frame(maxHeight: 240)

            Divider().background(Color(white: 0.20))

            Button(action: {
                if allSelected {
                    selectedBuses.removeAll()
                } else {
                    selectedBuses = Set(MIDIBus.allCases)
                }
            }) {
                Text(allSelected ? "Deselect All" : "Select All")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(accentBlue)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(width: 240)
        .background(Color(red: 0.10, green: 0.11, blue: 0.13))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.85), radius: 24, x: 0, y: 10)
    }
}
