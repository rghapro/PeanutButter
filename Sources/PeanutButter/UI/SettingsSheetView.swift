import SwiftUI
import AppKit

/// Full 5-tab Settings sheet opened from Quick Actions ("Settings...") or Cmd+,
public struct SettingsSheetView: View {
    public enum SettingsTab: String, CaseIterable, Identifiable {
        case playback = "Playback"
        case clickAndGuide = "Click & Guide"
        case busesRoutingAndMIDI = "Buses, Routing & MIDI"
        case redundancyAndSMPTE = "Redundancy & SMPTE"
        case remoteAndJelly = "Remote & Sync"
        case cloudAndUpdates = "Cloud & Updates"

        public var id: String { rawValue }

        var icon: String {
            switch self {
            case .playback: return "play.circle"
            case .clickAndGuide: return "metronome.fill"
            case .busesRoutingAndMIDI: return "slider.vertical.3"
            case .redundancyAndSMPTE: return "waveform.path.ecg"
            case .remoteAndJelly: return "antenna.radiowaves.left.and.right"
            case .cloudAndUpdates: return "icloud"
            }
        }
    }

    @ObservedObject var engine: MultitrackAudioEngine
    @ObservedObject private var remoteServer: RemoteControlServer
    @ObservedObject private var library = LibraryBrowserManager.shared
    @ObservedObject private var customSamples = CustomSampleLibraryManager.shared
    @ObservedObject private var padLibrary = PadLibraryManager.shared
    @ObservedObject private var updateManager = AppUpdateManager.shared

    @Binding var isPresented: Bool
    @Binding var selectedTab: SettingsTab
    let onStatus: (String) -> Void

    @State private var isCustomPreRoll: Bool = false
    @State private var customPreRollText: String = ""
    @State private var installedVoices: [InstalledVoiceInfo] = GuideAudioGenerator.shared.cachedInstalledVoiceList().filter { !$0.isNovelty }
    @FocusState private var isRemotePasswordFocused: Bool
    @FocusState private var isChartsPasscodeFocused: Bool
    @State private var showRemoteSavedCheck: Bool = false
    @State private var showSyncSavedCheck: Bool = false
    @State private var showRemoteCopiedCheck: Bool = false
    @State private var showSyncCopiedCheck: Bool = false

    // Jelly Cloud Share (Google Drive Join Link & QR)
    @AppStorage("PB_JellyGDriveShareLink") private var jellyGDriveShareLink: String = ""
    @AppStorage(ConsoleUIScaleMode.defaultsKey) private var consoleUIScaleModeRaw: String = ConsoleUIScaleMode.auto.rawValue
    @AppStorage("PB_JellyGDriveFolderName") private var jellyGDriveCachedFolderName: String = ""
    @AppStorage("PB_JellyGDriveSetlistCount") private var jellyGDriveCachedSetlistCount: Int = -1
    @State private var isVerifyingJellyGDrive: Bool = false
    @State private var jellyGDriveError: String? = nil
    @State private var isJellyGDriveGuideExpanded: Bool = false
    @State private var didCopyJellyJoinLink: Bool = false
    @State private var isShowingLargeJellyQR: Bool = false

