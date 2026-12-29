import SwiftUI

/// Popover menu for configuring transitions between songs or at the end of the setlist
public struct SongTransitionPopoverView: View {
    @ObservedObject var engine: MultitrackAudioEngine
    let songIndex: Int
    let onDismiss: () -> Void
    
    @State private var hoveredRow: String? = nil
    @State private var delayText: String = ""
    
    private var isLastSong: Bool {
        songIndex >= engine.currentSetlist.songs.count - 1
    }
    
    private var currentSong: Song? {
        guard songIndex >= 0 && songIndex < engine.currentSetlist.songs.count else { return nil }
        return engine.currentSetlist.songs[songIndex]
    }

    private var nextSong: Song? {
        let nextIndex = songIndex + 1
        guard nextIndex >= 0 && nextIndex < engine.currentSetlist.songs.count else { return nil }
        return engine.currentSetlist.songs[nextIndex]
    }
    
    private var currentTransition: SongTransitionType {
        currentSong?.transitionType ?? .cueNextSong
    }
    
    private var isDelayedAutoLink: Bool {
        currentSong?.isDelayedAutoLink(isLastSongInSetlist: isLastSong) ?? false
    }

    /// Continue Pad is available for Cue Next Song, Stay In Song, Cue First Song, or Delayed AutoLink.
    private var isContinuePadAvailable: Bool {
        if isLastSong {
            return true
        } else {
            return currentTransition == .cueNextSong || currentTransition == .stayInSong || isDelayedAutoLink
        }
    }

    private var isContinueClickAvailable: Bool {
        if isLastSong {
            return true
        } else {
            return currentTransition == .cueNextSong || currentTransition == .stayInSong || currentTransition == .autoLink
        }
    }

    private var isAutoTransitionAvailable: Bool {
        !isLastSong && (currentTransition == .autoLink || currentTransition == .overlap || currentTransition == .crossfade)
    }
    
    private var continuePadBinding: Binding<Bool> {
        Binding(
            get: {
                if !isContinuePadAvailable { return false }
                return currentSong?.continuePad ?? false
            },
            set: { newValue in
                guard isContinuePadAvailable else { return }
                engine.updateSongContinuePad(at: songIndex, continuePad: newValue)
            }
        )
    }

    private var continueClickBinding: Binding<Bool> {
        Binding(
            get: {
                if !isContinueClickAvailable { return false }
                return currentSong?.continueClick ?? false
            },
            set: { newValue in
                guard isContinueClickAvailable else { return }
                engine.updateSongContinueClick(at: songIndex, continueClick: newValue)
                syncDelayTextFromSong()
            }
        )
    }

