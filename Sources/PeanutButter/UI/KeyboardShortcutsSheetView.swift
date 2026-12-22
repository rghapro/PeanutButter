import SwiftUI

public struct KeyboardShortcutsSheetView: View {
    @Environment(\.dismiss) private var dismiss

    private let sectionColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    private let globalColumns = [
        GridItem(.flexible(), spacing: 20),
        GridItem(.flexible(), spacing: 20)
    ]

    private struct GlobalShortcutItem: Identifiable {
        let id: String
        let label: String
        let keys: [String]
    }

    private let globalShortcuts: [GlobalShortcutItem] = [
        GlobalShortcutItem(id: "play", label: "Play / Pause", keys: ["Space"]),
        GlobalShortcutItem(id: "rtz", label: "Return to Zero", keys: ["R"]),
        GlobalShortcutItem(id: "pad", label: "Toggle Pad Player", keys: ["P"]),
        GlobalShortcutItem(id: "fade", label: "Fade Out / In", keys: ["F"]),
        GlobalShortcutItem(id: "loop", label: "Loop Section 1x / Infinite", keys: ["L", "I"]),
        GlobalShortcutItem(id: "views", label: "Setlist / Buses / Builder", keys: ["S", "B", "E"]),
        GlobalShortcutItem(id: "undo", label: "Undo / Redo", keys: ["⌘Z", "⌘⇧Z"]),
        GlobalShortcutItem(id: "zoom", label: "Zoom Timeline In / Out", keys: ["⌘+", "⌘-"]),
        GlobalShortcutItem(id: "help", label: "Open Keyboard Shortcuts", keys: ["⌘/"])
    ]

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            // Header matching SettingsSheetView
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 13))
                        .foregroundColor(.cyan)
                    Text("Keyboard Shortcuts")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                }
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color(red: 0.10, green: 0.11, blue: 0.13))

            Divider().background(Color(white: 0.18))

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Song Sections Live Tap-Along
                    VStack(alignment: .leading, spacing: 8) {
                        sectionTitleRow(
                            "Song Sections Live Tap-Along",
                            hint: "Edit -> Song Sections (overrides single-letter globals)"
                        )
                        settingsCard {
                            LazyVGrid(columns: sectionColumns, alignment: .leading, spacing: 8) {
                                ForEach(LiveSectionTapPreset.allPresets) { preset in
                                    HStack(spacing: 7) {
                                        ZStack {
                                            if preset.isMarker {
                                                Circle()
                                                    .strokeBorder(preset.color, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                                                    .frame(width: 19, height: 19)
                                            } else {
                                                Circle()
                                                    .strokeBorder(preset.color, lineWidth: 1.5)
                                                    .frame(width: 19, height: 19)
                                            }
                                            Text(preset.abbreviation)
                                                .font(.system(size: 7.5, weight: .black))
                                                .foregroundColor(.white)
                                        }
                                        HStack(spacing: 3) {
                                            Text(preset.baseName)
                                                .font(.system(size: 12))
                                                .foregroundColor(Color(white: 0.90))
                                                .lineLimit(1)
                                            if preset.autoNumber {
                                                Text("(auto #)")
                                                    .font(.system(size: 10))
                                                    .foregroundColor(Color(white: 0.56))
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer(minLength: 4)
                                        keycapBadge(preset.hotkey)
                                    }
                                }
                            }

                            Divider().background(Color(white: 0.20))

                            VStack(alignment: .leading, spacing: 4) {
                                Text("Auto-numbering: Verse, Chorus, Bridge, and Marker auto-number sequentially (Verse 1, Chorus 1, Bridge 1, Marker 1). Pressing a key on an already-labeled bar relabels it in place.")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(white: 0.62))
                                Text("Snap modes: Use Nearest Bar when listening to the music, or Next Bar when tapping on Guide voice count-ins (pressing C during \"Chorus, 2, 3, 4\" snaps forward to the next downbeat).")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color(white: 0.62))
                            }
                        }
                    }

                    // 2. MIDI Cues Tap-Along (N only, no Space row)
                    VStack(alignment: .leading, spacing: 8) {
                        sectionTitleRow("MIDI Cues Tap-Along", hint: "MIDI Cues mode")
                        settingsCard {
                            shortcutRow("Stamp next cue (1/8th note)", keys: ["N"])
                            Divider().background(Color(white: 0.20))
                            Text("Uses the armed Tap-Along Bus (default: Lyrics). Auto-increments velocity and prevents duplicate collision inside the same bus without affecting other buses.")
                                .font(.system(size: 11))
                                .foregroundColor(Color(white: 0.62))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    // 3. Transport & Global
                    VStack(alignment: .leading, spacing: 8) {
                        sectionTitleRow("Transport & Global", hint: "Always active")
                        settingsCard {
                            LazyVGrid(columns: globalColumns, alignment: .leading, spacing: 7) {
                                ForEach(globalShortcuts) { item in
                                    shortcutRow(item.label, keys: item.keys)
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }
        }
        .frame(width: 680, height: 530)
        .background(Color(red: 0.12, green: 0.13, blue: 0.15))
    }

    private func sectionTitleRow(_ title: String, hint: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(.white)
            Spacer()
            Text(hint)
                .font(.system(size: 11))
                .foregroundColor(Color(white: 0.56))
        }
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.16))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(white: 0.22), lineWidth: 1)
        )
    }

    private func shortcutRow(_ label: String, keys: [String]) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(Color(white: 0.90))
                .lineLimit(1)
            Spacer(minLength: 6)
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    keycapBadge(key)
                }
            }
        }
    }

    private func keycapBadge(_ key: String) -> some View {
        Text(key)
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundColor(Color(white: 0.94))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .frame(minWidth: 22)
            .background(Color(white: 0.11))
            .cornerRadius(4)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color(white: 0.24), lineWidth: 1)
            )
    }
}