    public init(
        engine: MultitrackAudioEngine,
        isPresented: Binding<Bool>,
        selectedTab: Binding<SettingsTab>,
        onStatus: @escaping (String) -> Void
    ) {
        self.engine = engine
        self._remoteServer = ObservedObject(wrappedValue: engine.remoteServer)
        self._isPresented = isPresented
        self._selectedTab = selectedTab
        self.onStatus = onStatus
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 13))
                        .foregroundColor(.cyan)
                    Text("Settings")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                }
                Spacer()
                Button("Done") {
                    isPresented = false
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color(red: 0.10, green: 0.11, blue: 0.13))

            Divider().background(Color(white: 0.18))

            // Sidebar + Detail Pane
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(SettingsTab.allCases) { tab in
                        let isSelected = selectedTab == tab
                        Button(action: { selectedTab = tab }) {
                            HStack(spacing: 9) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 12.5))
                                    .frame(width: 18)
                                Text(tab.rawValue)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                                Spacer()
                            }
                            .foregroundColor(isSelected ? .black : Color(white: 0.85))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(isSelected ? Color.cyan : Color.clear)
                            .cornerRadius(6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(10)
                .frame(minWidth: 220, idealWidth: 220, maxWidth: 220)
                .layoutPriority(1)
                .background(Color(red: 0.09, green: 0.10, blue: 0.12))

                Divider().background(Color(white: 0.18))

                if selectedTab == .busesRoutingAndMIDI {
                    BussesDrawerView(engine: engine, embeddedInSettings: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(red: 0.12, green: 0.13, blue: 0.15))
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 14) {
                            switch selectedTab {
                            case .playback:
                                playbackTab
                            case .clickAndGuide:
                                clickAndGuideTab
                            case .busesRoutingAndMIDI:
                                EmptyView()
                            case .redundancyAndSMPTE:
                                redundancyAndSMPTETab
                            case .remoteAndJelly:
                                remoteAndJellyTab
                            case .cloudAndUpdates:
                                cloudAndUpdatesTab
                            }
                        }
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(red: 0.12, green: 0.13, blue: 0.15))
                }
            }
        }
        .frame(minWidth: 960, idealWidth: 960, maxWidth: 960, minHeight: 660, idealHeight: 660, maxHeight: 660)
        .fixedSize()
        .background(Color(red: 0.12, green: 0.13, blue: 0.15))
        .onAppear {
            isCustomPreRoll = ![1, 2, 4, 8].contains(engine.sectionPreRollLengthBars)
            customPreRollText = "\(engine.sectionPreRollLengthBars)"
            GuideAudioGenerator.shared.refreshInstalledVoiceListAsync { voices in
                let filtered = voices.filter { !$0.isNovelty }
                if filtered != installedVoices {
                    installedVoices = filtered
                }
            }
        }
        .onDisappear {
            remoteServer.commitPendingPassword()
            remoteServer.commitPendingChartsPasscode()
        }
    }

    // MARK: - 1. Playback

    private var playbackTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Playback & Pads")

            settingsCard {
                HStack {
                    Image(systemName: "forward.frame")
                        .font(.system(size: 12))
                        .foregroundColor(engine.isSongSectionPreRollEnabled ? Color(red: 0.20, green: 0.65, blue: 0.95) : Color(white: 0.65))
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Song Section Pre-Roll")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white)
                        Text("Count in before jumping to a section")
                            .font(.system(size: 11))
                            .foregroundColor(Color(white: 0.58))
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { engine.isSongSectionPreRollEnabled },
                        set: { val in
                            engine.isSongSectionPreRollEnabled = val
                            engine.updatePreRollSettings()
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Color(red: 0.20, green: 0.65, blue: 0.95)))
                }

                Divider().background(Color(white: 0.20))

                HStack {
                    Text("Section Pre-Roll Length")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(engine.isSongSectionPreRollEnabled ? Color(white: 0.85) : Color(white: 0.45))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { isCustomPreRoll ? -1 : engine.sectionPreRollLengthBars },
                        set: { val in
                            if val == -1 {
                                isCustomPreRoll = true
                            } else {
                                isCustomPreRoll = false
                                engine.sectionPreRollLengthBars = val
                                engine.updatePreRollSettings()
                                customPreRollText = "\(val)"
                            }
                        }
                    )) {
                        Text("1 Measure").tag(1)
                        Text("2 Measures").tag(2)
                        Text("4 Measures").tag(4)
                        Text("8 Measures").tag(8)
                        Text("Custom").tag(-1)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 140)
                    .disabled(!engine.isSongSectionPreRollEnabled)
                }
                .opacity(engine.isSongSectionPreRollEnabled ? 1.0 : 0.4)

                if isCustomPreRoll && engine.isSongSectionPreRollEnabled {
                    HStack {
                        Text("Custom Measures")
                            .font(.system(size: 11.5))
                            .foregroundColor(Color(white: 0.70))
                        Spacer()
                        TextField("Bars", text: $customPreRollText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 60, height: 22)
                            .padding(.horizontal, 6)
                            .background(Color(white: 0.18))
                            .cornerRadius(4)
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(Color(red: 0.20, green: 0.65, blue: 0.95).opacity(0.8), lineWidth: 1)
                            )
                            .onChange(of: customPreRollText) { val in
                                let clean = val.filter { "0123456789".contains($0) }
                                if let num = Int(clean), num > 0 {
                                    engine.sectionPreRollLengthBars = num
                                    engine.updatePreRollSettings()
                                }
                            }
                        Text("measures")
                            .font(.system(size: 11))
                            .foregroundColor(Color(white: 0.55))
                    }
                }
            }

            settingsCard {
                HStack {
                    Image(systemName: "display")
                        .font(.system(size: 12))
                        .foregroundColor(Color(red: 0.35, green: 0.72, blue: 1.0))
                        .frame(width: 20)
                    Text("Interface Size")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Picker("", selection: $consoleUIScaleModeRaw) {
                        ForEach(ConsoleUIScaleMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 270)
                }

                Text("Auto scales the console proportionally for larger displays (such as 16-inch MacBooks and external monitors) while keeping the 14-inch layout at 100%.")
                    .font(.system(size: 11))
                    .foregroundColor(Color(white: 0.56))
                    .fixedSize(horizontal: false, vertical: true)
            }

            settingsCard {
                HStack {
                    Image(systemName: "pianokeys")
                        .font(.system(size: 12))
                        .foregroundColor(engine.isGlobalStartPadWithSongEnabled ? Color(red: 0.25, green: 0.90, blue: 0.45) : Color(white: 0.65))
                        .frame(width: 20)
                    Text("Start Pad Player With Song")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { engine.isGlobalStartPadWithSongEnabled },
                        set: { val in
                            engine.setGlobalStartPadWithSong(val)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Color(red: 0.25, green: 0.90, blue: 0.45)))
                }

                Divider().background(Color(white: 0.20))

                HStack {
                    Text("Default Ambient Pad")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color(white: 0.85))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { padLibrary.activePackId },
                        set: { val in
                            padLibrary.activePackId = val
                            UserDefaults.standard.set(val, forKey: "Playback_DefaultAmbientPadId")
                        }
                    )) {
                        ForEach(padLibrary.availablePacks) { pack in
                            Text(pack.name).tag(pack.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 180)
                }
            }

            settingsCard {
                HStack {
                    Image(systemName: "slider.vertical.3")
                        .font(.system(size: 12))
                        .foregroundColor(engine.isFadersDefault100Enabled ? Color(red: 0.20, green: 0.65, blue: 0.95) : Color(white: 0.65))
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Faders Default Level 100%")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white)
                        Text("Mixer channel faders start at 100% instead of 80%")
                            .font(.system(size: 11))
                            .foregroundColor(Color(white: 0.58))
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { engine.isFadersDefault100Enabled },
                        set: { val in
                            engine.setFadersDefault100(val)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Color(red: 0.20, green: 0.65, blue: 0.95)))
                }
            }
        }
    }

    // MARK: - 2. Click & Guide

    private var clickAndGuideTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Click & Guide Defaults")

            settingsCard {
                HStack {
                    Text("Default Click Source")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color(white: 0.88))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { engine.defaultClickSourcePreference },
                        set: { src in
                            engine.setDefaultClickSourcePreference(src)
                        }
                    )) {
                        Text("Uploaded").tag(ClickSource.uploaded)
                        Text("Generated").tag(ClickSource.generated)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 180)
                }

                HStack {
                    Text("Default Click Sound")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color(white: 0.88))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { customSamples.defaultClickSound },
                        set: { sound in
                            engine.setDefaultClickSound(sound, syncDefaultSongs: true)
                        }
                    )) {
                        if AudioSampleBank.shared.hasSampledClicks || (customSamples.defaultClickSound.isSampled && !customSamples.defaultClickSound.isCustom) {
                            Section("Recorded Clicks") {
                                ForEach(ClickSoundType.sampledClicks, id: \.self) { sound in
                                    Text(sound.displayName).tag(sound)
                                }
                            }
                        }
                        if !customSamples.customClickPacks.isEmpty {
                            Section("Custom Clicks") {
                                ForEach(customSamples.customClickPacks) { pack in
                                    Text(pack.name).tag(pack.clickSoundType)
                                }
                            }
                        }
                        Section("Included Clicks") {
                            ForEach(ClickSoundType.synthClicks, id: \.self) { sound in
                                Text(sound.displayName).tag(sound)
                            }
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 180)
                }

                Divider().background(Color(white: 0.20))

                sampleManagerButton(
                    title: "Upload / Manage Click Samples...",
                    count: customSamples.customClickPacks.count
                ) {
                    isPresented = false
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
                        engine.isShowingCustomGuideSampleManager = false
                        engine.isShowingCustomClickSampleManager = true
                    }
                }
            }

            settingsCard {
                HStack {
                    Text("Default Guide Source")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color(white: 0.88))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { engine.defaultGuideSourcePreference },
                        set: { src in
                            engine.setDefaultGuideSourcePreference(src)
                        }
                    )) {
                        Text("Uploaded").tag(GuideSource.uploaded)
                        Text("Generated").tag(GuideSource.generated)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 180)
                }

                HStack {
                    Text("Default Guide Voice")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color(white: 0.88))
                    Spacer()
                    Picker("", selection: Binding<String>(
                        get: { resolvedDefaultGuidePickerTag() },
                        set: { tag in
                            let chosen = GuideVoice(rawValue: tag)
                            engine.setDefaultGuideVoice(chosen, syncDefaultSongs: true)
                        }
                    )) {
                        if !customSamples.includedGuidePacks.isEmpty {
                            Section("Included Voices") {
                                ForEach(customSamples.includedGuidePacks) { pack in
                                    Text(pack.name).tag(pack.guideVoice.rawValue)
                                }
                            }
                        }
                        if !customSamples.userCustomGuidePacks.isEmpty {
                            Section("Custom Voices") {
                                ForEach(customSamples.userCustomGuidePacks) { pack in
                                    Text(pack.name).tag(pack.guideVoice.rawValue)
                                }
                            }
                        }
                        if AudioSampleBank.shared.hasSampledGuides || customSamples.defaultGuideVoice == .rita {
                            Section("Studio Voice") {
                                Text("Rita").tag(GuideVoice.rita.rawValue)
                            }
                        }
                        if !installedVoices.isEmpty {
                            Section("Siri & System Voices") {
                                ForEach(installedVoices) { voiceInfo in
                                    Text(voiceInfo.displayName).tag(voiceInfo.id)
                                }
                            }
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 180)
                }

                HStack {
                    Text("Include Numbers in Guide")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { engine.isGlobalIncludeGuideSectionNumbersEnabled },
                        set: { val in
                            engine.setGlobalIncludeGuideSectionNumbers(val)
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Color(red: 0.20, green: 0.65, blue: 0.95)))
                }

                Divider().background(Color(white: 0.20))

                sampleManagerButton(
                    title: "Upload / Manage Guide Samples...",
                    count: customSamples.userCustomGuidePacks.count
                ) {
                    isPresented = false
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
                        engine.isShowingCustomClickSampleManager = false
                        engine.isShowingCustomGuideSampleManager = true
                    }
                }
            }

            if VoiceCloneModelManager.isPlatformSupported {
                let isDefaultClone = customSamples.defaultGuideFallbackVoice.isVoiceClone
                let totalSongs = max(1, engine.currentSetlist.songs.count)
                settingsCard {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AI Voice Clone by Default")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                            Text("Applies to default songs (\(engine.defaultFallbackSyncedSongCount) of \(totalSongs))")
                                .font(.system(size: 10.5))
                                .foregroundColor(Color(white: 0.58))
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { customSamples.defaultGuideFallbackVoice.isVoiceClone },
                            set: { enabled in
                                if enabled {
                                    let chosen = resolvedPreferredCloneVoice()
                                    engine.setDefaultGuideFallbackVoice(chosen, syncDefaultSongs: true)
                                } else {
                                    let sys = customSamples.defaultSystemFallbackVoice
                                    engine.setDefaultGuideFallbackVoice(sys, syncDefaultSongs: true)
                                }
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(SwitchToggleStyle(tint: Color.cyan))
                    }

                    if isDefaultClone {
                        HStack {
                            Text("Clone Source")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(Color(white: 0.78))
                            Spacer()
                            Picker("", selection: Binding<String>(
                                get: { resolvedDefaultCloneSourceTag() },
                                set: { tag in
                                    let chosen = GuideVoice(rawValue: tag)
                                    engine.setDefaultGuideFallbackVoice(chosen, syncDefaultSongs: true)
                                }
                            )) {
                                Text("Match Guide Voice").tag(GuideVoice.cloneActive.rawValue)
                                if AudioSampleBank.shared.hasSampledGuides {
                                    Text("Studio Voice").tag(GuideVoice.clonePack("rita").rawValue)
                                }
                                ForEach(customSamples.includedGuidePacks) { pack in
                                    Text(pack.name).tag(GuideVoice.clonePack(pack.id).rawValue)
                                }
                                ForEach(customSamples.userCustomGuidePacks) { pack in
                                    Text(pack.name).tag(GuideVoice.clonePack(pack.id).rawValue)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 180)
                        }
                    }

                    HStack {
                        Text(isDefaultClone ? "System Backup" : "Default Fallback")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(Color(white: 0.78))
                        Spacer()
                        Picker("", selection: Binding<String>(
                            get: { resolvedDefaultSystemFallbackTag() },
                            set: { tag in
                                let chosen = GuideVoice(rawValue: tag)
                                engine.setDefaultSystemFallbackVoice(chosen)
                            }
                        )) {
                            if !installedVoices.isEmpty {
                                ForEach(installedVoices) { voiceInfo in
                                    Text(voiceInfo.displayName).tag(voiceInfo.id)
                                }
                            } else {
                                Text("Zoe (Premium)").tag(GuideVoice.zoe.rawValue)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 180)
                    }

                    if engine.overriddenFallbackSongCount > 0 {
                        let overridden = engine.overriddenFallbackSongCount
                        Divider().background(Color(white: 0.20))
                        HStack {
                            Text("\(overridden) \(overridden == 1 ? "song" : "songs") overridden")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Color.orange.opacity(0.95))
                            Spacer()
                            Button("Apply to All") {
                                engine.applyDefaultGuideFallbackToAllSongs()
                                onStatus("Applied fallback settings to all \(totalSongs) songs")
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.cyan)
                            .buttonStyle(.plain)
                        }
                    }

                    VoiceCloneModelStatusView(
                        style: .settingsMenu,
                        isFeatureActive: isDefaultClone || engine.currentSong.guideFallbackVoice.isVoiceClone
                    ) {
                        engine.handleVoiceCloneModelOrPhraseUpdated()
                        onStatus("Cleared AI voice clone phrase cache")
                    }
                }
            } else {
                settingsCard {
                    HStack {
                        Text("Default Fallback")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color(white: 0.85))
                        Spacer()
                        Picker("", selection: Binding<String>(
                            get: { resolvedDefaultSystemFallbackTag() },
                            set: { tag in
                                let chosen = GuideVoice(rawValue: tag)
                                engine.setDefaultSystemFallbackVoice(chosen)
                            }
                        )) {
                            if !installedVoices.isEmpty {
                                ForEach(installedVoices) { voiceInfo in
                                    Text(voiceInfo.displayName).tag(voiceInfo.id)
                                }
                            } else {
                                Text("Zoe (Premium)").tag(GuideVoice.zoe.rawValue)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 180)
                    }
                }
            }
        }
    }

    // MARK: - 4. Redundancy & SMPTE

    private var redundancyAndSMPTETab: some View {
        let canUseRedundancy = engine.canEnableRedundancy
        let redundancyChannels = engine.availableMonoChannelsForRedundancy()
        let canUseSMPTE = engine.canEnableSMPTE
        let smpteChannels = engine.availableMonoChannelsForSMPTE()

        return VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Redundancy, SMPTE & Audio Quality")

            settingsCard {
                HStack {
                    Image(systemName: "memorychip")
                        .font(.system(size: 12))
                        .foregroundColor(Color(white: 0.70))
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Stems Quality")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white)
                        Text(engine.audioBufferMemoryMode.resolvedSummary())
                            .font(.system(size: 10.5))
                            .foregroundColor(Color(white: 0.55))
                    }
                    Spacer()
                    Picker("", selection: Binding(
                        get: { engine.audioBufferMemoryMode },
                        set: { val in
                            engine.setAudioBufferMemoryMode(val)
                        }
                    )) {
                        ForEach(AudioBufferMemoryMode.menuOrder, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 150)
                }
            }

            settingsCard {
                HStack {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 12))
                        .foregroundColor(engine.isRedundancyEnabled ? Color(red: 0.20, green: 0.85, blue: 0.40) : Color(white: canUseRedundancy ? 0.70 : 0.35))
                        .frame(width: 20)
                    Text("Redundancy (1kHz Pilot Tone)")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(canUseRedundancy ? .white : Color(white: 0.45))
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { engine.isRedundancyEnabled },
                        set: { val in
                            let ok = engine.setRedundancyEnabled(val)
                            if val && !ok {
                                onStatus("All interface outputs are already assigned")
                            }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Color(red: 0.20, green: 0.85, blue: 0.40)))
                    .disabled(!canUseRedundancy)
                }

                if !canUseRedundancy {
                    Text("No free output available (all outputs assigned)")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(white: 0.50))
                }

                HStack {
                    Text("Output Channel")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(engine.isRedundancyEnabled ? Color(white: 0.85) : Color(white: 0.45))
                    Spacer()
                    let channels = redundancyChannels.isEmpty ? [engine.redundancyOutputChannel] : redundancyChannels
                    Picker("", selection: Binding(
                        get: { engine.redundancyOutputChannel },
                        set: { val in
                            engine.redundancyOutputChannel = val
                            engine.updateRedundancyState()
                        }
                    )) {
                        ForEach(channels, id: \.self) { ch in
                            Text(ch).tag(ch)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 140)
                    .disabled(!engine.isRedundancyEnabled || redundancyChannels.isEmpty)
                }
                .opacity(engine.isRedundancyEnabled ? 1.0 : 0.4)
            }

            settingsCard {
                HStack {
                    Image(systemName: "clock.arrow.2.circlepath")
                        .font(.system(size: 12))
                        .foregroundColor(engine.isSMPTEEnabled ? Color(red: 0.25, green: 0.88, blue: 0.45) : Color(white: canUseSMPTE ? 0.70 : 0.35))
                        .frame(width: 20)
                    Text("SMPTE Timecode Output")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(canUseSMPTE ? .white : Color(white: 0.45))
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { engine.isSMPTEEnabled },
                        set: { val in
                            let ok = engine.setSMPTEEnabled(val)
                            if val && !ok {
                                onStatus("All interface outputs are already assigned")
                            }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Color(red: 0.25, green: 0.88, blue: 0.45)))
                    .disabled(!canUseSMPTE)
                }

                if !canUseSMPTE {
                    Text("No free output available (all outputs assigned)")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(white: 0.50))
                }

                HStack {
                    Text("Frame Rate")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(engine.isSMPTEEnabled ? Color(white: 0.85) : Color(white: 0.45))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { engine.smpteFrameRate },
                        set: { val in
                            engine.smpteFrameRate = val
                            engine.updateSMPTEState()
                        }
                    )) {
                        ForEach(SMPTEFrameRate.allCases) { rate in
                            Text(rate.rawValue).tag(rate)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 160)
                    .disabled(!engine.isSMPTEEnabled)
                }
                .opacity(engine.isSMPTEEnabled ? 1.0 : 0.4)

                HStack {
                    Text("Output Channel")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(engine.isSMPTEEnabled ? Color(white: 0.85) : Color(white: 0.45))
                    Spacer()
                    let channels = smpteChannels.isEmpty ? [engine.smpteOutputChannel] : smpteChannels
                    Picker("", selection: Binding(
                        get: { engine.smpteOutputChannel },
                        set: { val in
                            engine.smpteOutputChannel = val
                            engine.updateSMPTEState()
                        }
                    )) {
                        ForEach(channels, id: \.self) { ch in
                            Text(ch).tag(ch)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 140)
                    .disabled(!engine.isSMPTEEnabled || smpteChannels.isEmpty)
                }
                .opacity(engine.isSMPTEEnabled ? 1.0 : 0.4)
            }
        }
    }

    // MARK: - 4. Remote & Sync

    private var remoteAndJellyTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Remote & Jelly Charts Sync")

            settingsCard {
                HStack(spacing: 8) {
                    Image(systemName: "network")
                        .font(.system(size: 12))
                        .foregroundColor(
                            remoteServer.isUsingFallbackInterface
                                ? .orange
                                : (!remoteServer.preferredInterfaceName.isEmpty && remoteServer.activeBoundInterfaceName != nil
                                    ? .cyan
                                    : Color(white: 0.70))
                        )
                        .frame(width: 20)
                    Text("Network Interface")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Picker("", selection: $remoteServer.preferredInterfaceName) {
                        Text("Automatic (All Interfaces)").tag("")
                        if !remoteServer.availableInterfaces.isEmpty {
                            Divider()
                        }
                        ForEach(remoteServer.availableInterfaces) { iface in
                            Text(iface.menuLabel).tag(iface.bsdName)
                        }
                        if !remoteServer.preferredInterfaceName.isEmpty &&
                            !remoteServer.availableInterfaces.contains(where: { $0.bsdName == remoteServer.preferredInterfaceName }) {
                            Divider()
                            Text("\(remoteServer.preferredInterfaceFallbackLabel) - Disconnected")
                                .tag(remoteServer.preferredInterfaceName)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 270)

                    Button(action: {
                        remoteServer.refreshAvailableInterfaces()
                    }) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .help("Refresh network interfaces")
                }

                if remoteServer.isUsingFallbackInterface {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5))
                            .foregroundColor(.orange)
                        Text("Selected adapter (\(remoteServer.preferredInterfaceFallbackLabel)) is disconnected. Using Automatic until it reconnects.")
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                    }
                } else if !remoteServer.preferredInterfaceName.isEmpty {
                    if remoteServer.isRunning, let boundLabel = remoteServer.activeBoundInterfaceLabel {
                        Text("Strictly bound to \(boundLabel) for Remote and Jelly Charts Sync.")
                            .font(.system(size: 11))
                            .foregroundColor(Color(red: 0.25, green: 0.90, blue: 0.45))
                    } else {
                        Text("Remote and Jelly Charts Sync will bind strictly to \(remoteServer.preferredInterfaceFallbackLabel) when enabled.")
                            .font(.system(size: 11))
                            .foregroundColor(Color(white: 0.58))
                    }
                } else {
                    Text("Shared by PeanutButter Remote and Jelly Charts Sync. Automatic listens on all adapters and prefers Ethernet or Wi-Fi.")
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.58))
                }
            }

            settingsCard {
                HStack {
                    Image(systemName: "wifi")
                        .font(.system(size: 12))
                        .foregroundColor(engine.isRemoteControlEnabled ? Color(red: 0.25, green: 0.90, blue: 0.45) : Color(white: 0.70))
                        .frame(width: 20)
                    Text("PeanutButter Remote")
                        .font(.system(size: 12.5, weight: .semibold))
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
                }

                if engine.isRemoteControlEnabled {
                    Divider().background(Color(white: 0.20))

                    if let err = remoteServer.lastError, !err.isEmpty {
                        Text("Error: \(err)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Color(red: 0.98, green: 0.35, blue: 0.38))
                    } else {
                        HStack(spacing: 8) {
                            Text(remoteServer.localURLString.isEmpty ? "Starting server..." : remoteServer.localURLString)
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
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
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundColor(Color(red: 0.25, green: 0.90, blue: 0.45))
                                        } else {
                                            Text("Copy")
                                        }
                                    }
                                    .frame(width: 40)
                                }
                                .controlSize(.small)
                            }
                        }
                        Text("\(remoteServer.connectedClientCount) \(remoteServer.connectedClientCount == 1 ? "Device" : "Devices") Connected")
                            .font(.system(size: 11))
                            .foregroundColor(Color(white: 0.60))
                    }

                    Divider().background(Color(white: 0.20))

                    HStack(spacing: 8) {
                        Toggle("Require Remote Password", isOn: $remoteServer.isPasswordRequired)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                            .foregroundColor(Color(white: 0.88))

                        Spacer()

                        if remoteServer.isPasswordRequired {
                            SecureField(
                                remoteServer.hasConfiguredPassword && remoteServer.remotePassword.isEmpty
                                    ? "••••••••"
                                    : "Remote Password...",
                                text: $remoteServer.remotePassword
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .frame(width: 220)
                            .overlay(alignment: .trailing) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 12.5))
                                    .foregroundColor(Color(red: 0.25, green: 0.90, blue: 0.45))
                                    .padding(.trailing, 6)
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
                    .frame(height: 26)
                }
            }

            settingsCard {
                HStack {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 12))
                        .foregroundColor(engine.isJellyChartsSyncEnabled ? Color.cyan : Color(white: 0.70))
                        .frame(width: 20)
                    Text("Jelly Charts Sync")
                        .font(.system(size: 12.5, weight: .semibold))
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
                }

                if engine.isJellyChartsSyncEnabled {
                    Divider().background(Color(white: 0.20))

                    if let err = remoteServer.lastError, !err.isEmpty {
                        Text("Error: \(err)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Color(red: 0.98, green: 0.35, blue: 0.38))
                    } else {
                        HStack(spacing: 8) {
                            Text(remoteServer.localURLString.isEmpty ? "Starting server..." : remoteServer.localURLString)
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .foregroundColor(Color(red: 0.28, green: 0.75, blue: 0.98))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            if !remoteServer.localURLString.isEmpty {
                                Button(action: {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(remoteServer.localURLString, forType: .string)
                                    flashSyncCopiedCheck()
                                }) {
                                    Group {
                                        if showSyncCopiedCheck {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundColor(Color(red: 0.25, green: 0.90, blue: 0.45))
                                        } else {
                                            Text("Copy")
                                        }
                                    }
                                    .frame(width: 40)
                                }
                                .controlSize(.small)
                            }
                        }
                        Text("\(remoteServer.connectedChartsClientCount) \(remoteServer.connectedChartsClientCount == 1 ? "Device" : "Devices") Connected")
                            .font(.system(size: 11))
                            .foregroundColor(Color(white: 0.60))
                    }

                    Divider().background(Color(white: 0.20))

                    HStack(spacing: 8) {
                        Toggle("Require Sync Password", isOn: $remoteServer.isChartsPasscodeRequired)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                            .foregroundColor(Color(white: 0.88))

                        Spacer()

                        if remoteServer.isChartsPasscodeRequired {
                            SecureField(
                                remoteServer.hasConfiguredChartsPasscode && remoteServer.chartsPasscode.isEmpty
                                    ? "••••••••"
                                    : "Sync Password...",
                                text: $remoteServer.chartsPasscode
                            )
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                            .frame(width: 220)
                            .overlay(alignment: .trailing) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 12.5))
                                    .foregroundColor(Color(red: 0.25, green: 0.90, blue: 0.45))
                                    .padding(.trailing, 6)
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
                    .frame(height: 26)
                }
            }
        }
        .onAppear {
            remoteServer.refreshAvailableInterfaces()
        }
    }

    // MARK: - 5. Cloud & Updates

    private var cloudAndUpdatesTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Cloud Library Sync & Software Updates")

            settingsCard {
                HStack(spacing: 8) {
                    Image(systemName: library.isCloudConnected ? "icloud.fill" : "icloud")
                        .font(.system(size: 13))
                        .foregroundColor(library.isCloudConnected ? Color(red: 0.35, green: 0.72, blue: 1.0) : Color(white: 0.55))
                    Text("Cloud Library Sync")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Text(library.isCloudConnected ? "Connected" : "Local Only")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(library.isCloudConnected ? Color(red: 0.35, green: 0.78, blue: 1.0) : Color(white: 0.55))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(library.isCloudConnected ? Color(red: 0.12, green: 0.24, blue: 0.34) : Color(white: 0.20))
                        .cornerRadius(4)
                }

                if let cloudURL = library.cloudRootURL {
                    Text(cloudURL.path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Color(white: 0.65))
                        .lineLimit(2)
                        .truncationMode(.middle)
                } else {
                    Text("Pick an iCloud Drive, Dropbox, Google Drive, or OneDrive folder to sync Songs, Setlists, Stems & Pads.")
                        .font(.system(size: 11.5))
                        .foregroundColor(Color(white: 0.58))
                }

                HStack(spacing: 8) {
                    Button(library.isCloudConnected ? "Change Folder..." : "Choose Cloud Folder...") {
                        let panel = NSOpenPanel()
                        panel.title = "Choose Cloud Library Folder"
                        panel.message = "Select a folder in iCloud Drive, Dropbox, Google Drive, or OneDrive."
                        panel.prompt = "Use Folder"
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.canCreateDirectories = true
                        panel.allowsMultipleSelection = false
                        if panel.runModal() == .OK, let url = panel.url {
                            library.setCloudLibraryFolder(url)
                            PadLibraryManager.shared.reloadPacks()
                            CustomSampleLibraryManager.shared.refreshPacks()
                            ServiceTypeManager.shared.reload()
                            clearJellyGDriveShareState()
                        }
                    }
                    .controlSize(.small)

                    if library.isCloudConnected {
                        Button("Refresh") {
                            library.refreshSongs()
                            library.refreshSetlists()
                            PadLibraryManager.shared.reloadPacks()
                            CustomSampleLibraryManager.shared.refreshPacks()
                            ServiceTypeManager.shared.reload()
                        }
                        .controlSize(.small)

                        Button("Sync Charts to Jelly Folder") {
                            library.syncChartsToJellyFolder()
                        }
                        .controlSize(.small)
                        .disabled(library.isSyncingJellyFolder)

                        Spacer()

                        Button("Disconnect") {
                            library.disconnectCloudLibrary()
                            PadLibraryManager.shared.reloadPacks()
                            CustomSampleLibraryManager.shared.refreshPacks()
                            ServiceTypeManager.shared.reload()
                            clearJellyGDriveShareState()
                        }
                        .controlSize(.small)
                        .foregroundColor(Color(red: 0.95, green: 0.45, blue: 0.45))
                    }
                }

                if library.isCloudConnected, let statusMsg = library.jellySyncStatusMessage {
                    Text(statusMsg)
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.65))
                }

                Divider().background(Color(white: 0.22))

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-Save MIDI Cues to Library")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white)
                        Text("Automatically updates your Cloud or Local song library when closing MIDI Cues edit mode. Clearing all cues stays setlist-only.")
                            .font(.system(size: 11))
                            .foregroundColor(Color(white: 0.58))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle("", isOn: $engine.autoSaveMIDICuesToLibrary)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
            }

            if library.isCloudConnected, let cloudURL = library.cloudRootURL {
                jellyCloudShareCard(cloudRootURL: cloudURL)
                deviceStorageCard
            }

            settingsCard {
                HStack(spacing: 10) {
                    Image(systemName: updateManager.isReadyToInstall ? "checkmark.circle.fill" : "arrow.down.app")
                        .font(.system(size: 15))
                        .foregroundColor(updateManager.isReadyToInstall ? Color(red: 0.25, green: 0.88, blue: 0.45) : (updateManager.availableRelease != nil ? .cyan : Color(white: 0.70)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Software Updates")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white)
                        Text("Installed: PeanutButter v\(updateManager.currentVersion)")
                            .font(.system(size: 11))
                            .foregroundColor(Color(white: 0.58))
                    }
                    Spacer()
                    if updateManager.isReadyToInstall {
                        Text("Ready")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color(red: 0.25, green: 0.88, blue: 0.45))
                            .cornerRadius(4)
                    } else if let rel = updateManager.availableRelease {
                        Text("v\(rel.displayVersion)")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.cyan)
                            .cornerRadius(4)
                    }
                    Button("Check for Updates...") {
                        isPresented = false
                        updateManager.checkForUpdates(manual: true)
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - Device Storage Card

    private var deviceStorageCard: some View {
        let downloadedCloudCount = library.setlists.filter { $0.source == .cloud && $0.isDownloaded }.count
        let eligibleCount = library.eligiblePastCloudSetlists.count

        return settingsCard {
            HStack {
                Image(systemName: "internaldrive")
                    .font(.system(size: 12))
                    .foregroundColor(library.autoEvictPastCloudSetlistsEnabled ? Color(red: 0.20, green: 0.85, blue: 0.40) : Color(white: 0.65))
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto-Remove Past Cloud Setlists")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                    Text("Free disk space on this Mac without deleting from Cloud")
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.58))
                }
                Spacer()
                Toggle("", isOn: $library.autoEvictPastCloudSetlistsEnabled)
                    .labelsHidden()
                    .toggleStyle(SwitchToggleStyle(tint: Color(red: 0.20, green: 0.85, blue: 0.40)))
            }

            Divider().background(Color(white: 0.20))

            HStack {
                Text("Remove After Date Passes")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(library.autoEvictPastCloudSetlistsEnabled ? Color(white: 0.85) : Color(white: 0.45))
                Spacer()
                Picker("", selection: $library.autoEvictPastCloudSetlistsDays) {
                    ForEach(LibraryBrowserManager.autoEvictRetentionDayOptions, id: \.self) { days in
                        Text("\(days) Days").tag(days)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 140)
                .disabled(!library.autoEvictPastCloudSetlistsEnabled)
            }
            .opacity(library.autoEvictPastCloudSetlistsEnabled ? 1.0 : 0.4)

            Divider().background(Color(white: 0.20))

            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(downloadedCloudCount) on this Mac • \(eligibleCount) eligible")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(library.autoEvictPastCloudSetlistsEnabled && eligibleCount > 0 ? Color(white: 0.78) : Color(white: 0.55))
                    if let summary = library.lastAutoEvictSummary, !summary.isEmpty {
                        Text(summary)
                            .font(.system(size: 10.5))
                            .foregroundColor(Color(white: 0.50))
                    }
                }
                Spacer()
                if library.isAutoEvictingPastSetlists {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("Clean Up Now") {
                    library.runAutoEvictPastCloudSetlistsIfNeeded(force: true)
                }
                .controlSize(.small)
                .disabled(!library.autoEvictPastCloudSetlistsEnabled || library.isAutoEvictingPastSetlists || engine.playbackState == .playing || eligibleCount == 0)
            }
        }
    }

    // MARK: - Helpers

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13.5, weight: .bold))
            .foregroundColor(.white)
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(12)
        .background(Color(white: 0.16))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(white: 0.22), lineWidth: 1)
        )
    }

    private func sampleManagerButton(title: String, count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 12))
                    .foregroundColor(.cyan)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.cyan)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.cyan)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.cyan.opacity(0.16))
                        .cornerRadius(4)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color(white: 0.5))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func resolvedDefaultGuidePickerTag() -> String {
        let current = customSamples.defaultGuideVoice
        if current == .rita || current.rawValue.caseInsensitiveCompare("rita") == .orderedSame {
            if AudioSampleBank.shared.hasSampledGuides {
                return GuideVoice.rita.rawValue
            }
            return customSamples.includedGuidePacks.first?.guideVoice.rawValue ?? installedVoices.first?.id ?? GuideVoice.rita.rawValue
        }
        if current.isCustom {
            return current.rawValue
        }
        return engine.guideAudioGenerator.cachedSystemVoiceIdentifier(for: current, in: installedVoices) ?? GuideVoice.rita.rawValue
    }

    private func resolvedPreferredCloneVoice() -> GuideVoice {
        let preferred = customSamples.preferredDefaultVoiceCloneVoice
        if preferred.isCloneActive {
            return .cloneActive
        }
        if let clonedId = preferred.clonedPackId,
           customSamples.guidePack(forId: clonedId) != nil ||
           (clonedId.caseInsensitiveCompare("rita") == .orderedSame && AudioSampleBank.shared.hasSampledGuides) {
            return preferred
        }
        return .cloneActive
    }

    private func resolvedDefaultCloneSourceTag() -> String {
        let current = customSamples.defaultGuideFallbackVoice
        if current.isCloneActive {
            return current.rawValue
        }
        if let clonedId = current.clonedPackId {
            if customSamples.guidePack(forId: clonedId) != nil ||
               (clonedId.caseInsensitiveCompare("rita") == .orderedSame && AudioSampleBank.shared.hasSampledGuides) {
                return current.rawValue
            }
        }
        return GuideVoice.cloneActive.rawValue
    }

    private func resolvedDefaultSystemFallbackTag() -> String {
        let sysVoice = customSamples.defaultSystemFallbackVoice
        return engine.guideAudioGenerator.cachedSystemVoiceIdentifier(for: sysVoice, in: installedVoices) ?? GuideVoice.zoe.rawValue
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

    private func flashRemoteCopiedCheck() {
        showRemoteCopiedCheck = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation(.easeOut(duration: 0.25)) { showRemoteCopiedCheck = false }
        }
    }

    private func flashSyncCopiedCheck() {
        showSyncCopiedCheck = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation(.easeOut(duration: 0.25)) { showSyncCopiedCheck = false }
        }
    }

    @ViewBuilder
    private func jellyCloudShareCard(cloudRootURL: URL) -> some View {
        let extractedFolderId = JellyGDriveShareHelper.extractFolderId(from: jellyGDriveShareLink)
        let cachedName = jellyGDriveCachedFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = cachedName.isEmpty ? "Jelly" : cachedName
        let isParentFolderWarning = extractedFolderId != nil && !cachedName.isEmpty && cachedName.lowercased() != "jelly"
        let showGuide = (extractedFolderId == nil) || isJellyGDriveGuideExpanded
        let joinURL = extractedFolderId.flatMap {
            JellyGDriveShareHelper.makeJellyJoinURL(folderId: $0, folderName: cachedName.isEmpty ? nil : cachedName)
        }

        settingsCard {
            HStack(spacing: 8) {
                Image(systemName: "qrcode")
                    .font(.system(size: 13))
                    .foregroundColor(Color(red: 0.35, green: 0.72, blue: 1.0))
                Text("Jelly Cloud Share (Google Drive)")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white)
                Spacer()

                if isVerifyingJellyGDrive {
                    Text("Verifying...")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(Color(red: 0.35, green: 0.78, blue: 1.0))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(red: 0.12, green: 0.24, blue: 0.34))
                        .cornerRadius(4)
                } else if jellyGDriveError != nil {
                    Text("Access Error")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(Color(red: 1.0, green: 0.48, blue: 0.48))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(red: 0.35, green: 0.12, blue: 0.12))
                        .cornerRadius(4)
                } else if isParentFolderWarning {
                    Text("Warning: \(effectiveName)")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(Color(red: 1.0, green: 0.72, blue: 0.30))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(red: 0.32, green: 0.22, blue: 0.08))
                        .cornerRadius(4)
                } else if extractedFolderId != nil {
                    let countText = jellyGDriveCachedSetlistCount >= 0
                        ? " • \(jellyGDriveCachedSetlistCount) \(jellyGDriveCachedSetlistCount == 1 ? "setlist" : "setlists")"
                        : " (Cached)"
                    Text("Connected: \(effectiveName)\(countText)")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(Color(red: 0.25, green: 0.88, blue: 0.45))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(red: 0.10, green: 0.28, blue: 0.16))
                        .cornerRadius(4)
                } else {
                    Text("Not Configured")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(Color(white: 0.55))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(white: 0.20))
                        .cornerRadius(4)
                }
            }

            if extractedFolderId != nil {
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isJellyGDriveGuideExpanded.toggle()
                    }
                }) {
                    HStack(spacing: 5) {
                        Image(systemName: isJellyGDriveGuideExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                        Text("Setup Guide & Share Link")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundColor(Color(red: 0.35, green: 0.72, blue: 1.0))
                }
                .buttonStyle(.plain)
            }

            if showGuide {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("One-Time Google Drive Setup")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white)
                        Spacer()
                        Button("Reveal Jelly Folder in Finder") {
                            let jellyURL = cloudRootURL.appendingPathComponent("Jelly", isDirectory: true)
                            try? FileManager.default.createDirectory(at: jellyURL, withIntermediateDirectories: true)
                            NSWorkspace.shared.activateFileViewerSelecting([jellyURL])
                        }
                        .controlSize(.small)
                    }

                    Text("1. Right-click the Jelly folder in Finder -> Share (or Manage access).")
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.72))
                    Text("2. Set General access to Anyone with the link -> Viewer.")
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.72))
                    Text("3. Click Copy link and paste it below.")
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.72))
                }
                .padding(10)
                .background(Color.black.opacity(0.24))
                .cornerRadius(7)
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                )

                HStack(spacing: 6) {
                    TextField("Paste Google Drive share link...", text: $jellyGDriveShareLink)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))

                    Button("Paste Link") {
                        if let clip = NSPasteboard.general.string(forType: .string) {
                            jellyGDriveShareLink = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let fid = JellyGDriveShareHelper.extractFolderId(from: jellyGDriveShareLink) {
                                verifyJellyGDriveFolder(id: fid)
                            }
                        }
                    }
                    .controlSize(.small)

                    Button("Verify") {
                        if let fid = JellyGDriveShareHelper.extractFolderId(from: jellyGDriveShareLink) {
                            verifyJellyGDriveFolder(id: fid)
                        } else {
                            jellyGDriveError = "Could not find a valid Google Drive folder ID in that link."
                        }
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .disabled(jellyGDriveShareLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isVerifyingJellyGDrive)
                }
            }

            if isParentFolderWarning {
                Text("Heads up: this link points to \"\(effectiveName)\" instead of the \"Jelly\" subfolder. Share only the Jelly folder so multitrack audio stays private.")
                    .font(.system(size: 11))
                    .foregroundColor(Color(red: 1.0, green: 0.82, blue: 0.48))
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(red: 0.30, green: 0.21, blue: 0.08))
                    .cornerRadius(6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color(red: 1.0, green: 0.72, blue: 0.30).opacity(0.35), lineWidth: 1)
                    )
            }

            if let err = jellyGDriveError {
                Text(err)
                    .font(.system(size: 11))
                    .foregroundColor(Color(red: 1.0, green: 0.58, blue: 0.58))
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(red: 0.30, green: 0.11, blue: 0.11))
                    .cornerRadius(6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color(red: 0.95, green: 0.35, blue: 0.35).opacity(0.35), lineWidth: 1)
                    )
            }

            if let url = joinURL, let qrImage = JellyGDriveShareHelper.makeQRCodeImage(for: url.absoluteString) {
                HStack(alignment: .center, spacing: 14) {
                    Button(action: { isShowingLargeJellyQR = true }) {
                        VStack(spacing: 4) {
                            Image(nsImage: qrImage)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 124, height: 124)
                                .padding(10)
                                .background(Color.white)
                                .cornerRadius(10)
                            Text("Click to enlarge")
                                .font(.system(size: 10))
                                .foregroundColor(Color(white: 0.55))
                        }
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(url.absoluteString)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(Color(white: 0.68))
                            .lineLimit(3)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.black.opacity(0.25))
                            .cornerRadius(6)

                        HStack(spacing: 6) {
                            Button(didCopyJellyJoinLink ? "✓ Copied!" : "Copy Join Link") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                                didCopyJellyJoinLink = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                    didCopyJellyJoinLink = false
                                }
                            }
                            .controlSize(.small)
                            .buttonStyle(.borderedProminent)

                            Button("Test in Browser") {
                                NSWorkspace.shared.open(url)
                            }
                            .controlSize(.small)

                            if !showGuide, let fid = extractedFolderId {
                                Button("Verify") {
                                    verifyJellyGDriveFolder(id: fid)
                                }
                                .controlSize(.small)
                                .disabled(isVerifyingJellyGDrive)
                            }
                        }
                    }
                }
                .sheet(isPresented: $isShowingLargeJellyQR) {
                    VStack(spacing: 14) {
                        Text("Scan to Join Jelly Cloud")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                        if let bigQR = JellyGDriveShareHelper.makeQRCodeImage(for: url.absoluteString, size: NSSize(width: 260, height: 260)) {
                            Image(nsImage: bigQR)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 240, height: 240)
                                .padding(14)
                                .background(Color.white)
                                .cornerRadius(12)
                        }
                        Text("Connected: \(effectiveName)")
                            .font(.system(size: 12))
                            .foregroundColor(Color(white: 0.65))
                        Button("Done") {
                            isShowingLargeJellyQR = false
                        }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(24)
                    .background(Color(red: 0.12, green: 0.13, blue: 0.15))
                }
            }
        }
    }

    private func clearJellyGDriveShareState() {
        jellyGDriveShareLink = ""
        jellyGDriveCachedFolderName = ""
        jellyGDriveCachedSetlistCount = -1
        jellyGDriveError = nil
        isJellyGDriveGuideExpanded = false
    }

    private func verifyJellyGDriveFolder(id: String) {
        isVerifyingJellyGDrive = true
        jellyGDriveError = nil
        Task {
            do {
                let result = try await JellyGDriveShareHelper.verifyFolder(folderId: id)
                await MainActor.run {
                    jellyGDriveCachedFolderName = result.folderName
                    jellyGDriveCachedSetlistCount = result.setlistCount
                    isVerifyingJellyGDrive = false
                    isJellyGDriveGuideExpanded = false
                }
            } catch {
                await MainActor.run {
                    jellyGDriveError = error.localizedDescription
                    isVerifyingJellyGDrive = false
                }
            }
        }
    }
}
