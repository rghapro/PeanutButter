import SwiftUI

/// Popover for adding or editing an Automation point, matching MultiTracks Playback Photo 1
public struct AddAutomationPopoverView: View {
    @ObservedObject var engine: MultitrackAudioEngine
    let targetTime: TimeInterval
    var editingPoint: AutomationPoint? = nil
    let onDismiss: () -> Void
    
    @State private var name: String
    @State private var transitionBeats: Int
    @State private var descriptionText: String
    
    public init(
        engine: MultitrackAudioEngine,
        targetTime: TimeInterval,
        editingPoint: AutomationPoint? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.engine = engine
        self.targetTime = targetTime
        self.editingPoint = editingPoint
        self.onDismiss = onDismiss
        
        let initialName = editingPoint?.name ?? "Automation \(engine.currentSong.automationPoints.count + 1)"
        let initialBeats = editingPoint?.transitionBeats ?? 0
        let initialDesc = editingPoint?.descriptionText ?? ""
        
        self._name = State(initialValue: initialName)
        self._transitionBeats = State(initialValue: initialBeats)
        self._descriptionText = State(initialValue: initialDesc)
    }
    
    private var maxBeats: Int {
        let num = max(1, engine.currentSong.timeSignatureNumerator)
        return 4 * num
    }
    
    private func labelForBeats(_ beats: Int) -> String {
        if beats == 0 {
            return "Instant"
        } else if beats == 1 {
            return "1 Beat"
        } else {
            let num = max(1, engine.currentSong.timeSignatureNumerator)
            if beats % num == 0 {
                let bars = beats / num
                return "\(beats) Beats (\(bars) Bar\(bars > 1 ? "s" : ""))"
            } else {
                return "\(beats) Beats"
            }
        }
    }
    
    private var liveEditingPoint: AutomationPoint? {
        guard let ep = editingPoint else { return nil }
        return engine.currentSong.automationPoints.first(where: { $0.id == ep.id })
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header Bar
            HStack {
                Button("Cancel") {
                    onDismiss()
                }
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .regular))
                .foregroundColor(Color(red: 0.20, green: 0.65, blue: 0.95))
                
                Spacer()
                
                Text(editingPoint != nil ? "Edit Automation" : "Add Automation")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                
                Spacer()
                
