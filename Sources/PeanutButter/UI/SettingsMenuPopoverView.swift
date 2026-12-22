import SwiftUI
import AppKit

/// Compact Quick Settings popover for per-song actions and opening the full Settings sheet.
public struct SettingsMenuPopoverView: View {
    @ObservedObject var engine: MultitrackAudioEngine
    @ObservedObject private var remoteServer: RemoteControlServer
    @ObservedObject private var updateManager = AppUpdateManager.shared
    @Binding var isPresented: Bool
    let onOpenBusses: () -> Void
    let onAddTracks: () -> Void
    let onOpenOfflineBounce: () -> Void
    let onOpenSettings: () -> Void
    let onStatus: (String) -> Void

    @State private var isZoomExpanded: Bool = false
    @State private var showRemoteCopiedCheck: Bool = false
    @State private var showRemoteSavedCheck: Bool = false
    @State private var showSyncSavedCheck: Bool = false
    @FocusState private var isRemotePasswordFocused: Bool
    @FocusState private var isChartsPasscodeFocused: Bool

    public init(
        engine: MultitrackAudioEngine,
        isPresented: Binding<Bool>,
        onOpenBusses: @escaping () -> Void,
        onAddTracks: @escaping () -> Void = {},
        onOpenOfflineBounce: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onStatus: @escaping (String) -> Void
    ) {
        self.engine = engine
        self._remoteServer = ObservedObject(wrappedValue: engine.remoteServer)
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
                        isZoomExpanded.toggle()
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
                        }) {
                            Text("+")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundColor(.white)
                                .frame(width: 22, height: 22)
                                .background(Color(white: 0.18))
                                .cornerRadius(4)
                        }
                        .buttonStyle(.plain)

                        let isDefaultZoom = abs(engine.waveformZoomScale - 1.0) < 0.01
                        Button(action: {
                            engine.waveformZoomScale = 1.0
                        }) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(isDefaultZoom ? Color(white: 0.35) : .cyan)
                                .frame(width: 22, height: 22)
                                .background(Color(white: 0.18))
                                .cornerRadius(4)
                        }
                        .buttonStyle(.plain)
                        .disabled(isDefaultZoom)
                        .help("Reset waveform zoom to 100%")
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

                // 2. PeanutButter Remote & Jelly Charts Sync
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "wifi")
                            .font(.system(size: 12))
                            .foregroundColor(engine.isRemoteControlEnabled ? Color(red: 0.25, green: 0.90, blue: 0.45) : Color(white: 0.70))
                            .frame(width: 20)
                        Text("PeanutButter Remote")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(.white)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { engine.isRemoteControlEnabled },
                            set: { val in
                                engine.setRemoteControlEnabled(val)
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(SwitchToggleStyle(tint: Color(red: 0.25, green: 0.90, blue: 0.45)))
                        .controlSize(.mini)
                    }

                    if engine.isRemoteControlEnabled {
                        VStack(alignment: .leading, spacing: 6) {
                            if let err = remoteServer.lastError, !err.isEmpty {
                                Text("Error: \(err)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(Color(red: 0.98, green: 0.35, blue: 0.38))
                            } else {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(remoteServer.localURLString.isEmpty ? "Starting server..." : remoteServer.localURLString)
                                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                            .foregroundColor(Color(red: 0.28, green: 0.75, blue: 0.98))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Spacer()
                                        if !remoteServer.localURLString.isEmpty {
                                            Button(action: {
                                                NSPasteboard.general.clearContents()
                                                NSPasteboard.general.setString(remoteServer.localURLString, forType: .string)
                                                flashRemoteCopiedCheck()
                                            }) {
                                                Group {
                                                    if showRemoteCopiedCheck {
                                                        Image(systemName: "checkmark")
                                                            .font(.system(size: 9.5, weight: .bold))
                                                            .foregroundColor(Color(red: 0.25, green: 0.90, blue: 0.45))
                                                    } else {
                                                        Text("Copy")
                                                            .font(.system(size: 9.5, weight: .bold))
                                                            .foregroundColor(.cyan)
                                                    }
                                                }
                                                .frame(width: 42, height: 18)
                                                .background(Color.cyan.opacity(0.16))
                                                .cornerRadius(3)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }

                                    Text("\(remoteServer.connectedClientCount) connected")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(Color(white: 0.58))
                                    if remoteServer.isUsingFallbackInterface {
                                        Text("Fallback: Automatic (\(remoteServer.preferredInterfaceFallbackLabel) unplugged)")
                                            .font(.system(size: 10))
                                            .foregroundColor(.orange)
                                    } else if let bound = remoteServer.activeBoundInterfaceLabel {
                                        Text("Interface: \(bound)")
                                            .font(.system(size: 10))
                                            .foregroundColor(Color(white: 0.55))
                                    }
                                }
                            }

                            Toggle("Require Remote Password", isOn: $remoteServer.isPasswordRequired)
                                .toggleStyle(.checkbox)
                                .font(.system(size: 11.5))
                                .foregroundColor(Color(white: 0.88))

                            if remoteServer.isPasswordRequired {
                                HStack(spacing: 6) {
                                    SecureField(
                                        remoteServer.hasConfiguredPassword && remoteServer.remotePassword.isEmpty
                                            ? "••••••••"
                                            : "Remote Password...",
                                        text: $remoteServer.remotePassword
                                    )
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))
                                    .overlay(alignment: .trailing) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 11.5))
                                            .foregroundColor(Color(red: 0.25, green: 0.90, blue: 0.45))
                                            .padding(.trailing, 5)
                                            .opacity(showRemoteSavedCheck ? 1 : 0)
                                            .allowsHitTesting(false)
                                    }
                                    .focused($isRemotePasswordFocused)
                                    .onSubmit {
                                        let hadText = !remoteServer.remotePassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        remoteServer.commitPendingPassword()
                                        if hadText { flashRemoteSavedCheck() }
                                    }
                                    .onChange(of: isRemotePasswordFocused) { focused in
                                        if !focused {
                                            remoteServer.commitPendingPassword()
                                        }
                                    }

                                    Button("Save") {
                                        isRemotePasswordFocused = false
                                        remoteServer.commitPendingPassword()
                                        flashRemoteSavedCheck()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                    .disabled(remoteServer.remotePassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                    Button("Clear") {
                                        isRemotePasswordFocused = false
                                        remoteServer.clearPassword()
                                    }
                                    .controlSize(.small)
                                    .disabled(!remoteServer.hasConfiguredPassword)
                                }
                            }
                        }
                        .padding(.leading, 26)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "music.note.list")
                            .font(.system(size: 12))
                            .foregroundColor(engine.isJellyChartsSyncEnabled ? Color.cyan : Color(white: 0.70))
                            .frame(width: 20)
                        Text("Jelly Charts Sync")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(.white)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { engine.isJellyChartsSyncEnabled },
                            set: { val in
                                engine.setJellyChartsSyncEnabled(val)
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(SwitchToggleStyle(tint: Color.cyan))
                        .controlSize(.mini)
                    }

                    if engine.isJellyChartsSyncEnabled {
                        VStack(alignment: .leading, spacing: 6) {
                            if let err = remoteServer.lastError, !err.isEmpty {
                                Text("Error: \(err)")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(Color(red: 0.98, green: 0.35, blue: 0.38))
                            } else {
                                Text("\(remoteServer.connectedChartsClientCount) connected")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(Color(white: 0.58))
                                if remoteServer.isUsingFallbackInterface {
                                    Text("Fallback: Automatic (\(remoteServer.preferredInterfaceFallbackLabel) unplugged)")
                                        .font(.system(size: 10))
                                        .foregroundColor(.orange)
                                } else if let bound = remoteServer.activeBoundInterfaceLabel {
                                    Text("Interface: \(bound)")
                                        .font(.system(size: 10))
                                        .foregroundColor(Color(white: 0.55))
                                }
                            }

                            Toggle("Require Sync Password", isOn: $remoteServer.isChartsPasscodeRequired)
                                .toggleStyle(.checkbox)
                                .font(.system(size: 11.5))
                                .foregroundColor(Color(white: 0.88))

                            if remoteServer.isChartsPasscodeRequired {
                                HStack(spacing: 6) {
                                    SecureField(
                                        remoteServer.hasConfiguredChartsPasscode && remoteServer.chartsPasscode.isEmpty
                                            ? "••••••••"
                                            : "Sync Password...",
                                        text: $remoteServer.chartsPasscode
                                    )
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11))
                                    .overlay(alignment: .trailing) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 11.5))
                                            .foregroundColor(Color(red: 0.25, green: 0.90, blue: 0.45))
                                            .padding(.trailing, 5)
                                            .opacity(showSyncSavedCheck ? 1 : 0)
                                            .allowsHitTesting(false)
                                    }
                                    .focused($isChartsPasscodeFocused)
                                    .onSubmit {
                                        let hadText = !remoteServer.chartsPasscode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        remoteServer.commitPendingChartsPasscode()
                                        if hadText { flashSyncSavedCheck() }
                                    }
                                    .onChange(of: isChartsPasscodeFocused) { focused in
                                        if !focused {
                                            remoteServer.commitPendingChartsPasscode()
                                        }
                                    }

                                    Button("Save") {
                                        isChartsPasscodeFocused = false
                                        remoteServer.commitPendingChartsPasscode()
                                        flashSyncSavedCheck()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                    .disabled(remoteServer.chartsPasscode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                    Button("Clear") {
                                        isChartsPasscodeFocused = false
                                        remoteServer.clearChartsPasscode()
                                    }
                                    .controlSize(.small)
                                    .disabled(!remoteServer.hasConfiguredChartsPasscode)
                                }
                            }
                        }
                        .padding(.leading, 26)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                Divider()
                    .background(Color(white: 0.18))
                    .padding(.vertical, 4)

                // 3. Routing & Settings
                menuRow(icon: "slider.vertical.3", title: "Configure Buses, Routing & MIDI...") {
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
            }
            .padding(.vertical, 4)
        }
        .frame(width: 315, alignment: .top)
        .fixedSize(horizontal: true, vertical: true)
        .background(Color(red: 0.12, green: 0.13, blue: 0.15))
        .presentationBackground(Color(red: 0.12, green: 0.13, blue: 0.15))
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

    private func flashRemoteCopiedCheck() {
        showRemoteCopiedCheck = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation(.easeOut(duration: 0.25)) { showRemoteCopiedCheck = false }
        }
    }

    private func flashRemoteSavedCheck() {
        showRemoteSavedCheck = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation(.easeOut(duration: 0.35)) { showRemoteSavedCheck = false }
        }
    }

    private func flashSyncSavedCheck() {
        showSyncSavedCheck = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            withAnimation(.easeOut(duration: 0.35)) { showSyncSavedCheck = false }
        }
    }
}
