import SwiftUI
import AppKit
import AVFoundation

/// Full-screen Pad Player UI modeled directly on MultiTracks Playback (Photo 1 & Photo 2)
public struct PadPlayerView: View {
    @ObservedObject var engine: MultitrackAudioEngine
    @ObservedObject private var padPlayer: PadPlayerEngine
    @ObservedObject private var padLibrary = PadLibraryManager.shared
    
    @State private var isPadsPopoverPresented: Bool = false
    @State private var isUploadingPad: Bool = false
    @State private var padFaderDragState = VerticalFaderDragState()
    
    // Key layout order matching MultiTracks Playback exactly (2 rows x 6 columns)
    private let topRowKeys = ["Db", "Eb", "Gb", "Ab", "Bb", "B"]
    private let bottomRowKeys = ["C", "D", "E", "F", "G", "A"]
    
    public init(engine: MultitrackAudioEngine) {
        self.engine = engine
        self._padPlayer = ObservedObject(wrappedValue: engine.padPlayer)
    }
    
    private var displayedPack: PadSoundPack {
        let targetId = (padPlayer.isPlaying ? padPlayer.activePackId : nil) ?? engine.manualPadPackId ?? engine.currentSong.padPresetId ?? padPlayer.activePackId ?? padLibrary.activePackId
        return padLibrary.availablePacks.first(where: { $0.id == targetId }) ?? padLibrary.activePack
    }
    
    private var padBus: AudioBus? {
        engine.busses.first(where: { $0.name.lowercased() == "pad" })
    }
    