                Button(editingPoint != nil ? "Done" : "Add") {
                    saveAndDismiss()
                }
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(red: 0.20, green: 0.65, blue: 0.95))
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)
            
            Divider()
                .background(Color(white: 0.22))
            
            // Name Row
            HStack {
                Text("Name")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white)
                
                Spacer()
                
                RightAlignedTextField("Automation Name", text: $name, fontSize: 13, textColor: NSColor(white: 0.85, alpha: 1.0))
                    .frame(maxWidth: 160)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            
            Divider()
                .background(Color(white: 0.22))
            
            // Transition Length Row
            HStack {
                Text("Transition Length")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white)
                
                Spacer()
                
                Menu {
                    Button("Instant") {
                        transitionBeats = 0
                    }
                    Divider()
                    ForEach(1...maxBeats, id: \.self) { b in
                        Button(labelForBeats(b)) {
                            transitionBeats = b
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(labelForBeats(transitionBeats))
                            .font(.system(size: 13, weight: .regular))
                            .foregroundColor(Color(white: 0.70))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(Color(white: 0.50))
                    }
                }
                .menuStyle(.borderlessButton)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            
            Divider()
                .background(Color(white: 0.22))
            
            // Description Field
            VStack(alignment: .leading, spacing: 6) {
                Text("Description")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white)
                
                ZStack(alignment: .topLeading) {
                    if descriptionText.isEmpty {
                        Text("Enter Description Here")
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundColor(Color(white: 0.35))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .allowsHitTesting(false)
                    }
                    
                    TextField("", text: $descriptionText, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundColor(.white)
                        .lineLimit(3, reservesSpace: true)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                }
                .frame(minHeight: 56, alignment: .topLeading)
                .background(Color(white: 0.10))
                .cornerRadius(4)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color(white: 0.20), lineWidth: 0.8)
                )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            
            // Recorded Changes Section (live-synced with Undo/Redo & mixer edits)
            if let ep = liveEditingPoint {
                let recordedItems = engine.recordedAutomationItems(for: ep.id)
                Divider()
                    .background(Color(white: 0.22))
                
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("RECORDED CHANGES")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.5)
                            .foregroundColor(Color(white: 0.52))
                        Spacer()
                        Text("\(recordedItems.count)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(Color(white: 0.72))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.white.opacity(0.10))
                            .clipShape(Capsule())
                    }
                    
                    if recordedItems.isEmpty {
                        Text("No changes recorded yet")
                            .font(.system(size: 11))
                            .foregroundColor(Color(white: 0.45))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.white.opacity(0.03))
                            .cornerRadius(6)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                    .foregroundColor(Color.white.opacity(0.12))
                            )
                    } else {
                        let listContent = VStack(spacing: 4) {
                            ForEach(recordedItems) { item in
                                AutomationRecordedItemRow(item: item) {
                                    engine.removeAutomationItem(item.kind, from: ep.id)
                                }
                            }
                        }
                        if recordedItems.count > 5 {
                            ScrollView(.vertical, showsIndicators: true) {
                                listContent
                            }
                            .frame(maxHeight: 158)
                        } else {
                            listContent
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            
            // Delete Cue Option (visible once a cue has been placed / when editing an existing cue)
            if let ep = liveEditingPoint ?? editingPoint {
                Divider()
                    .background(Color(white: 0.22))
                
                Button(action: {
                    engine.removeAutomationPoint(id: ep.id)
                    onDismiss()
                }) {
                    HStack {
                        Spacer()
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                        Text("Delete Cue")
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                    }
                    .foregroundColor(Color(red: 0.98, green: 0.25, blue: 0.30))
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            
            Divider()
                .background(Color(white: 0.22))
            
            // Footer Helper Text
            Text("Move any highlighted fader, mute, pad, or bus control to record changes at this marker.")
                .font(.system(size: 10.5, weight: .regular))
                .foregroundColor(Color(white: 0.52))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
        .frame(width: 290)
        .background(Color(red: 0.13, green: 0.14, blue: 0.16))
    }
    
    private func saveAndDismiss() {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "Automation 1" : cleanName
        
        if let ep = editingPoint {
            if engine.currentSong.automationPoints.contains(where: { $0.id == ep.id }) {
                engine.updateAutomationPoint(
                    id: ep.id,
                    name: finalName,
                    transitionBeats: transitionBeats,
                    descriptionText: descriptionText
                )
            }
        } else {
            let _ = engine.addAutomationPoint(
                name: finalName,
                time: targetTime,
                transitionBeats: transitionBeats,
                descriptionText: descriptionText
            )
        }
        onDismiss()
    }
}

private struct AutomationRecordedItemRow: View {
    let item: AutomationRecordedItem
    let onRemove: () -> Void

    @State private var isHovered: Bool = false
    @State private var isHoveringRemove: Bool = false

    private var tagForeground: Color {
        switch item.tag {
        case "Pad":
            return Color(red: 0.53, green: 0.94, blue: 0.67)
        case "MIDI":
            return Color(red: 0.58, green: 0.77, blue: 0.99)
        default:
            return Color.white.opacity(0.65)
        }
    }

    private var tagBackground: Color {
        switch item.tag {
        case "Pad":
            return Color(red: 0.29, green: 0.87, blue: 0.50).opacity(0.14)
        case "MIDI":
            return Color(red: 0.23, green: 0.51, blue: 0.96).opacity(0.18)
        default:
            return Color.white.opacity(0.09)
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            HStack(spacing: 5) {
                Text(item.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                if let tag = item.tag {
                    Text(tag.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.3)
                        .foregroundColor(tagForeground)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(tagBackground)
                        .cornerRadius(3)
                        .fixedSize()
                }

                Text(item.detail)
                    .font(.system(size: 11))
                    .foregroundColor(Color.white.opacity(0.62))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundColor(isHoveringRemove ? Color(red: 1.0, green: 0.42, blue: 0.45) : Color.white.opacity(0.45))
                    .frame(width: 20, height: 20)
                    .background(isHoveringRemove ? Color(red: 0.98, green: 0.25, blue: 0.30).opacity(0.20) : Color.clear)
                    .cornerRadius(4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHoveringRemove = $0 }
            .help("Remove \(item.title) (\(item.detail)) from this cue")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.white.opacity(isHovered ? 0.07 : 0.04))
        .cornerRadius(5)
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
        .onHover { isHovered = $0 }
    }
}
