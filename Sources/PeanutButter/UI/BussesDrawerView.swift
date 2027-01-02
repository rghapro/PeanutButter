import SwiftUI
import CoreAudio

/// Busses & Physical Audio Routing Manager modeled directly on MultiTracks Playback
public struct BussesDrawerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var engine: MultitrackAudioEngine
    @ObservedObject private var deviceManager = AudioDeviceManager.shared
    @ObservedObject private var midiEngine = MIDICueEngine.shared
    
    let embeddedInSettings: Bool

    @State private var selectedTab: Int = 0 // 0: Busses & Outputs, 1: Stem Assignments, 2: MIDI Buses & Output Routing
    
    public init(engine: MultitrackAudioEngine, embeddedInSettings: Bool = false) {
        self.engine = engine
        self.embeddedInSettings = embeddedInSettings
    }
    
    public var body: some View {
        VStack(spacing: 0) {
            if !embeddedInSettings {
                // Header
                HStack {
                    HStack(spacing: 8) {
                        Image(systemName: "slider.horizontal.2.square")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(Color(red: 0.20, green: 0.75, blue: 0.95))
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("BUSES & AUDIO ROUTING")
                                .font(.system(size: 15, weight: .black))
                                .foregroundColor(.white)
                            Text("Assign stems to sub-mix buses and route buses to physical audio interface outputs")
                                .font(.system(size: 11))
                                .foregroundColor(Color(white: 0.6))
                        }
                    }
                    
                    Spacer()
                    
                    Button(action: { dismiss() }) {
                        Text("Done")
                            .font(.system(size: 12, weight: .bold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .background(Color(red: 0.15, green: 0.55, blue: 0.95))
                            .foregroundColor(.white)
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
                .background(Color(white: 0.12))
                
                Divider()
                    .background(Color(white: 0.20))
            }
            
            // Audio Interface Hardware Selection Bar
            HStack(spacing: 12) {
                Image(systemName: "hifispeaker.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.yellow)
                
                Text("AUDIO INTERFACE:")
                    .font(.system(size: 10, weight: .black))
                    .foregroundColor(Color(white: 0.55))
                
                Picker("", selection: Binding(
                    get: { deviceManager.selectedDevice?.id ?? 0 },
                    set: { newID in
                        if let dev = deviceManager.availableDevices.first(where: { $0.id == newID }) {
                            engine.setOutputDevice(dev, showBanner: true, persistAsPreferred: true)
                        }
                    }
                )) {
                    ForEach(deviceManager.availableDevices) { dev in
                        Text("\(dev.name) (\(dev.outputChannelCount) Out)").tag(dev.id)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
                
                Button(action: { deviceManager.refreshDevices() }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Color(white: 0.6))
                }
                .buttonStyle(.plain)
                .help("Rescan connected audio devices")
                
                Spacer()
                
                if let dev = deviceManager.selectedDevice {
                    Text("\(dev.outputChannelCount) OUTPUT CHANNELS DETECTED")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.12))
                        .cornerRadius(4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(white: 0.09))
            
            // MIDI Output Device Hardware Selection Bar
            HStack(spacing: 12) {
                Image(systemName: "pianokeys")
                    .font(.system(size: 14))
                    .foregroundColor(Color(red: 0.98, green: 0.56, blue: 0.14))
                
                Text("MIDI OUTPUT DEVICE:")
                    .font(.system(size: 10, weight: .black))
                    .foregroundColor(Color(white: 0.55))
                
                Picker("", selection: $midiEngine.selectedDestinationID) {
                    ForEach(midiEngine.availableDestinations) { dest in
                        Text(dest.name).tag(dest.id)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
                
                Button(action: { midiEngine.refreshDestinations() }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Color(white: 0.6))
                }
                .buttonStyle(.plain)
                .help("Rescan connected MIDI output devices")
                
                Spacer()
                
                let externalCount = midiEngine.availableDestinations.filter { !$0.isVirtual }.count
                Text("\(externalCount) CONNECTED MIDI \(externalCount == 1 ? "DEVICE" : "DEVICES")")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(red: 0.98, green: 0.65, blue: 0.20))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(red: 0.98, green: 0.56, blue: 0.14).opacity(0.14))
                    .cornerRadius(4)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(white: 0.08))
            
            // Segmented Picker for Views
            Picker("", selection: $selectedTab) {
                Text("Buses").tag(0)
                Text("Tracks").tag(1)
                Text("MIDI").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(white: 0.11))
            
            Divider()
                .background(Color(white: 0.18))
            
            // Main Content Area
            ScrollView {
                if selectedTab == 0 {
                    bussesListView
                } else if selectedTab == 1 {
                    stemRoutingListView
                } else {
                    midiBusesListView
                }
            }
            .background(embeddedInSettings ? Color(red: 0.12, green: 0.13, blue: 0.15) : Color(white: 0.07))
        }
        .frame(
            minWidth: embeddedInSettings ? nil : 720,
            maxWidth: embeddedInSettings ? .infinity : nil,
            minHeight: embeddedInSettings ? nil : 520,
            maxHeight: embeddedInSettings ? .infinity : nil
        )
    }
    
    // MARK: - Sub-Mix Buses List View
    
    private var bussesListView: some View {
        let leftBuses = Array(engine.busses.prefix(8))
        let rightBuses = Array(engine.busses.dropFirst(8))
        
        return HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 8) {
                ForEach(leftBuses) { bus in
                    subMixBusCard(for: bus)
                }
            }
            .frame(maxWidth: .infinity)
            
            VStack(spacing: 8) {
                ForEach(rightBuses) { bus in
                    subMixBusCard(for: bus)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
    
    @ViewBuilder
    private func subMixBusCard(for bus: AudioBus) -> some View {
        let assignedCount = engine.tracks.filter { $0.assignedBusName == bus.name }.count
        let isAutomated = engine.isBusAutomated(bus.name)
        let autoGreen = Color(red: 0.25, green: 0.88, blue: 0.45)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bus.name)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(isAutomated ? (bus.isMuted ? autoGreen.opacity(0.65) : autoGreen) : .white)
                    .lineLimit(1)
                
                Text("\(assignedCount) \(assignedCount == 1 ? "stem" : "stems")")
                    .font(.system(size: 10.5))
                    .foregroundColor(Color(white: 0.5))
                    .lineLimit(1)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            
            // Mono / Stereo Bus Mode Button
            Button(action: {
                let nextIsMono = !bus.isMono
                let (stereo, mono) = deviceManager.availableOutputs(for: deviceManager.selectedDevice)
                if nextIsMono {
                    if let freeMono = mono.first(where: { engine.reservedOutputLabel(for: $0, isMono: true) == nil }) {
                        bus.isMono = true
                        bus.physicalOutputChannel = freeMono
                    }
                } else {
                    if let freeStereo = stereo.first(where: { engine.reservedOutputLabel(for: $0, isMono: false) == nil }) {
                        bus.isMono = false
                        bus.physicalOutputChannel = freeStereo
                    }
                }
                engine.updateMatrix()
                engine.markSessionChanged()
            }) {
                Text(bus.isMono ? "MONO" : "STEREO")
                    .font(.system(size: 9.5, weight: .black, design: .monospaced))
                    .foregroundColor(bus.isMono ? .cyan : Color(white: 0.70))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(bus.isMono ? Color.cyan.opacity(0.18) : Color(white: 0.18))
                    .cornerRadius(4)
            }
            .buttonStyle(.plain)
            .help("Toggle Bus Mode between Mono and Stereo")
            
            // Physical Hardware Output Assignment Menu (Matched dynamically to hardware outputs)
            Menu(bus.physicalOutputChannel) {
                let (stereoOuts, monoOuts) = deviceManager.availableOutputs(for: deviceManager.selectedDevice)
                Section("Stereo Pairs") {
                    ForEach(stereoOuts, id: \.self) { outChan in
                        let reserved = engine.reservedOutputLabel(for: outChan, isMono: false)
                        Button(action: {
                            bus.physicalOutputChannel = outChan
                            bus.isMono = false
                            engine.updateMatrix()
                            engine.markSessionChanged()
                        }) {
                            HStack {
                                Text(reserved != nil ? "\(outChan) (\(reserved!))" : outChan)
                                if bus.physicalOutputChannel == outChan && !bus.isMono {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        .disabled(reserved != nil)
                    }
                }
                
                Section("Mono Outputs") {
                    ForEach(monoOuts, id: \.self) { outChan in
                        let reserved = engine.reservedOutputLabel(for: outChan, isMono: true)
                        Button(action: {
                            bus.physicalOutputChannel = outChan
                            bus.isMono = true
                            engine.updateMatrix()
                            engine.markSessionChanged()
                        }) {
                            HStack {
                                Text(reserved != nil ? "\(outChan) (\(reserved!))" : outChan)
                                if bus.physicalOutputChannel == outChan && bus.isMono {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        .disabled(reserved != nil)
                    }
                }
            }
            .frame(width: 104)
        }
        .frame(minHeight: 34)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(white: 0.12))
        .cornerRadius(6)
    }
    
    // MARK: - Stem Track Routing List View
    
    private var stemRoutingListView: some View {
        let splitIndex = (engine.tracks.count + 1) / 2
        let leftTracks = Array(engine.tracks.prefix(splitIndex))
        let rightTracks = Array(engine.tracks.dropFirst(splitIndex))
        
        return HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 8) {
                ForEach(leftTracks, id: \.id) { track in
                    stemTrackCard(for: track)
                }
            }
            .frame(maxWidth: .infinity)
            
            VStack(spacing: 8) {
                ForEach(rightTracks, id: \.id) { track in
                    stemTrackCard(for: track)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
    
    @ViewBuilder
    private func stemTrackCard(for track: StemTrack) -> some View {
        HStack(spacing: 10) {
            Text(track.name)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            
            Picker("", selection: Binding(
                get: { track.assignedBusName },
                set: { newBus in
                    track.assignedBusName = newBus
                    engine.updateMatrix()
                    engine.markSessionChanged()
                    engine.objectWillChange.send()
                }
            )) {
                ForEach(engine.busses) { bus in
                    Text(bus.name).tag(bus.name)
                }
            }
            .labelsHidden()
            .frame(width: 148)
        }
        .frame(minHeight: 34)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(white: 0.12))
        .cornerRadius(6)
    }
    
    // MARK: - MIDI Buses Routing List View
    
    private var midiBusesListView: some View {
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]
        
        return VStack(spacing: 12) {
            midiClockSectionView
            
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(MIDIBus.allCases) { bus in
                    let isEnabled = midiEngine.isBusEnabled(bus)
                    VStack(spacing: 8) {
                        // Top row: Color dot + Full Bus Name + Test + Enable Toggle
                        HStack(spacing: 8) {
                            Circle()
                                .fill(bus.color.opacity(isEnabled ? 1.0 : 0.35))
                                .frame(width: 8, height: 8)
                            
                            Text(bus.rawValue)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(isEnabled ? .white : Color(white: 0.55))
                                .lineLimit(1)
                            
                            Spacer(minLength: 4)
                            
                            Button("Test") {
                                let testCue = MIDICue(
                                    time: 0,
                                    bus: bus,
                                    messageType: .note,
                                    primaryValue: 19,
                                    secondaryValue: 1,
                                    disableLoop: false,
                                    cueDescription: "Test \(bus.rawValue)"
                                )
                                midiEngine.fire(cue: testCue)
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(Color(red: 0.20, green: 0.75, blue: 0.95))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(red: 0.20, green: 0.75, blue: 0.95).opacity(0.16))
                            .cornerRadius(4)
                            .disabled(!isEnabled)
                            
                            Toggle("", isOn: Binding(
                                get: { midiEngine.isBusEnabled(bus) },
                                set: { midiEngine.setBusEnabled(bus, enabled: $0) }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .labelsHidden()
                        }
                        
                        // Bottom row: Channel Picker + Per-Bus Destination Override Picker
                        HStack(spacing: 8) {
                            Picker("", selection: Binding(
                                get: { midiEngine.busChannels[bus] ?? Int(bus.defaultChannel) },
                                set: { midiEngine.busChannels[bus] = $0 }
                            )) {
                                ForEach(1...16, id: \.self) { ch in
                                    Text("Ch \(ch)").tag(ch)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 72)
                            .disabled(!isEnabled)
                            
                            Picker("", selection: Binding(
                                get: { midiEngine.busDestinationOverrides[bus] ?? midiEngine.selectedDestinationID },
                                set: { newDest in
                                    if newDest == midiEngine.selectedDestinationID {
                                        midiEngine.busDestinationOverrides.removeValue(forKey: bus)
                                    } else {
                                        midiEngine.busDestinationOverrides[bus] = newDest
                                    }
                                }
                            )) {
                                ForEach(midiEngine.availableDestinations) { dest in
                                    Text(dest.name).tag(dest.id)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity)
                            .disabled(!isEnabled)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color(white: 0.12))
                    .cornerRadius(6)
                    .opacity(isEnabled ? 1.0 : 0.55)
                }
            }
        }
        .padding(16)
    }
    
    private var midiClockSectionView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(midiEngine.isMIDIClockEnabled ? Color(red: 0.20, green: 0.75, blue: 0.95) : Color(white: 0.35))
                    .frame(width: 8, height: 38)
                
                Image(systemName: "clock.arrow.2.circlepath")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(midiEngine.isMIDIClockEnabled ? Color(red: 0.20, green: 0.75, blue: 0.95) : Color(white: 0.5))
                
                VStack(alignment: .leading, spacing: 2) {
                    Text("MIDI CLOCK OUT")
                        .font(.system(size: 12, weight: .black))
                        .foregroundColor(.white)
                }
                
                Spacer()
                
                let bpmDecimals = Song.tempoDecimalPrecision(for: engine.currentSong.bpm)
                Text("\(Song.formatBPM(engine.currentSong.bpm, decimals: bpmDecimals)) BPM")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(red: 0.20, green: 0.75, blue: 0.95))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(red: 0.20, green: 0.75, blue: 0.95).opacity(0.14))
                    .cornerRadius(4)
                
                Toggle("", isOn: $midiEngine.isMIDIClockEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            
            Divider()
                .background(Color(white: 0.20))
            
            HStack(spacing: 10) {
                Text("CLOCK TARGET DEVICES (\(midiEngine.midiClockDestinationIDs.count) SELECTED)")
                    .font(.system(size: 9, weight: .black))
                    .foregroundColor(Color(white: 0.55))
                
                Spacer()
                
                Button("Select All") {
                    midiEngine.selectAllMIDIClockDestinations()
                }
                .buttonStyle(.plain)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(Color(red: 0.20, green: 0.75, blue: 0.95))
                
                Button("Clear") {
                    midiEngine.clearMIDIClockDestinations()
                }
                .buttonStyle(.plain)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(Color(white: 0.55))
                
                Button(action: { midiEngine.refreshDestinations() }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Color(white: 0.6))
                }
                .buttonStyle(.plain)
                .help("Rescan connected MIDI output devices")
            }
            
            let selectable = midiEngine.clockSelectableDestinations
            VStack(spacing: 6) {
                ForEach(selectable) { dest in
                    deviceClockRow(for: dest)
                }
            }
            .opacity(midiEngine.isMIDIClockEnabled ? 1.0 : 0.65)
            
            if midiEngine.isMIDIClockEnabled && midiEngine.midiClockDestinationIDs.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                    Text("Select one or more MIDI devices above to transmit MIDI Clock / Tap Tempo.")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.orange)
                }
            } else if selectable.filter({ !$0.isVirtual }).isEmpty {
                Text("No external MIDI interfaces detected (Virtual Out is still available).")
                    .font(.system(size: 9))
                    .foregroundColor(Color(white: 0.48))
            } else if midiEngine.midiClockDestinationIDs.contains(where: { midiEngine.clockConfig(for: $0).mode == .tapTempoCC }) {
                Text("Tip: For Tap CC devices (like Helix over WIDI), turn Receive MIDI Clock OFF on the pedal.")
                    .font(.system(size: 9))
                    .foregroundColor(Color(white: 0.50))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color(white: 0.12))
        .cornerRadius(6)
    }

    private func deviceClockRow(for dest: MIDIOutputDestination) -> some View {
        let isSelected = midiEngine.midiClockDestinationIDs.contains(dest.id)
        let config = midiEngine.clockConfig(for: dest.id)
        let accent = Color(red: 0.20, green: 0.75, blue: 0.95)

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: {
                    midiEngine.toggleMIDIClockDestination(dest.id)
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(isSelected ? accent : Color(white: 0.45))

                        Text(dest.name)
                            .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                            .foregroundColor(isSelected ? .white : Color(white: 0.75))
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Text(dest.isVirtual ? "VIRTUAL" : "MIDI")
                            .font(.system(size: 8, weight: .black, design: .monospaced))
                            .foregroundColor(dest.isVirtual ? Color(red: 0.98, green: 0.65, blue: 0.20) : Color(white: 0.55))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color(white: 0.18))
                            .cornerRadius(3)

                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isSelected {
                    HStack(spacing: 2) {
                        deviceModePill(title: "Clock (0xF8)", isActive: config.mode == .beatClock) {
                            var updated = config
                            updated.mode = .beatClock
                            midiEngine.setClockConfig(updated, for: dest.id)
                        }
                        deviceModePill(title: "Tap CC", isActive: config.mode == .tapTempoCC) {
                            var updated = config
                            updated.mode = .tapTempoCC
                            midiEngine.setClockConfig(updated, for: dest.id)
                        }
                    }
                    .padding(2)
                    .background(Color(white: 0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color(white: 0.20), lineWidth: 1)
                    )
                    .cornerRadius(4)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)

            if isSelected && config.mode == .tapTempoCC {
                Divider()
                    .background(accent.opacity(0.22))
                deviceTapConfigRow(for: dest, config: config)
            }
        }
        .background(isSelected ? accent.opacity(0.12) : Color(white: 0.09))
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .stroke(isSelected ? accent.opacity(0.45) : Color(white: 0.18), lineWidth: 1)
        )
        .cornerRadius(5)
    }

    private func deviceModePill(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9, weight: isActive ? .bold : .medium))
                .foregroundColor(isActive ? .white : Color(white: 0.60))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(isActive ? Color(red: 0.20, green: 0.75, blue: 0.95).opacity(0.26) : Color.clear)
                .cornerRadius(3)
        }
        .buttonStyle(.plain)
    }

    private func deviceTapConfigRow(for dest: MIDIOutputDestination, config: MIDIClockDeviceConfig) -> some View {
        let accent = Color(red: 0.20, green: 0.75, blue: 0.95)
        let channelBinding = Binding<Int>(
            get: { midiEngine.clockConfig(for: dest.id).channel },
            set: { newValue in
                var updated = midiEngine.clockConfig(for: dest.id)
                updated.channel = newValue
                midiEngine.setClockConfig(updated, for: dest.id)
            }
        )
        let ccBinding = Binding<Int>(
            get: { midiEngine.clockConfig(for: dest.id).ccNumber },
            set: { newValue in
                var updated = midiEngine.clockConfig(for: dest.id)
                updated.ccNumber = newValue
                midiEngine.setClockConfig(updated, for: dest.id)
            }
        )
        let tapsBinding = Binding<Int>(
            get: { midiEngine.clockConfig(for: dest.id).burstCount },
            set: { newValue in
                var updated = midiEngine.clockConfig(for: dest.id)
                updated.burstCount = newValue
                midiEngine.setClockConfig(updated, for: dest.id)
            }
        )

        return HStack(spacing: 10) {
            HStack(spacing: 4) {
                Text("Ch")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(Color(white: 0.6))
                Picker("", selection: channelBinding) {
                    ForEach(1...16, id: \.self) { ch in
                        Text("\(ch)").tag(ch)
                    }
                }
                .labelsHidden()
                .frame(width: 52)
            }

            HStack(spacing: 4) {
                Text("CC")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(Color(white: 0.6))
                Stepper(value: ccBinding, in: 0...127) {
                    Text("\(config.ccNumber)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .frame(width: 26, alignment: .trailing)
                }
            }

            HStack(spacing: 4) {
                Text("Taps")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(Color(white: 0.6))
                Stepper(value: tapsBinding, in: 2...8) {
                    Text("\(config.burstCount)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .frame(width: 14, alignment: .trailing)
                }
            }

            Spacer()

            Button("Tap Now") {
                midiEngine.sendManualTapTempoBurst(bpm: engine.currentSong.bpm, for: dest.id)
            }
            .buttonStyle(.plain)
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(accent.opacity(0.30))
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(accent.opacity(0.60), lineWidth: 1)
            )
            .cornerRadius(4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(white: 0.08).opacity(0.85))
    }
}