    private var cueNextSectionBinding: Binding<Bool> {
        Binding(
            get: {
                if !isAutoTransitionAvailable { return false }
                return currentSong?.cueNextSongSection ?? false
            },
            set: { newValue in
                guard isAutoTransitionAvailable else { return }
                engine.updateSongCueNextSongSection(at: songIndex, enabled: newValue)
            }
        )
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if isLastSong {
                // Last Song Menu (Screenshot #3)
                transitionOptionRow(
                    id: "cueFirstSong",
                    icon: "arrow.uturn.backward",
                    title: "Cue First Song",
                    isSelected: currentTransition != .stayInSong
                ) {
                    engine.updateSongTransition(at: songIndex, type: .cueFirstSong)
                    onDismiss()
                }
                
                transitionOptionRow(
                    id: "stayInSong",
                    icon: "arrow.right.to.line",
                    title: "Stay In Song",
                    isSelected: currentTransition == .stayInSong
                ) {
                    engine.updateSongTransition(at: songIndex, type: .stayInSong)
                    onDismiss()
                }
                
                Divider()
                    .background(Color.white.opacity(0.12))
                    .padding(.vertical, 4)
                
                continuePadRow
                continueClickRow
            } else {
                // Inter-Song Transition Menu (Screenshot #2)
                transitionOptionRow(
                    id: "cueNextSong",
                    icon: "arrow.right",
                    title: "Cue Next Song",
                    isSelected: currentTransition == .cueNextSong
                ) {
                    engine.updateSongTransition(at: songIndex, type: .cueNextSong)
                    onDismiss()
                }
                
                transitionOptionRow(
                    id: "stayInSong",
                    icon: "arrow.right.to.line",
                    title: "Stay In Song",
                    isSelected: currentTransition == .stayInSong
                ) {
                    engine.updateSongTransition(at: songIndex, type: .stayInSong)
                    onDismiss()
                }
                
                Divider()
                    .background(Color.white.opacity(0.12))
                    .padding(.vertical, 4)
                
                continuePadRow
                if !isLastSong && isContinuePadAvailable && (currentSong?.continuePad ?? false) {
                    padKeySourcePanel
                }
                continueClickRow
                if !isLastSong && currentTransition == .autoLink && (currentSong?.continueClick ?? false) {
                    clickTempoSourcePanel
                }
                
                Divider()
                    .background(Color.white.opacity(0.12))
                    .padding(.vertical, 4)
                
                transitionOptionRow(
                    id: "autoLink",
                    icon: "link",
                    title: "AutoLink",
                    isSelected: currentTransition == .autoLink
                ) {
                    engine.updateSongTransition(at: songIndex, type: .autoLink)
                    syncDelayTextFromSong()
                }

                if currentTransition == .autoLink {
                    autoLinkDelayPanel
                }
                
                transitionOptionRow(
                    id: "overlap",
                    icon: "rectangle.on.rectangle",
                    title: "Overlap",
                    isSelected: currentTransition == .overlap
                ) {
                    engine.updateSongTransition(at: songIndex, type: .overlap)
                    engine.updateSongContinuePad(at: songIndex, continuePad: false)
                    engine.updateSongContinueClick(at: songIndex, continueClick: false)
                    onDismiss()
                }
                
                transitionOptionRow(
                    id: "crossfade",
                    icon: "shuffle",
                    title: "Crossfade",
                    isSelected: currentTransition == .crossfade
                ) {
                    engine.updateSongTransition(at: songIndex, type: .crossfade)
                    engine.updateSongContinuePad(at: songIndex, continuePad: false)
                    engine.updateSongContinueClick(at: songIndex, continueClick: false)
                    onDismiss()
                }

                Divider()
                    .background(Color.white.opacity(0.12))
                    .padding(.vertical, 4)

                cueNextSectionRow
            }
        }
        .padding(8)
        .frame(width: 264)
        .background(Color(red: 0.12, green: 0.13, blue: 0.15))
        .presentationBackground(Color(red: 0.12, green: 0.13, blue: 0.15))
        .onAppear {
            syncDelayTextFromSong()
        }
    }
    
    // MARK: - Row Components
    
    private func transitionOptionRow(
        id: String,
        icon: String,
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.88))
                    .frame(width: 18, alignment: .center)
                
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.white)
                
                Spacer()
                
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(Color(red: 0.28, green: 0.58, blue: 0.98))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(hoveredRow == id ? Color.white.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered in
            if isHovered {
                hoveredRow = id
            } else if hoveredRow == id {
                hoveredRow = nil
            }
        }
    }
    
    private var continuePadRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "circle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(isContinuePadAvailable ? Color(red: 0.25, green: 0.88, blue: 0.45) : Color.white.opacity(0.25))
                .frame(width: 18, alignment: .center)
            
            Text("Continue Pad")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(isContinuePadAvailable ? .white : .white.opacity(0.35))
            
            Spacer()
            
            Toggle("", isOn: continuePadBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .scaleEffect(0.75)
                .disabled(!isContinuePadAvailable)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .opacity(isContinuePadAvailable ? 1.0 : 0.45)
    }

    private var padKeySourcePanel: some View {
        let selectedSource = currentSong?.continuePadKeySource ?? currentTransition.defaultContinuePadKeySource
        let key1 = displayKeyLabel(for: currentSong)
        let key2 = displayKeyLabel(for: nextSong)
        return VStack(alignment: .leading, spacing: 5) {
            Text("Pad Key During Pause")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(Color(white: 0.72))

            HStack(spacing: 4) {
                sourcePillButton(
                    title: key1.isEmpty ? "Song 1" : "Song 1 (\(key1))",
                    isSelected: selectedSource == .currentSong,
                    accent: Color(red: 0.25, green: 0.88, blue: 0.45)
                ) {
                    engine.updateSongContinuePadKeySource(at: songIndex, source: .currentSong)
                }

                sourcePillButton(
                    title: key2.isEmpty ? "Song 2" : "Song 2 (\(key2))",
                    isSelected: selectedSource == .nextSong,
                    accent: Color(red: 0.25, green: 0.88, blue: 0.45)
                ) {
                    engine.updateSongContinuePadKeySource(at: songIndex, source: .nextSong)
                }
            }
        }
        .padding(7)
        .background(Color.white.opacity(0.05))
        .cornerRadius(6)
        .padding(.leading, 26)
        .padding(.trailing, 6)
        .padding(.vertical, 2)
    }

    private var clickTempoSourcePanel: some View {
        let selectedSource = currentSong?.autoLinkClickTempoSource ?? .currentSong
        let bpm1 = Int((currentSong?.bpm ?? 120).rounded())
        let bpm2 = Int((nextSong?.bpm ?? 120).rounded())
        return VStack(alignment: .leading, spacing: 5) {
            Text("Click Tempo During Delay")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(Color(white: 0.72))

            HStack(spacing: 4) {
                sourcePillButton(
                    title: "Song 1 (\(bpm1))",
                    isSelected: selectedSource == .currentSong,
                    accent: Color(red: 0.25, green: 0.75, blue: 0.95)
                ) {
                    engine.updateSongAutoLinkClickTempoSource(at: songIndex, source: .currentSong)
                }

                sourcePillButton(
                    title: "Song 2 (\(bpm2))",
                    isSelected: selectedSource == .nextSong,
                    accent: Color(red: 0.25, green: 0.75, blue: 0.95)
                ) {
                    engine.updateSongAutoLinkClickTempoSource(at: songIndex, source: .nextSong)
                }
            }
        }
        .padding(7)
        .background(Color.white.opacity(0.05))
        .cornerRadius(6)
        .padding(.leading, 26)
        .padding(.trailing, 6)
        .padding(.vertical, 2)
    }

    private var autoLinkDelayPanel: some View {
        let isClickOn = currentSong?.continueClick ?? false
        let measures = max(1, currentSong?.autoLinkDelayMeasures ?? 2)
        let unitLabel = isClickOn ? (measures == 1 ? "bar" : "bars") : "s"
        return HStack(spacing: 6) {
            Text("Start Delay")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(Color(white: 0.75))
                .lineLimit(1)
                .fixedSize()

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Button(action: { stepAutoLinkDelay(-1) }) {
                    Text("-")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .frame(width: 20, height: 20)
                        .background(Color(white: 0.20))
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)

                HStack(spacing: 3) {
                    TextField("", text: $delayText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 26, height: 18)
                        .onChange(of: delayText) { newVal in
                            commitTypedDelay(newVal)
                        }
                        .onSubmit {
                            syncDelayTextFromSong()
                        }
                    Text(unitLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(Color(white: 0.58))
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 5)
                .frame(width: 62, height: 20, alignment: .trailing)
                .background(Color(white: 0.10))
                .cornerRadius(4)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.white.opacity(0.14), lineWidth: 1)
                )

                Button(action: { stepAutoLinkDelay(1) }) {
                    Text("+")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .frame(width: 20, height: 20)
                        .background(Color(white: 0.20))
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.05))
        .cornerRadius(6)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 26)
        .padding(.trailing, 6)
        .padding(.vertical, 2)
    }

    private func sourcePillButton(title: String, isSelected: Bool, accent: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                .foregroundColor(isSelected ? .black : Color(white: 0.80))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(isSelected ? accent : Color(white: 0.14))
                .cornerRadius(4)
        }
        .buttonStyle(.plain)
    }

    private func displayKeyLabel(for song: Song?) -> String {
        guard let song else { return "" }
        let k = song.currentTransposedKey
        if !k.isEmpty && k != "—" { return k }
        let raw = song.musicalKey
        return (raw == "—") ? "" : raw
    }

    private func syncDelayTextFromSong() {
        guard let song = currentSong else { return }
        if song.continueClick {
            delayText = "\(max(1, song.autoLinkDelayMeasures))"
        } else {
            let secs = max(0.0, song.autoLinkDelaySeconds)
            if abs(secs.rounded() - secs) < 0.01 {
                delayText = "\(Int(secs.rounded()))"
            } else {
                delayText = String(format: "%.1f", secs)
            }
        }
    }

    private func stepAutoLinkDelay(_ delta: Int) {
        guard let song = currentSong else { return }
        if song.continueClick {
            let next = max(1, min(32, song.autoLinkDelayMeasures + delta))
            engine.updateSongAutoLinkDelayMeasures(at: songIndex, measures: next)
        } else {
            let next = max(0.0, min(120.0, (song.autoLinkDelaySeconds + Double(delta)).rounded()))
            engine.updateSongAutoLinkDelaySeconds(at: songIndex, seconds: next)
        }
        syncDelayTextFromSong()
    }

    private func commitTypedDelay(_ raw: String) {
        guard let song = currentSong else { return }
        if song.continueClick {
            let digits = raw.filter { "0123456789".contains($0) }
            if let val = Int(digits) {
                engine.updateSongAutoLinkDelayMeasures(at: songIndex, measures: val)
            }
        } else {
            let filtered = raw.filter { "0123456789.".contains($0) }
            if let val = Double(filtered) {
                engine.updateSongAutoLinkDelaySeconds(at: songIndex, seconds: val)
            }
        }
    }

    private var continueClickRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "metronome")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(isContinueClickAvailable ? Color(red: 0.25, green: 0.75, blue: 0.95) : Color.white.opacity(0.25))
                .frame(width: 18, alignment: .center)

            Text("Continue Click")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(isContinueClickAvailable ? .white : .white.opacity(0.35))

            Spacer()

            Toggle("", isOn: continueClickBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .scaleEffect(0.75)
                .disabled(!isContinueClickAvailable)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .opacity(isContinueClickAvailable ? 1.0 : 0.45)
    }

    private var cueNextSectionRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "megaphone")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(isAutoTransitionAvailable ? Color(red: 0.98, green: 0.72, blue: 0.12) : Color.white.opacity(0.25))
                .frame(width: 18, alignment: .center)

            Text("Cue Next Section")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(isAutoTransitionAvailable ? .white : .white.opacity(0.35))

            Spacer()

            Toggle("", isOn: cueNextSectionBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .scaleEffect(0.75)
                .disabled(!isAutoTransitionAvailable)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .opacity(isAutoTransitionAvailable ? 1.0 : 0.45)
    }
}