    public var body: some View {
        HStack(spacing: 0) {
            // 1. Left Dedicated Pad Channel Strip (Photo 1)
            padChannelStrip
                .frame(width: 76)
                .background(Color(red: 0.08, green: 0.09, blue: 0.10))
            
            Divider()
                .background(Color(white: 0.18))
            
            // 2. Main Pad Player Center Grid
            VStack(spacing: 14) {
                Spacer(minLength: 10)
                
                // Top Header Row: Active Pad Card (Columns 1-5) & LINK Button (Column 6)
                GeometryReader { geo in
                    let totalWidth = min(geo.size.width - 40, 780)
                    let spacing: CGFloat = 10
                    let colWidth = (totalWidth - (spacing * 5)) / 6
                    let cardWidth = (colWidth * 5) + (spacing * 4)
                    
                    VStack(spacing: 12) {
                        HStack(spacing: spacing) {
                            // Active Pad Pack Display Button
                            Button(action: {
                                isPadsPopoverPresented = true
                            }) {
                                HStack(spacing: 10) {
                                    // Artwork thumbnail
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 5)
                                            .fill(
                                                LinearGradient(
                                                    colors: [
                                                        Color(red: 0.35, green: 0.25, blue: 0.55),
                                                        Color(red: 0.15, green: 0.45, blue: 0.65)
                                                    ],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                            .frame(width: 32, height: 32)
                                        
                                        Image(systemName: "waveform.badge.magnifyingglass")
                                            .font(.system(size: 14))
                                            .foregroundColor(.white.opacity(0.85))
                                    }
                                    
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(displayedPack.name)
                                            .font(.system(size: 12.5, weight: .bold))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                        Text(displayedPack.subtitle)
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundColor(Color(white: 0.55))
                                            .lineLimit(1)
                                    }
                                    
                                    Spacer()
                                    
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(Color(white: 0.45))
                                }
                                .padding(.horizontal, 10)
                                .frame(width: cardWidth, height: 42)
                                .background(Color(white: 0.13))
                                .cornerRadius(6)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(engine.isAutomationHighlightActive ? Color(red: 0.25, green: 0.88, blue: 0.45) : Color(white: 0.20), lineWidth: engine.isAutomationHighlightActive ? 1.2 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .popover(isPresented: $isPadsPopoverPresented, arrowEdge: .trailing) {
                                AmbientPadsPopoverView(
                                    engine: engine,
                                    padLibrary: padLibrary,
                                    onDismiss: { isPadsPopoverPresented = false }
                                )
                            }
                            
                            // LINK Button
                            Button(action: {
                                engine.togglePadLink()
                                if engine.isEditAutomationMode {
                                    engine.recordAutomationPadLinked(engine.isPadLinked)
                                }
                            }) {
                                Text("LINK")
                                    .font(.system(size: 11, weight: .black))
                                    .foregroundColor(engine.isPadLinked ? Color(red: 0.25, green: 0.90, blue: 0.45) : Color.white.opacity(0.40))
                                    .frame(width: colWidth, height: 42)
                                    .background(Color(white: 0.13))
                                    .cornerRadius(6)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(engine.isAutomationHighlightActive ? Color(red: 0.25, green: 0.88, blue: 0.45) : (engine.isPadLinked ? Color(red: 0.25, green: 0.90, blue: 0.45).opacity(0.8) : Color(white: 0.20)), lineWidth: engine.isAutomationHighlightActive ? 1.2 : 1)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help("Toggle Pad Link")
                        }
                        .frame(width: totalWidth)
                        
                        // 12 Keys Grid (2 rows x 6 columns)
                        VStack(spacing: spacing) {
                            // Row 1: Db, Eb, Gb, Ab, Bb, B
                            HStack(spacing: spacing) {
                                ForEach(topRowKeys, id: \.self) { key in
                                    padKeyButton(key: key, width: colWidth)
                                }
                            }
                            .frame(width: totalWidth)
                            
                            // Row 2: C, D, E, F, G, A
                            HStack(spacing: spacing) {
                                ForEach(bottomRowKeys, id: \.self) { key in
                                    padKeyButton(key: key, width: colWidth)
                                }
                            }
                            .frame(width: totalWidth)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
                
                Spacer(minLength: 14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(red: 0.11, green: 0.12, blue: 0.14))
        }
    }
    
    // MARK: - Key Square Button
    
    private func padKeyButton(key: String, width: CGFloat) -> some View {
        let isCurrentKey = (engine.currentPadKey == key)
        let isActive = engine.isPadActive && isCurrentKey
        let lockedSongKey = engine.linkedSongPadKey
        let isKeyLockedOut = engine.isPadKeyLockedToSong && lockedSongKey != key
        let isLockedSongKey = engine.isPadKeyLockedToSong && lockedSongKey == key

        return Button(action: {
            if engine.isPadActive && isCurrentKey {
                engine.stopPadPlayer()
                if engine.isEditAutomationMode {
                    engine.recordAutomationPadActive(false)
                }
            } else {
                engine.startPadPlayer(key: key)
                if engine.isEditAutomationMode {
                    engine.recordAutomationPadActive(true)
                    engine.recordAutomationPadKey(key)
                }
            }
        }) {
            ZStack {
                RoundedRectangle(cornerRadius: 7)
                    .fill(isActive ? Color(red: 0.16, green: 0.32, blue: 0.22) : Color(white: 0.13))
                
                Text(key)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(isActive ? Color(red: 0.25, green: 0.95, blue: 0.50) : .white)

                if isLockedSongKey {
                    Image(systemName: "link")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(isActive ? Color(red: 0.25, green: 0.95, blue: 0.50) : Color(white: 0.65))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(6)
                }
            }
            .frame(width: width, height: max(60, width * 0.72))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(
                        engine.isAutomationHighlightActive ? Color(red: 0.25, green: 0.88, blue: 0.45) : (isActive ? Color(red: 0.25, green: 0.90, blue: 0.45) : (isLockedSongKey ? Color(red: 0.25, green: 0.90, blue: 0.45).opacity(0.45) : Color(white: 0.19))),
                        lineWidth: (engine.isAutomationHighlightActive || isActive) ? 1.4 : 1.0
                    )
            )
            .shadow(color: isActive ? Color.green.opacity(0.2) : Color.clear, radius: 4)
        }
        .buttonStyle(.plain)
        .disabled(isKeyLockedOut)
        .opacity(isKeyLockedOut ? 0.32 : 1.0)
        .help(isKeyLockedOut ? "Locked to song key (\(lockedSongKey ?? "")) while playing with LINK enabled" : "Play pad in key of \(key)")
    }
    
    // MARK: - Left Channel Strip
    
    private var padChannelStrip: some View {
        VStack(spacing: 8) {
            // Solo Button
            Button(action: {
                engine.padChannelSoloed.toggle()
                engine.updateMatrix()
                engine.markSessionChanged()
            }) {
                ZStack {
                    Circle()
                        .fill(engine.padChannelSoloed ? Color(red: 0.98, green: 0.72, blue: 0.12) : Color(white: 0.18))
                        .frame(width: 24, height: 24)
                    
                    Text("S")
                        .font(.system(size: 11, weight: .black))
                        .foregroundColor(engine.padChannelSoloed ? .black : Color(white: 0.6))
                }
            }
            .buttonStyle(.plain)
            .help("Solo Pad Channel")
            
            // Pan Slider
            PanBalanceControlView(
                pan: Binding(
                    get: { engine.padChannelPan },
                    set: { newVal in
                        engine.padChannelPan = newVal
                        engine.updateMatrix()
                    }
                ),
                isAutomationMode: engine.isAutomationHighlightActive,
                onCommit: {
                    engine.markSessionChanged()
                    if engine.isEditAutomationMode {
                        engine.recordAutomationPadPan(engine.padChannelPan)
                    }
                }
            )
            .frame(width: 60)
            
            // Fader Area
            GeometryReader { faderGeo in
                let slotHeight = faderGeo.size.height
                let capHeight: CGFloat = 34
                let capWidth: CGFloat = 42
                let travel = max(10, slotHeight - capHeight)
                let volume = CGFloat(engine.padChannelVolume)
                let currentY = (1.0 - volume) * travel + (capHeight / 2)
                let slotWidth = capWidth + 18
                
                ZStack {
                    // Center Groove
                    Rectangle()
                        .fill(Color(white: 0.06))
                        .frame(width: 3, height: slotHeight)
                    
                    // Ticks
                    faderTicks(slotHeight: slotHeight)
                        .drawingGroup()
                    
                    // Stereo VU Meter LED bars (driven by padPlayer.meter)
                    StereoVUMeterPairView(meter: engine.padPlayer.meter, isMuted: engine.padChannelMuted)
                        .frame(width: 14, height: slotHeight - 8)
                        .allowsHitTesting(false)
                    
                    // Fader Cap (matches rest of the app)
                    ZStack {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(
                                LinearGradient(
                                    gradient: Gradient(colors: [
                                        Color(white: 0.32),
                                        Color(white: 0.20),
                                        Color(white: 0.14)
                                    ]),
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: capWidth, height: capHeight)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3)
                                    .stroke(engine.isAutomationHighlightActive ? Color(red: 0.25, green: 0.88, blue: 0.45) : Color(white: 0.38), lineWidth: engine.isAutomationHighlightActive ? 1.2 : 0.7)
                            )
                            .shadow(color: Color.black.opacity(0.7), radius: 3, x: 0, y: 2)
                        
                        Rectangle()
                            .fill(engine.padChannelMuted ? Color(white: 0.38) : Color.white)
                            .frame(width: capWidth - 6, height: 2)
                    }
                    .position(x: slotWidth / 2, y: currentY)
                    .allowsHitTesting(false)
                }
                .frame(width: slotWidth, height: slotHeight)
                .position(x: faderGeo.size.width / 2, y: slotHeight / 2)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            switch padFaderDragState.handleChanged(
                                startLocation: value.startLocation,
                                currentLocation: value.location,
                                currentVolume: engine.padChannelVolume,
                                slotWidth: slotWidth,
                                slotHeight: slotHeight,
                                capWidth: capWidth,
                                capHeight: capHeight,
                                travel: travel,
                                isCommandDown: NSEvent.isCommandKeyDown
                            ) {
                            case .none:
                                break
                            case .resetToDefault:
                                engine.padChannelVolume = 0.80
                                engine.updateMatrix()
                                engine.markSessionChanged()
                                if engine.isEditAutomationMode {
                                    engine.recordAutomationPadVolume(engine.padChannelVolume)
                                }
                            case .setLiveVolume(let norm):
                                engine.padChannelVolume = norm
                                engine.updateMatrix()
                            }
                        }
                        .onEnded { value in
                            if case .commitVolume(let finalNorm) = padFaderDragState.handleEnded(
                                startLocation: value.startLocation,
                                endLocation: value.location,
                                capHeight: capHeight,
                                slotHeight: slotHeight,
                                travel: travel
                            ) {
                                engine.padChannelVolume = finalNorm
                                engine.updateMatrix()
                                engine.markSessionChanged()
                                if engine.isEditAutomationMode {
                                    engine.recordAutomationPadVolume(engine.padChannelVolume)
                                }
                            }
                        }
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            
            // Bottom Label: "Pad ▸" (Click to Mute/Unmute — white when active, greyed out when muted)
            let anySoloed = engine.tracks.contains(where: { $0.isSoloed }) || engine.padChannelSoloed
            let isEffectivelyMuted = anySoloed ? !engine.padChannelSoloed : engine.padChannelMuted
            let isPadAutoHighlighted = engine.isAutomationHighlightActive || engine.isPadAutomated
            let autoGreen = Color(red: 0.25, green: 0.88, blue: 0.45)
            let padTitleColor = isPadAutoHighlighted
                ? (isEffectivelyMuted ? autoGreen.opacity(0.65) : autoGreen)
                : (isEffectivelyMuted ? Color(white: 0.38) : Color.white)
            Button(action: {
                engine.padChannelMuted.toggle()
                engine.updateMatrix()
                engine.markSessionChanged()
                if engine.isEditAutomationMode {
                    engine.recordAutomationPadMuted(engine.padChannelMuted)
                }
            }) {
                HStack(spacing: 3) {
                    Text("Pad")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(padTitleColor)
                    
                    Image(systemName: "play.fill")
                        .font(.system(size: 7))
                        .foregroundColor(isEffectivelyMuted ? Color(white: 0.32) : Color(white: 0.6))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(engine.isAutomationHighlightActive ? Color(red: 0.25, green: 0.88, blue: 0.45) : Color.clear, lineWidth: 1.0)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(engine.padChannelMuted ? "Unmute Pad" : "Mute Pad")
            .frame(height: 22)
            .padding(.bottom, 6)
        }
        .padding(.top, 10)
    }
    
    private func faderTicks(slotHeight: CGFloat) -> some View {
        VStack {
            ForEach(0..<9) { _ in
                HStack {
                    Rectangle().fill(Color(white: 0.22)).frame(width: 4, height: 1)
                    Spacer()
                    Rectangle().fill(Color(white: 0.22)).frame(width: 4, height: 1)
                }
                .frame(width: 52)
                Spacer()
            }
        }
        .padding(.vertical, 14)
    }
}

/// Popover for selecting and uploading ambient pad sound packs (Photo 2)
public struct AmbientPadsPopoverView: View {
    @ObservedObject var engine: MultitrackAudioEngine
    @ObservedObject var padLibrary: PadLibraryManager
    @ObservedObject var padPlayer: PadPlayerEngine
    @ObservedObject var libraryBrowser = LibraryBrowserManager.shared
    let onDismiss: () -> Void
    
    @State private var hoveredPackId: String? = nil
    @State private var pendingDeletePack: PadSoundPack? = nil
    @State private var pendingCloudDeletePack: PadSoundPack? = nil
    @State private var renamingPackId: String? = nil
    @State private var renamePackText: String = ""
    @State private var renameErrorMessage: String? = nil
    @State private var cloudErrorMessage: String? = nil
    @State private var statusBannerMessage: String? = nil
    @State private var downloadingPackIds: Set<String> = []
    @FocusState private var focusedRenamePackId: String?
    
    public init(engine: MultitrackAudioEngine, padLibrary: PadLibraryManager, onDismiss: @escaping () -> Void) {
        self.engine = engine
        self.padLibrary = padLibrary
        self.padPlayer = engine.padPlayer
        self.onDismiss = onDismiss
    }
    
    public var body: some View {
        VStack(spacing: 0) {
            // Header: Cancel (left), Ambient Pads (center), Upload (right)
            HStack {
                Button(action: onDismiss) {
                    Text("Cancel")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(Color(red: 0.25, green: 0.65, blue: 0.95))
                }
                .buttonStyle(.plain)
                
                Spacer()
                
                Text("Ambient Pads")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                
                Spacer()
                
                Button(action: {
                    padLibrary.promptUploadPadPack { success in
                        if success {
                            engine.padPlayer.reloadCurrentKey(packId: padLibrary.activePackId)
                        }
                    }
                }) {
                    Text("Upload")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Color(red: 0.25, green: 0.65, blue: 0.95))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(white: 0.12))
            
            Divider()
                .background(Color(white: 0.20))
            
            // Section: DOWNLOADED
            VStack(alignment: .leading, spacing: 8) {
                Text("DOWNLOADED")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(Color(white: 0.45))
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                
                ScrollView {
                    let activeDisplayedId = (engine.padPlayer.isPlaying ? engine.padPlayer.activePackId : nil) ?? engine.manualPadPackId ?? engine.currentSong.padPresetId ?? engine.padPlayer.activePackId ?? padLibrary.activePackId
                    VStack(spacing: 2) {
                        ForEach(padLibrary.availablePacks) { pack in
                            let isSelected = (pack.id == activeDisplayedId)
                            let isRenaming = (renamingPackId == pack.id)

                            if isRenaming {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(
                                                    LinearGradient(
                                                        colors: [
                                                            Color(red: 0.40, green: 0.30, blue: 0.60),
                                                            Color(red: 0.20, green: 0.50, blue: 0.70)
                                                        ],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                                .frame(width: 34, height: 34)

                                            Image(systemName: "waveform")
                                                .font(.system(size: 14))
                                                .foregroundColor(.white.opacity(0.85))
                                        }

                                        TextField("Pad pack name", text: $renamePackText)
                                            .textFieldStyle(.plain)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 5)
                                            .background(Color(white: 0.08))
                                            .cornerRadius(4)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 4)
                                                    .stroke(renameErrorMessage != nil ? Color(red: 0.96, green: 0.35, blue: 0.35) : Color(red: 0.25, green: 0.65, blue: 0.95), lineWidth: 1)
                                            )
                                            .focused($focusedRenamePackId, equals: pack.id)
                                            .onSubmit {
                                                commitRename(for: pack)
                                            }
                                            .onExitCommand {
                                                cancelRename()
                                            }

                                        Button(action: {
                                            commitRename(for: pack)
                                        }) {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 15))
                                                .foregroundColor(Color(red: 0.25, green: 0.85, blue: 0.48))
                                        }
                                        .buttonStyle(.plain)
                                        .help("Save Name")

                                        Button(action: {
                                            cancelRename()
                                        }) {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 15))
                                                .foregroundColor(Color(white: 0.55))
                                        }
                                        .buttonStyle(.plain)
                                        .help("Cancel Rename")
                                    }

                                    if let err = renameErrorMessage {
                                        Text(err)
                                            .font(.system(size: 10))
                                            .foregroundColor(Color(red: 0.98, green: 0.42, blue: 0.42))
                                            .padding(.leading, 42)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.white.opacity(0.08))
                                .cornerRadius(6)
                            } else {
                                HStack(spacing: 10) {
                                    // Clicking artwork or title selects the pad; trailing Menu stays a sibling
                                    // so SwiftUI does not swallow clicks on the "..." button.
                                    HStack(spacing: 10) {
                                        // Pack artwork / icon
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(
                                                    LinearGradient(
                                                        colors: [
                                                            Color(red: 0.40, green: 0.30, blue: 0.60),
                                                            Color(red: 0.20, green: 0.50, blue: 0.70)
                                                        ],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                                .frame(width: 34, height: 34)

                                            Image(systemName: "waveform")
                                                .font(.system(size: 14))
                                                .foregroundColor(.white.opacity(0.85))
                                        }

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(pack.name)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundColor(.white)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                            HStack(spacing: 4) {
                                                if pack.isCloud {
                                                    Image(systemName: "icloud.fill")
                                                        .font(.system(size: 8.5))
                                                        .foregroundColor(Color(red: 0.30, green: 0.85, blue: 0.98))
                                                }
                                                Text(pack.subtitle)
                                                    .font(.system(size: 9.5))
                                                    .foregroundColor(Color(white: 0.50))
                                                    .lineLimit(1)
                                                    .truncationMode(.tail)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        engine.selectManualPadPack(id: pack.id)
                                        if engine.isEditAutomationMode {
                                            engine.recordAutomationPadPackId(pack.id)
                                        }
                                    }

                                    if !pack.isBundled && hoveredPackId == pack.id {
                                        Menu {
                                            if libraryBrowser.isCloudConnected {
                                                Button {
                                                    savePackToCloud(pack)
                                                } label: {
                                                    Label(
                                                        pack.isCloud ? "Update Cloud Copy" : "Save to Cloud",
                                                        systemImage: "icloud.and.arrow.up"
                                                    )
                                                }
                                                if pack.isCloud {
                                                    Button(role: .destructive) {
                                                        pendingCloudDeletePack = pack
                                                    } label: {
                                                        Label("Remove from Cloud...", systemImage: "icloud.slash")
                                                    }
                                                }
                                                Divider()
                                            }
                                            Button {
                                                beginRename(for: pack)
                                            } label: {
                                                Label("Rename...", systemImage: "pencil")
                                            }
                                            Button(role: .destructive) {
                                                pendingDeletePack = pack
                                            } label: {
                                                Label("Delete...", systemImage: "trash")
                                            }
                                        } label: {
                                            Image(systemName: "ellipsis")
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundColor(Color(white: 0.82))
                                                .frame(width: 24, height: 22)
                                                .background(Color.white.opacity(0.08))
                                                .cornerRadius(4)
                                                .contentShape(Rectangle())
                                        }
                                        .menuStyle(.borderlessButton)
                                        .menuIndicator(.hidden)
                                        .fixedSize()
                                        .help("More Actions")
                                    }

                                    if isSelected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundColor(Color(red: 0.25, green: 0.65, blue: 0.95))
                                            .frame(width: 16)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(isSelected ? Color.white.opacity(0.06) : (hoveredPackId == pack.id ? Color.white.opacity(0.03) : Color.clear))
                                .cornerRadius(6)
                                .contentShape(Rectangle())
                                .onHover { hovering in
                                    if hovering {
                                        hoveredPackId = pack.id
                                    } else if hoveredPackId == pack.id {
                                        hoveredPackId = nil
                                    }
                                }
                                .contextMenu {
                                    if !pack.isBundled {
                                        if libraryBrowser.isCloudConnected {
                                            Button(pack.isCloud ? "Update Cloud Copy" : "Save to Cloud") {
                                                savePackToCloud(pack)
                                            }
                                            if pack.isCloud {
                                                Button("Remove from Cloud...", role: .destructive) {
                                                    pendingCloudDeletePack = pack
                                                }
                                            }
                                            Divider()
                                        }
                                        Button("Rename...") {
                                            beginRename(for: pack)
                                        }
                                        Button("Delete...", role: .destructive) {
                                            pendingDeletePack = pack
                                        }
                                    }
                                }
                            }
                        }

                        if libraryBrowser.isCloudConnected && !padLibrary.cloudOnlyPacks.isEmpty {
                            Text("CLOUD LIBRARY")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundColor(Color(white: 0.45))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.top, 10)
                                .padding(.bottom, 4)

                            ForEach(padLibrary.cloudOnlyPacks) { pack in
                                let isDownloading = downloadingPackIds.contains(pack.id)
                                HStack(spacing: 10) {
                                    HStack(spacing: 10) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(
                                                    LinearGradient(
                                                        colors: [
                                                            Color(red: 0.40, green: 0.30, blue: 0.60).opacity(0.65),
                                                            Color(red: 0.20, green: 0.50, blue: 0.70).opacity(0.65)
                                                        ],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                                .frame(width: 34, height: 34)

                                            Image(systemName: "waveform")
                                                .font(.system(size: 14))
                                                .foregroundColor(.white.opacity(0.70))
                                        }

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(pack.name)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundColor(.white.opacity(0.88))
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                            HStack(spacing: 4) {
                                                Image(systemName: "icloud.fill")
                                                    .font(.system(size: 8.5))
                                                    .foregroundColor(Color(red: 0.30, green: 0.85, blue: 0.98))
                                                Text(pack.subtitle)
                                                    .font(.system(size: 9.5))
                                                    .foregroundColor(Color(white: 0.50))
                                                    .lineLimit(1)
                                                    .truncationMode(.tail)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }

                                    if isDownloading {
                                        ProgressView()
                                            .controlSize(.small)
                                            .frame(width: 24, height: 22)
                                    } else {
                                        Button(action: {
                                            downloadCloudPack(pack)
                                        }) {
                                            Image(systemName: "icloud.and.arrow.down")
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundColor(Color(red: 0.30, green: 0.85, blue: 0.98))
                                                .frame(width: 24, height: 22)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .help("Download Pad Pack")
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(hoveredPackId == pack.id ? Color.white.opacity(0.03) : Color.clear)
                                .cornerRadius(6)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if !isDownloading {
                                        downloadCloudPack(pack)
                                    }
                                }
                                .onHover { hovering in
                                    if hovering {
                                        hoveredPackId = pack.id
                                    } else if hoveredPackId == pack.id {
                                        hoveredPackId = nil
                                    }
                                }
                                .contextMenu {
                                    Button("Download") {
                                        downloadCloudPack(pack)
                                    }
                                    Divider()
                                    Button("Remove from Cloud...", role: .destructive) {
                                        pendingCloudDeletePack = pack
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                }

                if let msg = statusBannerMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundColor(Color(red: 0.30, green: 0.85, blue: 0.98))
                        Text(msg)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.9))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color(red: 0.30, green: 0.85, blue: 0.98).opacity(0.12))
                }
                
                Divider()
                    .background(Color(white: 0.18))
                
                // Fade In / Fade Out Duration Controls (4.6)
                VStack(alignment: .leading, spacing: 8) {
                    Text("FADE TIMING")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(Color(white: 0.45))
                    
                    VStack(spacing: 4) {
                        HStack {
                            Text("Fade In")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.white)
                            Spacer()
                            Text(String(format: "%.1fs", padPlayer.fadeInSeconds))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(Color(red: 0.25, green: 0.65, blue: 0.95))
                        }
                        Slider(value: $padPlayer.fadeInSeconds, in: 1.0...10.0, step: 0.5)
                            .controlSize(.mini)
                    }
                    
                    VStack(spacing: 4) {
                        HStack {
                            Text("Fade Out")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.white)
                            Spacer()
                            Text(String(format: "%.1fs", padPlayer.fadeOutSeconds))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(Color(red: 0.25, green: 0.65, blue: 0.95))
                        }
                        Slider(value: $padPlayer.fadeOutSeconds, in: 1.0...10.0, step: 0.5)
                            .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                
                Divider()
                    .background(Color(white: 0.18))
                
                // Add / Upload Pad Pack Button (always saves locally)
                Button(action: {
                    padLibrary.promptUploadPadPack { success in
                        if success {
                            engine.padPlayer.reloadCurrentKey(packId: padLibrary.activePackId)
                        }
                    }
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(Color(red: 0.25, green: 0.65, blue: 0.95))
                        
                        Text("Upload Custom Pad Sound...")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(Color(red: 0.25, green: 0.65, blue: 0.95))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 300, height: 470)
        .background(Color(red: 0.12, green: 0.13, blue: 0.15))
        .cornerRadius(10)
        .alert("Cloud Library Error", isPresented: Binding(
            get: { cloudErrorMessage != nil },
            set: { if !$0 { cloudErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {
                cloudErrorMessage = nil
            }
        } message: {
            Text(cloudErrorMessage ?? "")
        }
        .alert("Remove from Cloud?", isPresented: Binding(
            get: { pendingCloudDeletePack != nil },
            set: { if !$0 { pendingCloudDeletePack = nil } }
        )) {
            Button("Remove from Cloud", role: .destructive) {
                if let pack = pendingCloudDeletePack {
                    pendingCloudDeletePack = nil
                    removePackFromCloud(pack)
                }
            }
            Button("Cancel", role: .cancel) {
                pendingCloudDeletePack = nil
            }
        } message: {
            if let pack = pendingCloudDeletePack {
                Text("Remove \"\(pack.name)\" from Cloud Library? Other Macs will no longer see it in Cloud. Your local copy (if downloaded) will stay intact.")
            }
        }
        .alert("Delete Pad Pack?", isPresented: Binding(
            get: { pendingDeletePack != nil },
            set: { if !$0 { pendingDeletePack = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let pack = pendingDeletePack {
                    padLibrary.deletePack(id: pack.id)
                    engine.handleDeletedPadPack(id: pack.id)
                    pendingDeletePack = nil
                }
            }
            Button("Cancel", role: .cancel) {
                pendingDeletePack = nil
            }
        } message: {
            if let pack = pendingDeletePack {
                if pack.isCloud {
                    Text("This removes the local copy of \"\(pack.name)\" from this Mac. The Cloud Library copy will remain available to download.")
                } else {
                    Text("Are you sure you want to delete \"\(pack.name)\"? This removes the custom pad files from disk.")
                }
            }
        }
    }

    private func beginRename(for pack: PadSoundPack) {
        renamingPackId = pack.id
        renamePackText = pack.name
        renameErrorMessage = nil
        DispatchQueue.main.async {
            focusedRenamePackId = pack.id
        }
    }

    private func cancelRename() {
        renamingPackId = nil
        renamePackText = ""
        renameErrorMessage = nil
        focusedRenamePackId = nil
    }

    private func commitRename(for pack: PadSoundPack) {
        switch padLibrary.renamePackWithResult(id: pack.id, newName: renamePackText) {
        case .success(let newId):
            engine.handleRenamedPadPack(oldId: pack.id, newId: newId)
            cancelRename()
        case .failure(.unchanged):
            cancelRename()
        case .failure(let error):
            renameErrorMessage = error.localizedDescription
        }
    }

    private func showTemporaryStatus(_ message: String) {
        statusBannerMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if statusBannerMessage == message {
                statusBannerMessage = nil
            }
        }
    }

    private func savePackToCloud(_ pack: PadSoundPack) {
        let isUpdate = pack.isCloud
        DispatchQueue.global(qos: .userInitiated).async {
            let result = padLibrary.savePackToCloud(id: pack.id)
            DispatchQueue.main.async {
                switch result {
                case .success(let updated):
                    showTemporaryStatus(isUpdate ? "Updated \"\(updated.name)\" in Cloud" : "Saved \"\(updated.name)\" to Cloud")
                case .failure(let error):
                    cloudErrorMessage = error.localizedDescription
                }
            }
        }
    }

    private func downloadCloudPack(_ pack: PadSoundPack) {
        downloadingPackIds.insert(pack.id)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = padLibrary.downloadCloudPack(id: pack.id)
            DispatchQueue.main.async {
                downloadingPackIds.remove(pack.id)
                switch result {
                case .success(let downloaded):
                    engine.selectManualPadPack(id: downloaded.id)
                    engine.padPlayer.reloadCurrentKey(packId: downloaded.id)
                    showTemporaryStatus("Downloaded \"\(downloaded.name)\"")
                case .failure(let error):
                    cloudErrorMessage = error.localizedDescription
                }
            }
        }
    }

    private func removePackFromCloud(_ pack: PadSoundPack) {
        switch padLibrary.removePackFromCloud(id: pack.id) {
        case .success:
            showTemporaryStatus("Removed \"\(pack.name)\" from Cloud")
        case .failure(let error):
            cloudErrorMessage = error.localizedDescription
        }
    }
}
