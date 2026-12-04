import SwiftUI
import AppKit

/// Compact Quick Settings popover for per-song actions and opening the full Settings sheet.
public struct SettingsMenuPopoverView: View {
    @ObservedObject var engine: MultitrackAudioEngine
    @ObservedObject private var updateManager = AppUpdateManager.shared
    @Binding var isPresented: Bool
    let onOpenBusses: () -> Void
    let onAddTracks: () -> Void
    let onOpenOfflineBounce: () -> Void
    let onOpenSettings: () -> Void
    let onStatus: (String) -> Void

    @State private var isZoomExpanded: Bool = false

    public init(
        engine: MultitrackAudioEngine,
        isPresented: Binding<Bool>,
        onOpenBusses: @escaping () -> Void,
        onAddTracks: @escaping () -> Void,
        onOpenOfflineBounce: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onStatus: @escaping (String) -> Void
    ) {
        self.engine = engine
        self._isPresented = isPresented
        self.onOpenBusses = onOpenBusses
        self.onAddTracks = onAddTracks
        self.onOpenOfflineBounce = onOpenOfflineBounce
        self.onOpenSettings = onOpenSettings
        self.onStatus = onStatus
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                Text("QUICK SETTINGS")
                    .font(.system(size: 11, weight: .black))
                    .foregroundColor(Color(white: 0.60))
                Spacer()
                Button(action: { isPresented = false }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(Color(white: 0.45))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider().background(Color(white: 0.20))

            VStack(alignment: .leading, spacing: 2) {
                // 1. Compact Inline Waveform Zoom
                HStack(spacing: 6) {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            isZoomExpanded.toggle()
                        }
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.magnifyingglass")
                                .font(.system(size: 12))
                                .foregroundColor(Color(white: 0.70))
                                .frame(width: 20)
                            Text("Waveform Zoom")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.white)
                            Image(systemName: isZoomExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(Color(white: 0.50))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    HStack(spacing: 4) {
                        Button(action: {
                            engine.waveformZoomScale = max(0.4, engine.waveformZoomScale - 0.25)
                            onStatus("Zoom: \(Int(engine.waveformZoomScale * 100))%")
                        }) {
                            Text("-")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                                .frame(width: 22, height: 22)
                                .background(Color(white: 0.18))
                                .cornerRadius(4)
                        }
                        .buttonStyle(.plain)

                        Text("\(Int(engine.waveformZoomScale * 100))%")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(.cyan)
                            .frame(width: 40, alignment: .center)

                        Button(action: {
                            engine.waveformZoomScale = min(4.0, engine.waveformZoomScale + 0.25)
                            onStatus("Zoom: \(Int(engine.waveformZoomScale * 100))%")
                        }) {
                            Text("+")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                                .frame(width: 22, height: 22)
                                .background(Color(white: 0.18))
                                .cornerRadius(4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                if isZoomExpanded {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                        let scales: [(String, CGFloat)] = [
                            ("50%", 0.5), ("75%", 0.75), ("100%", 1.0), ("125%", 1.25),
                            ("150%", 1.5), ("200%", 2.0), ("250%", 2.5), ("300%", 3.0)
                        ]
                        ForEach(scales, id: \.0) { item in
                            let isCur = abs(engine.waveformZoomScale - item.1) < 0.05
                            Button(action: {
                                engine.waveformZoomScale = item.1
                                onStatus("Zoom: \(item.0)")
                            }) {
                                Text(item.0)
                                    .font(.system(size: 10, weight: isCur ? .bold : .medium))
                                    .foregroundColor(isCur ? .black : .white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 4)
                                    .background(isCur ? Color.cyan : Color(white: 0.18))
                                    .cornerRadius(3)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                    .background(Color(red: 0.08, green: 0.09, blue: 0.10))
                    .cornerRadius(4)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
                }

                Divider()
                    .background(Color(white: 0.18))
                    .padding(.vertical, 4)

                // 2. Current Song Actions
                menuRow(icon: "plus.circle", title: "Add Tracks to Song...") {
                    isPresented = false
                    onAddTracks()
                }

                menuRow(icon: "arrow.up.arrow.down", title: "Auto-Sort Stems (MultiTracks Order)") {
                    isPresented = false
                    withAnimation(.easeInOut(duration: 0.2)) {
                        engine.autoSortTracks()
                        onStatus("Auto-sorted stems")
                    }
                }

                menuRow(icon: "waveform.badge.magnifyingglass", title: engine.isAutoLabelingSections ? "Listening to Guide Track..." : "Auto-Label Song Sections (From Guide)") {
                    isPresented = false
                    if !engine.isAutoLabelingSections {
                        engine.autoLabelSectionsFromGuide { _, message in
                            Task { @MainActor in
                                onStatus(message)
                            }
                        }
                    }
                }

                Divider()
                    .background(Color(white: 0.18))
                    .padding(.vertical, 4)

                // 3. Routing & Settings
                menuRow(icon: "slider.vertical.3", title: "Configure Buses, Routing, & MIDI...") {
                    isPresented = false
                    onOpenBusses()
                }

                Button(action: {
                    isPresented = false
                    onOpenSettings()
                }) {
                    HStack {
                        Image(systemName: "gearshape")
                            .font(.system(size: 12))
                            .foregroundColor(Color(white: 0.70))
                            .frame(width: 20)
                        Text("Settings...")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(Color(white: 0.90))
                        Spacer()
                        Text("⌘,")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(Color(white: 0.50))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider()
                    .background(Color(white: 0.18))
                    .padding(.vertical, 4)

                // 4. Software Updates
                Button(action: {
                    isPresented = false
                    updateManager.checkForUpdates(manual: true)
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: updateManager.isReadyToInstall ? "checkmark.circle.fill" : "arrow.down.app")
                            .font(.system(size: 12))
                            .foregroundColor(updateManager.isReadyToInstall ? Color(red: 0.25, green: 0.88, blue: 0.45) : (updateManager.availableRelease != nil ? .cyan : Color(white: 0.70)))
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Check for Updates...")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.white)
                            Text("PeanutButter v\(updateManager.currentVersion)")
                                .font(.system(size: 10.5))
                                .foregroundColor(Color(white: 0.55))
                        }
                        Spacer()
                        if updateManager.isReadyToInstall {
                            Text("Ready")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.black)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(red: 0.25, green: 0.88, blue: 0.45))
                                .cornerRadius(4)
                        } else if let rel = updateManager.availableRelease {
                            Text("v\(rel.displayVersion)")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.black)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.cyan)
                                .cornerRadius(4)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider()
                    .background(Color(white: 0.18))
                    .padding(.vertical, 4)

                // 5. Clear Stems (Destructive)
                Button(action: {
                    isPresented = false
                    engine.clearAllTracks()
                    onStatus("Cleared tracks")
                }) {
                    HStack {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .foregroundColor(Color(red: 0.98, green: 0.28, blue: 0.32))
                            .frame(width: 20)
                        Text("Clear Current Stems")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(Color(red: 0.98, green: 0.28, blue: 0.32))
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 4)
        }
        .frame(width: 285)
        .background(Color(red: 0.12, green: 0.13, blue: 0.15))
    }

    private func menuRow(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundColor(Color(white: 0.70))
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(Color(white: 0.90))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
