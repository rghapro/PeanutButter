import SwiftUI
import AppKit
import UniformTypeIdentifiers

public enum SetlistNavScreen {
    case main
    case newSetlist
    case saveAsNew
    case setlistDetail
    case editSetlistInfo
    case setlistsBrowser
    case librarySetlistDetail
    case manageServiceTypes
    case editServiceType
    case exportReference
    case exportPractice
}

private enum SetlistTimeCategory: String, CaseIterable {
    case upcoming = "Upcoming"
    case past = "Past"
}

private enum SetlistSortField: String, CaseIterable {
    case date = "Date"
    case serviceType = "Service Type"
    case alphabetical = "Alphabetical"
    case lastModified = "Last Modified"

    var shortLabel: String {
        switch self {
        case .date: return "Date"
        case .serviceType: return "Service"
        case .alphabetical: return "A-Z"
        case .lastModified: return "Edited"
        }
    }
}

public struct SetlistMenuPopoverView: View {
    @ObservedObject var engine: MultitrackAudioEngine
    var onDismiss: () -> Void
    
    @ObservedObject private var library = LibraryBrowserManager.shared
    @ObservedObject private var serviceTypeManager = ServiceTypeManager.shared
    @State private var currentScreen: SetlistNavScreen = .main
    @State private var isNavigatingForward: Bool = true
    @State private var serviceTypesReturnScreen: SetlistNavScreen = .main
    @State private var setlistSearchText: String = ""
    @State private var setlistFilter: SetlistBrowserFilterState = SetlistBrowserFilterState.load()
    @State private var showingSetlistFilterPanel: Bool = false
    @State private var setlistTimeCategory: SetlistTimeCategory = .upcoming
    @State private var setlistSortField: SetlistSortField = .date
    @State private var setlistSortAscending: Bool = true
    
    // New Setlist form state (Photo 1)
    private static let newSetlistDefaultCloudKey = "PB_NewSetlist_DefaultToCloud"
    @State private var newSetlistName: String = ""
    @State private var newSetlistNameIsAuto: Bool = false
    @State private var isApplyingAutoName: Bool = false
    @State private var saveAsNewName: String = ""
    @State private var saveAsNewNotes: String = ""
    @State private var newSetlistDate: Date = Date()
    @State private var newSetlistServiceType: String = ""
    @State private var newSetlistServiceTypeId: UUID? = nil
    @State private var newSetlistStartTimes: [ServiceStartTime] = [ServiceStartTime(hour: 9, minute: 0)]
    @State private var newSetlistShowingAddTime: Bool = false
    @State private var newSetlistPendingTime: Date = ServiceStartTime(hour: 11, minute: 0).toDate(on: Date())
    @State private var newSetlistSaveToCloud: Bool = true
    @State private var newSetlistTime: Date = {
        var comp = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comp.hour = 9
        comp.minute = 0
        return Calendar.current.date(from: comp) ?? Date()
    }()
    
    // Edit Setlist Info form state
    private enum EditSetlistInfoTarget {
        case currentSetlist
        case librarySetlist(SetlistLibraryItem)
    }

    @State private var editSetlistTarget: EditSetlistInfoTarget = .currentSetlist
    @State private var editSetlistName: String = ""
    @State private var editSetlistDate: Date = Date()
    @State private var editSetlistServiceType: String = ""
    @State private var editSetlistServiceTypeId: UUID? = nil
    @State private var editSetlistStartTimes: [ServiceStartTime] = []
    @State private var editSetlistShowingAddTime: Bool = false
    @State private var editSetlistPendingTime: Date = ServiceStartTime(hour: 11, minute: 0).toDate(on: Date())
    @State private var editSetlistTime: Date = Date()
    @State private var isHoveringCurrentSetlistHeader: Bool = false
    @State private var isHoveringLibrarySetlistHeader: Bool = false
    @State private var isSavingLibrarySetlistInfo: Bool = false
    @State private var editSetlistInfoError: String? = nil

    // Service Type Manager draft state
    @State private var editingServiceTypeId: UUID? = nil
    @State private var draftServiceTypeName: String = ""
    @State private var draftServiceTypeWeekday: Int? = nil
    @State private var draftServiceTypeStartTimes: [ServiceStartTime] = [ServiceStartTime(hour: 9, minute: 0)]
    @State private var draftServiceTypeShowingAddTime: Bool = false
    @State private var draftServiceTypePendingTime: Date = ServiceStartTime(hour: 11, minute: 0).toDate(on: Date())
    @State private var draftServiceTypeTemplate: String = "{Name} - {M.d.yy}"
    @State private var draftServiceTypeDefaultCloud: Bool = true
    @State private var showingDeleteServiceTypeAlert: Bool = false

    // Dialog & alert state
    @State private var showingDeleteConfirmation: Bool = false
    @State private var showingDeleteSetlistAlert: Bool = false
    @State private var selectedLibrarySetlist: SetlistLibraryItem? = nil
    @State private var selectedSetlistSongs: [SetlistSongPreview] = []
    @State private var isLoadingSetlistSongs: Bool = false
    @State private var isLoadingSetlist: Bool = false
    @State private var showingDeleteSelectedSetlistAlert: Bool = false
    private enum PendingSaveTarget {
        case quick
        case cloudLibrary
        case moveToCloud
    }

    @State private var statusMessage: String? = nil
    @State private var isReferenceBouncePresented: Bool = false
    @State private var showSaveNotesAlert: Bool = false
    @State private var saveNotesText: String = ""
    private struct CloudUpdateAlertPayload {
        let item: SetlistLibraryItem
        let changeDescription: String?
    }

    @State private var pendingSaveTarget: PendingSaveTarget? = nil
    @State private var pendingCloudUpdateAlert: CloudUpdateAlertPayload? = nil
    @State private var showCloudUpdateConfirmAlert: Bool = false
    @State private var isFetchingCloudUpdateAlert: Bool = false
    @State private var exportPracticeToCloud: Bool = true
    @State private var exportPracticeToLocal: Bool = false
    @State private var exportPracticeSelectedSongIds: Set<UUID> = []
    @State private var exportPracticeResultMessage: String? = nil
    
    public init(engine: MultitrackAudioEngine, onDismiss: @escaping () -> Void) {
        self.engine = engine
        self.onDismiss = onDismiss
    }
    
    private func navigate(to screen: SetlistNavScreen, forward: Bool) {
        showingSetlistFilterPanel = false
        isNavigatingForward = forward
        withAnimation(PopoverSlideNavigation.animation) {
            currentScreen = screen
        }
    }

    @ViewBuilder
    private func slidePage<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .popoverSlidePage(
                background: Color(red: 0.12, green: 0.13, blue: 0.14),
                forward: isNavigatingForward
            )
    }

    public var body: some View {
        ZStack {
            switch currentScreen {
            case .main:
                slidePage { mainSetlistsView }
            case .newSetlist:
                slidePage { newSetlistView }
            case .saveAsNew:
                slidePage { saveAsNewView }
            case .setlistDetail:
                slidePage { setlistDetailView }
            case .editSetlistInfo:
                slidePage { editSetlistInfoView }
            case .setlistsBrowser:
                slidePage { setlistsBrowserView }
            case .librarySetlistDetail:
                slidePage { librarySetlistDetailView }
            case .manageServiceTypes:
                slidePage { manageServiceTypesView }
            case .editServiceType:
                slidePage { editServiceTypeView }
            case .exportReference:
                slidePage {
                    OfflineBounceSheetView(
                        engine: engine,
                        initialMode: .sessionReference,
                        lockMode: true,
                        embeddedInPopover: true
                    ) {
                        navigate(to: .main, forward: false)
                    }
                }
            case .exportPractice:
                slidePage { exportPracticeView }
            }
        }
        .frame(width: 325, height: 496)
        .background(Color(red: 0.12, green: 0.13, blue: 0.14))
        .clipped()
        .background(
            Color.clear
                .alert("Cloud Update Available", isPresented: $showCloudUpdateConfirmAlert, presenting: pendingCloudUpdateAlert) { payload in
                    Button("Cancel", role: .cancel) {
                        pendingCloudUpdateAlert = nil
                    }
                    Button("Download Update") {
                        let item = payload.item
                        let isUpdatingActive = (engine.currentSessionURL?.standardizedFileURL == item.url.standardizedFileURL) && !engine.currentSetlist.songs.isEmpty
                        pendingCloudUpdateAlert = nil
                        engine.clearCloudUpdateIndicator(
                            for: item.url,
                            revisionId: item.lastSavedRevisionId,
                            modifiedDate: item.modifiedDate
                        )
                        try? FileManager.default.startDownloadingUbiquitousItem(at: item.url)
                        loadSetlistAsync(from: item.url, refreshLibraryAfter: true, errorPrefix: "Update error", inPlace: isUpdatingActive)
                    }
                } message: { payload in
                    if let desc = payload.changeDescription?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
                        Text("Changes:\n\(desc)\n\nWould you like to download and load this update?")
                    } else {
                        Text("A newer version of \"\(payload.item.name)\" is available in the cloud. Would you like to download and load this update?")
                    }
                }
        )
        .onAppear {
            library.refreshSetlists()
        }
        .alert(
            pendingSaveTarget == .moveToCloud ? "Move to Cloud" : "Save Setlist",
            isPresented: $showSaveNotesAlert
        ) {
            TextField("Describe changes (optional)", text: $saveNotesText)
                .frame(width: 240)
            Button("Cancel", role: .cancel) {
                pendingSaveTarget = nil
            }
            Button(pendingSaveTarget == .moveToCloud ? "Move" : "Save") {
                let notes = saveNotesText.trimmingCharacters(in: .whitespacesAndNewlines)
                let desc = notes.isEmpty ? nil : notes
                let target = pendingSaveTarget
                pendingSaveTarget = nil
                switch target {
                case .quick:
                    saveSessionQuick(changeDescription: desc)
                case .cloudLibrary:
                    saveSessionToLibrary(cloud: true, changeDescription: desc)
                case .moveToCloud:
                    moveCurrentSetlistToCloud(changeDescription: desc)
                case .none:
                    break
                }
            }
        } message: {
            Text(
                pendingSaveTarget == .moveToCloud
                    ? "Moves this setlist to Cloud Setlists and removes the local copy. Add an optional note below."
                    : "Add an optional note describing your changes."
            )
        }
        .alert("Delete Service Type?", isPresented: $showingDeleteServiceTypeAlert) {
            Button("Delete", role: .destructive) {
                if let id = editingServiceTypeId {
                    let deletedName = draftServiceTypeName
                    serviceTypeManager.delete(id: id)
                    if newSetlistServiceTypeId == id {
                        newSetlistServiceTypeId = nil
                    }
                    if editSetlistServiceTypeId == id {
                        editSetlistServiceTypeId = nil
                    }
                    setlistFilter.removeServiceType(deletedName)
                    editingServiceTypeId = nil
                    navigate(to: .manageServiceTypes, forward: false)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Delete \"\(draftServiceTypeName)\"? Existing setlists will keep their Service Type label.")
        }
    }
    
    private var currentSetlistLocation: SessionStorageLocation {
        MultitrackAudioEngine.sessionStorageLocation(
            for: engine.currentSessionURL,
            cloudRootURL: library.cloudRootURL
        )
    }

    @ViewBuilder
    private func storageLocationBadge(_ location: SessionStorageLocation) -> some View {
        let iconName: String = {
            switch location {
            case .cloud: return "icloud.fill"
            case .local: return "internaldrive"
            case .unsaved: return "doc"
            }
        }()
        let fgColor: Color = {
            switch location {
            case .cloud: return Color(red: 0.45, green: 0.80, blue: 1.0)
            case .local: return Color(white: 0.65)
            case .unsaved: return Color(white: 0.60)
            }
        }()
        let bgColor: Color = {
            switch location {
            case .cloud: return Color(red: 0.12, green: 0.24, blue: 0.34)
            case .local: return Color(white: 0.20)
            case .unsaved: return Color(white: 0.18)
            }
        }()
        let helpText: String = {
            switch location {
            case .cloud: return "Loaded from Cloud Setlists"
            case .local: return "Loaded from Local Setlists"
            case .unsaved: return "Not yet saved to Local or Cloud Setlists"
            }
        }()

        HStack(spacing: 3) {
            Image(systemName: iconName)
                .font(.system(size: 8.5))
            Text(location.rawValue)
                .font(.system(size: 9, weight: .bold))
        }
        .foregroundColor(fgColor)
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(bgColor)
        .cornerRadius(3)
        .fixedSize()
        .help(helpText)
    }

    // MARK: - Shared Header

    private func setlistPopoverHeader<Left: View, Right: View>(
        title: String,
        @ViewBuilder left: () -> Left,
        @ViewBuilder right: () -> Right = { EmptyView() }
    ) -> some View {
        VStack(spacing: 0) {
            ZStack {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                HStack {
                    left()
                    Spacer()
                    right()
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 43)

            Divider()
                .background(Color.white.opacity(0.12))
        }
    }

    private func headerBackChevronButton(disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                .frame(minWidth: 24, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    // MARK: - 1. Main Setlists View
    
    private var mainSetlistsView: some View {
        VStack(spacing: 0) {
            setlistPopoverHeader(title: "Setlists") {
                Button(action: {
                    onDismiss()
                }) {
                    Text("Cancel")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                }
                .buttonStyle(.plain)
            }
            
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    // Top Actions Group
                    VStack(spacing: 0) {
                        // New Setlist (Navigates to Photo 1 screen)
                        menuRow(title: "New Setlist", showChevron: true) {
                            serviceTypeManager.reload()
                            newSetlistName = ""
                            newSetlistNameIsAuto = false
                            newSetlistDate = Date()
                            newSetlistServiceType = ""
                            newSetlistServiceTypeId = nil
                            newSetlistStartTimes = [ServiceStartTime(hour: 9, minute: 0)]
                            newSetlistShowingAddTime = false
                            if library.isCloudConnected {
                                if UserDefaults.standard.object(forKey: Self.newSetlistDefaultCloudKey) != nil {
                                    newSetlistSaveToCloud = UserDefaults.standard.bool(forKey: Self.newSetlistDefaultCloudKey)
                                } else {
                                    newSetlistSaveToCloud = true
                                }
                            } else {
                                newSetlistSaveToCloud = false
                            }
                            navigate(to: .newSetlist, forward: true)
                        }
                        
                        rowDivider
                        
                        // Open Setlist (Slide-over Browser)
                        Button(action: {
                            setlistSearchText = ""
                            library.refreshSetlists()
                            serviceTypeManager.reload()
                            navigate(to: .setlistsBrowser, forward: true)
                        }) {
                            HStack(spacing: 8) {
                                Text("Open Setlist")
                                    .font(.system(size: 13.5, weight: .regular))
                                    .foregroundColor(.white)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Color(white: 0.4))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        rowDivider

                        // Service Types Manager
                        menuRow(title: "Service Types", showChevron: true) {
                            serviceTypesReturnScreen = .main
                            serviceTypeManager.reload()
                            navigate(to: .manageServiceTypes, forward: true)
                        }
                        
                        rowDivider
                        
                        // Import from MultiTracks Playback
                        menuRow(title: "Import from Playback...", showChevron: true) {
                            onDismiss()
                            DispatchQueue.main.async {
                                NotificationCenter.default.post(name: NSNotification.Name("PlaybackOpenImportWizard"), object: nil)
                            }
                        }
                    }
                    .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                    
                    // CURRENT SETLIST Section
                    VStack(alignment: .leading, spacing: 6) {
                        Text("CURRENT SETLIST")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Color(white: 0.52))
                            .padding(.horizontal, 16)
                            .padding(.top, 16)
                        
                        // Current Setlist Card (Navigates to Photo 2 submenu)
                        Button(action: {
                            navigate(to: .setlistDetail, forward: true)
                        }) {
                            HStack(spacing: 12) {
                                // Thumbnail (2x2 grid or fallback icon)
                                setlistThumbnail
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(engine.currentSetlist.name.isEmpty ? "Untitled Setlist" : engine.currentSetlist.name)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(.white)
                                            .lineLimit(1)

                                        storageLocationBadge(currentSetlistLocation)
                                    }
                                    
                                    // User entered date and time!
                                    Text(engine.currentSetlist.formattedUserDateTime)
                                        .font(.system(size: 10.5))
                                        .foregroundColor(Color(white: 0.6))
                                        .lineLimit(1)
                                    
                                    Text("\(engine.currentSetlist.songs.count) Songs • \(engine.currentSetlist.formattedDuration)")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(Color(white: 0.6))
                                        .lineLimit(1)
                                }
                                
                                Spacer()
                                
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Color(white: 0.4))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Color(red: 0.19, green: 0.20, blue: 0.22))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    
                    // Actions below Card
                    VStack(spacing: 0) {
                        if let cloudUpdateItem = currentSetlistCloudUpdateItem {
                            Button(action: {
                                presentCloudUpdateDialog(for: cloudUpdateItem)
                            }) {
                                HStack {
                                    Text("Update Available")
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundColor(Color(red: 0.30, green: 0.88, blue: 0.98))
                                    Spacer()
                                    Image(systemName: "icloud.and.arrow.down")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(Color(red: 0.30, green: 0.88, blue: 0.98))
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            rowDivider
                        }

                        // Restore From Previous Save
                        menuRow(
                            title: "Restore From Previous Save",
                            showChevron: false,
                            isEnabled: true
                        ) {
                            restoreFromPreviousSave()
                        }
                        
                        rowDivider
                        
                        // Save
                        menuRow(title: "Save", showChevron: false) {
                            switch currentSetlistLocation {
                            case .cloud:
                                saveNotesText = ""
                                pendingSaveTarget = .quick
                                showSaveNotesAlert = true
                            case .local:
                                saveSessionQuick(changeDescription: nil)
                            case .unsaved:
                                saveSessionToLibrary(cloud: false)
                            }
                        }
                        
                        rowDivider
                        
                        // Save As New
                        menuRow(title: "Save As New", showChevron: true) {
                            let baseName = engine.currentSetlist.name.trimmingCharacters(in: .whitespacesAndNewlines)
                            saveAsNewName = baseName.isEmpty ? "Untitled Session" : "\(baseName) Copy"
                            saveAsNewNotes = ""
                            navigate(to: .saveAsNew, forward: true)
                        }

                        switch currentSetlistLocation {
                        case .local:
                            if library.isCloudConnected {
                                rowDivider
                                menuRow(title: "Move to Cloud", showChevron: false) {
                                    saveNotesText = ""
                                    pendingSaveTarget = .moveToCloud
                                    showSaveNotesAlert = true
                                }
                            }
                        case .cloud:
                            rowDivider
                            menuRow(title: "Duplicate to Local", showChevron: false) {
                                duplicateCurrentSetlistToLocal()
                            }
                        case .unsaved:
                            if library.isCloudConnected {
                                rowDivider
                                menuRow(title: "Save to Cloud Setlists", showChevron: false) {
                                    saveNotesText = ""
                                    pendingSaveTarget = .cloudLibrary
                                    showSaveNotesAlert = true
                                }
                            }
                            rowDivider
                            menuRow(title: "Save to Local Setlists", showChevron: false) {
                                saveSessionToLibrary(cloud: false)
                            }
                        }

                        rowDivider

                        // Export Session Reference Track (5.3A)
                        menuRow(title: "Export Reference Track...", showChevron: true) {
                            navigate(to: .exportReference, forward: true)
                        }

                        rowDivider

                        menuRow(title: "Export Practice Bundle...", showChevron: true) {
                            exportPracticeResultMessage = nil
                            exportPracticeToCloud = library.isCloudConnected
                            exportPracticeToLocal = !library.isCloudConnected
                            exportPracticeSelectedSongIds = Set(engine.currentSetlist.songs.filter { !$0.skipInJellyCharts }.map(\.id))
                            navigate(to: .exportPractice, forward: true)
                        }
                    }
                    .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                    .padding(.top, 4)
                    
                    // Destructive Section
                    VStack(alignment: .leading, spacing: 6) {
                        Button(action: {
                            showingDeleteConfirmation = true
                        }) {
                            HStack {
                                Text("Delete All Cloud Setlists From Device")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundColor(Color(red: 0.95, green: 0.25, blue: 0.25))
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        
                        Text("Removes downloaded Cloud setlists and cached Cloud stems from this device. Your Cloud files and all Local setlists and songs stay untouched.")
                            .font(.system(size: 10))
                            .foregroundColor(Color(white: 0.48))
                            .padding(.horizontal, 16)
                            .padding(.bottom, 12)
                    }
                    .padding(.top, 14)
                    
                    if let status = statusMessage {
                        Text(status)
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                    }
                }
            }
        }
        .alert("Delete All Cloud Setlists From Device?", isPresented: $showingDeleteConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Remove Cloud Data", role: .destructive) {
                let wasCloudSession = (currentSetlistLocation == .cloud)
                if wasCloudSession {
                    library.deleteAllCloudSetlistsFromDevice(isActiveSessionCloud: true)
                    engine.newSession(name: "New Setlist")
                } else {
                    let activeIds = engine.activeSessionSongAndTrackIds()
                    library.deleteAllCloudSetlistsFromDevice(
                        additionalProtectedSongIds: activeIds.songIds,
                        additionalProtectedTrackIds: activeIds.trackIds,
                        isActiveSessionCloud: false
                    )
                }
                onDismiss()
            }
        } message: {
            Text("Downloaded Cloud setlists, Cloud song stems, and cached Cloud audio will be removed from this Mac. Your files remain in Cloud, and all Local setlists and Local songs will stay untouched.")
        }
    }
    
    // MARK: - Save As New View

    private var saveAsNewView: some View {
        let isCloud = (currentSetlistLocation == .cloud && library.cloudSetlistsDirectory != nil)
        let isSaveEnabled = !saveAsNewName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(spacing: 0) {
            setlistPopoverHeader(title: "Save As New") {
                headerBackChevronButton {
                    navigate(to: .main, forward: false)
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    VStack(spacing: 0) {
                        HStack {
                            Text("Name")
                                .font(.system(size: 13.5))
                                .foregroundColor(.white)

                            Spacer()

                            RightAlignedTextField("Setlist Name", text: $saveAsNewName, fontSize: 13.5, textColor: .white)
                                .frame(maxWidth: 185)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)

                        rowDivider

                        HStack {
                            Text("Destination")
                                .font(.system(size: 13.5))
                                .foregroundColor(.white)

                            Spacer()

                            HStack(spacing: 5) {
                                Image(systemName: isCloud ? "icloud" : "internaldrive")
                                    .font(.system(size: 12, weight: .medium))
                                Text(isCloud ? "Cloud Library" : "Local Library")
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                            .foregroundColor(isCloud ? Color(red: 0.28, green: 0.68, blue: 0.98) : Color(white: 0.72))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)

                        if isCloud {
                            rowDivider

                            HStack {
                                Text("Notes")
                                    .font(.system(size: 13.5))
                                    .foregroundColor(.white)

                                Spacer()

                                RightAlignedTextField("Optional", text: $saveAsNewNotes, fontSize: 13.5, textColor: .white)
                                    .frame(maxWidth: 185)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                        }
                    }
                    .background(Color(red: 0.16, green: 0.17, blue: 0.19))
                    .cornerRadius(10)

                    Button(action: {
                        commitSaveSessionAsNew()
                    }) {
                        Text(isCloud ? "Save to Cloud Library" : "Save to Local Library")
                            .font(.system(size: 13.5, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!isSaveEnabled)
                }
                .padding(16)
            }
        }
    }

    // MARK: - 2. New Setlist View (Matching Photo 1)
    
    private var newSetlistView: some View {
        VStack(spacing: 0) {
            setlistPopoverHeader(title: "New Setlist") {
                headerBackChevronButton {
                    navigate(to: .main, forward: false)
                }
            } right: {
                let isCreateEnabled = !newSetlistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                Button(action: {
                    createNewSetlistAction()
                }) {
                    Text("Create")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(isCreateEnabled ? Color(red: 0.28, green: 0.68, blue: 0.98) : Color(white: 0.40))
                }
                .buttonStyle(.plain)
                .disabled(!isCreateEnabled)
            }
            
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    // Form fields card
                    VStack(spacing: 0) {
                        // 1. Name Row
                        HStack {
                            HStack(spacing: 6) {
                                Text("Name")
                                    .font(.system(size: 13.5))
                                    .foregroundColor(.white)
                                if newSetlistNameIsAuto && newSetlistServiceTypeId != nil {
                                    Text("Auto")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundColor(Color(white: 0.72))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(Color.white.opacity(0.10))
                                        .cornerRadius(3)
                                }
                            }
                            
                            Spacer()
                            
                            RightAlignedTextField("Setlist Name", text: $newSetlistName, fontSize: 13.5, textColor: .white)
                                .frame(maxWidth: 180)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .onChange(of: newSetlistName) { _, _ in
                            if !isApplyingAutoName {
                                newSetlistNameIsAuto = false
                            }
                        }
                        
                        rowDivider
                        
                        // 2. Date Row
                        InlineSetlistDatePickerRow(selectedDate: $newSetlistDate)
                            .onChange(of: newSetlistDate) { _, newDate in
                                if newSetlistNameIsAuto,
                                   let profile = serviceTypeManager.profile(forId: newSetlistServiceTypeId) {
                                    isApplyingAutoName = true
                                    newSetlistName = profile.renderSetlistName(for: newDate)
                                    DispatchQueue.main.async {
                                        isApplyingAutoName = false
                                    }
                                }
                            }
                    }
                    .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                    
                    // Service Type & Service Times Group
                    VStack(spacing: 0) {
                        // 3. Service Type Picker Row
                        HStack {
                            Text("Service Type")
                                .font(.system(size: 13.5))
                                .foregroundColor(.white)
                            
                            Spacer()
                            
                            serviceTypeMenuPicker(
                                selectedId: newSetlistServiceTypeId,
                                selectedName: newSetlistServiceType,
                                returnScreen: .newSetlist,
                                onSelect: { profile in
                                    applyServiceTypeToNewSetlist(profile)
                                }
                            )
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        
                        rowDivider
                        
                        // 4. Service Times Row (multiple removable chips + Add Time)
                        serviceTimesEditorSection(
                            times: $newSetlistStartTimes,
                            isAddingTime: $newSetlistShowingAddTime,
                            pendingTime: $newSetlistPendingTime
                        )
                    }
                    .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                    .padding(.top, 16)

                    // Location Card (Cloud / Local)
                    VStack(spacing: 0) {
                        HStack {
                            Text("Location")
                                .font(.system(size: 13.5))
                                .foregroundColor(.white)

                            Spacer()

                            HStack(spacing: 2) {
                                let isCloudSelected = newSetlistSaveToCloud && library.isCloudConnected
                                Button(action: {
                                    newSetlistSaveToCloud = true
                                }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "icloud.fill")
                                            .font(.system(size: 11))
                                        Text("Cloud")
                                            .font(.system(size: 12, weight: .semibold))
                                    }
                                    .foregroundColor(isCloudSelected ? .white : Color(white: 0.65))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(isCloudSelected ? Color(red: 0.16, green: 0.42, blue: 0.68) : Color.clear)
                                    .cornerRadius(5)
                                }
                                .buttonStyle(.plain)
                                .disabled(!library.isCloudConnected)
                                .opacity(library.isCloudConnected ? 1.0 : 0.38)

                                let isLocalSelected = !newSetlistSaveToCloud || !library.isCloudConnected
                                Button(action: {
                                    newSetlistSaveToCloud = false
                                }) {
                                    HStack(spacing: 5) {
                                        Image(systemName: "internaldrive")
                                            .font(.system(size: 11))
                                        Text("Local")
                                            .font(.system(size: 12, weight: .semibold))
                                    }
                                    .foregroundColor(isLocalSelected ? .white : Color(white: 0.65))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(isLocalSelected ? Color(white: 0.28) : Color.clear)
                                    .cornerRadius(5)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(2)
                            .background(Color(white: 0.10))
                            .cornerRadius(6)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                    }
                    .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                    .padding(.top, 16)

                    Text(
                        !library.isCloudConnected
                            ? "Connect Cloud Library in Settings to create Cloud setlists."
                            : (newSetlistSaveToCloud
                                ? "Saves to Cloud Setlists and syncs across your connected devices."
                                : "Saves locally on this Mac only.")
                    )
                    .font(.system(size: 11))
                    .foregroundColor(Color(white: 0.52))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                }
            }
        }
    }
    
    private func createNewSetlistAction() {
        let name = newSetlistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        
        // Merge date with earliest service start time (default 9:00 AM)
        let sortedTimes = Array(Set(newSetlistStartTimes)).sorted()
        let earliest = sortedTimes.first ?? ServiceStartTime(hour: 9, minute: 0)
        let mergedDate = earliest.toDate(on: newSetlistDate)
        let formattedTimes = sortedTimes.map(\.formatted)
        let timeString: String? = formattedTimes.isEmpty ? nil : formattedTimes.joined(separator: ", ")

        let saveToCloud = newSetlistSaveToCloud && library.isCloudConnected && library.cloudSetlistsDirectory != nil
        if library.isCloudConnected {
            UserDefaults.standard.set(saveToCloud, forKey: Self.newSetlistDefaultCloudKey)
        }
        
        let normalizedServiceType = ServiceTypeManager.normalizedServiceTypeName(newSetlistServiceType)
        engine.newSession(
            name: name,
            date: mergedDate,
            serviceType: normalizedServiceType,
            serviceTypeId: normalizedServiceType == nil ? nil : newSetlistServiceTypeId,
            serviceTime: timeString,
            serviceTimes: formattedTimes.isEmpty ? nil : formattedTimes
        )

        let destination = LibraryBrowserManager.resolveNewSetlistDestinationURL(
            name: name,
            saveToCloud: saveToCloud,
            cloudSetlistsDirectory: library.cloudSetlistsDirectory,
            localSetlistsDirectory: library.setlistsDirectory
        )
        let targetDir = destination.url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let revisionId = UUID()
        engine.currentSessionURL = destination.url
        engine.clearSaveAndCloudUpdateIndicators(revisionId: revisionId, targetURLs: [destination.url])
        onDismiss()

        Task { @MainActor in
            do {
                try await engine.saveSessionAsync(
                    to: destination.url,
                    changeDescription: destination.isCloud ? "Created setlist" : nil,
                    revisionId: revisionId
                )
                library.refreshSetlists()
            } catch {
                if engine.currentSessionURL == destination.url {
                    engine.currentSessionURL = nil
                }
                print("Create setlist save error: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - 2b. Edit Setlist Info View

    private func openEditSetlistInfo() {
        serviceTypeManager.reload()
        editSetlistTarget = .currentSetlist
        editSetlistInfoError = nil
        isSavingLibrarySetlistInfo = false
        editSetlistName = engine.currentSetlist.name
        let baseDate = engine.currentSetlist.scheduledDate ?? engine.currentSetlist.date
        editSetlistDate = baseDate

        let parsedTimes = engine.currentSetlist.resolvedServiceStartTimes
        editSetlistStartTimes = parsedTimes
        editSetlistShowingAddTime = false
        let earliest = parsedTimes.first ?? ServiceStartTime(date: baseDate)
        editSetlistTime = earliest.toDate(on: baseDate)

        let matchedProfile = serviceTypeManager.profile(
            forId: engine.currentSetlist.serviceTypeId,
            fallbackName: engine.currentSetlist.serviceType
        )
        editSetlistServiceTypeId = matchedProfile?.id ?? engine.currentSetlist.serviceTypeId
        editSetlistServiceType = engine.currentSetlist.serviceType ?? matchedProfile?.name ?? ""

        navigate(to: .editSetlistInfo, forward: true)
    }

    private func openEditLibrarySetlistInfo(_ item: SetlistLibraryItem) {
        serviceTypeManager.reload()
        editSetlistTarget = .librarySetlist(item)
        editSetlistInfoError = nil
        isSavingLibrarySetlistInfo = false
        editSetlistName = item.name
        let baseDate = item.scheduledDate ?? item.modifiedDate
        editSetlistDate = baseDate

        let fromArray = ServiceStartTime.parse(item.serviceTimes)
        let parsedTimes = !fromArray.isEmpty ? fromArray : ServiceStartTime.parse(item.serviceTime)
        editSetlistStartTimes = parsedTimes
        editSetlistShowingAddTime = false
        let earliest = parsedTimes.first ?? ServiceStartTime(date: baseDate)
        editSetlistTime = earliest.toDate(on: baseDate)

        let matchedProfile = serviceTypeManager.profile(
            forId: item.serviceTypeId,
            fallbackName: item.serviceType
        )
        editSetlistServiceTypeId = matchedProfile?.id ?? item.serviceTypeId
        editSetlistServiceType = ServiceTypeManager.normalizedServiceTypeName(item.serviceType) ?? matchedProfile?.name ?? ""

        navigate(to: .editSetlistInfo, forward: true)
    }

    private var editSetlistInfoView: some View {
        let backScreen: SetlistNavScreen = {
            if case .librarySetlist = editSetlistTarget {
                return .librarySetlistDetail
            }
            return .setlistDetail
        }()

        return VStack(spacing: 0) {
            setlistPopoverHeader(title: "Setlist Info") {
                headerBackChevronButton(disabled: isSavingLibrarySetlistInfo) {
                    navigate(to: backScreen, forward: false)
                }
            } right: {
                let isSaveEnabled = !editSetlistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSavingLibrarySetlistInfo
                Button(action: {
                    saveSetlistInfoAction()
                }) {
                    if isSavingLibrarySetlistInfo {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.8)
                    } else {
                        Text("Save")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(isSaveEnabled ? Color(red: 0.28, green: 0.68, blue: 0.98) : Color(white: 0.40))
                    }
                }
                .buttonStyle(.plain)
                .disabled(!isSaveEnabled)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    // Form fields card
                    VStack(spacing: 0) {
                        // 1. Name Row
                        HStack {
                            Text("Name")
                                .font(.system(size: 13.5))
                                .foregroundColor(.white)

                            Spacer()

                            RightAlignedTextField("Setlist Name", text: $editSetlistName, fontSize: 13.5, textColor: .white)
                                .frame(maxWidth: 180)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)

                        rowDivider

                        // 2. Date Row
                        InlineSetlistDatePickerRow(selectedDate: $editSetlistDate)
                    }
                    .background(Color(red: 0.16, green: 0.17, blue: 0.18))

                    // Service Type & Service Times Group
                    VStack(spacing: 0) {
                        // 3. Service Type Picker Row
                        HStack {
                            Text("Service Type")
                                .font(.system(size: 13.5))
                                .foregroundColor(.white)

                            Spacer()

                            serviceTypeMenuPicker(
                                selectedId: editSetlistServiceTypeId,
                                selectedName: editSetlistServiceType,
                                returnScreen: .editSetlistInfo,
                                onSelect: { profile in
                                    editSetlistServiceTypeId = profile?.id
                                    editSetlistServiceType = profile?.name ?? ""
                                    if let profile, !profile.startTimes.isEmpty {
                                        editSetlistStartTimes = profile.startTimes
                                    }
                                }
                            )
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)

                        rowDivider

                        // 4. Service Times Row (multiple removable chips + optional Apply Defaults)
                        let selectedEditProfile = serviceTypeManager.profile(forId: editSetlistServiceTypeId)
                        let offerApplyTimes = (selectedEditProfile.map { !$0.startTimes.isEmpty && $0.startTimes != editSetlistStartTimes } ?? false)
                        serviceTimesEditorSection(
                            times: $editSetlistStartTimes,
                            isAddingTime: $editSetlistShowingAddTime,
                            pendingTime: $editSetlistPendingTime,
                            applyProfileTimesAction: offerApplyTimes ? {
                                if let times = selectedEditProfile?.startTimes {
                                    editSetlistStartTimes = times
                                }
                            } : nil
                        )
                    }
                    .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                    .padding(.top, 16)

                    if let errorMessage = editSetlistInfoError {
                        Text(errorMessage)
                            .font(.system(size: 11.5))
                            .foregroundColor(Color(red: 1.0, green: 0.45, blue: 0.45))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                    }
                }
            }
        }
    }

    private func saveSetlistInfoAction() {
        let name = editSetlistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isSavingLibrarySetlistInfo else { return }

        let sortedTimes = Array(Set(editSetlistStartTimes)).sorted()
        let earliest = sortedTimes.first ?? ServiceStartTime(hour: 9, minute: 0)
        let mergedDate = earliest.toDate(on: editSetlistDate)
        let formattedTimes = sortedTimes.map(\.formatted)
        let timeString: String? = formattedTimes.isEmpty ? nil : formattedTimes.joined(separator: ", ")

        let normalizedServiceType = ServiceTypeManager.normalizedServiceTypeName(editSetlistServiceType)
        let effectiveServiceTypeId: UUID? = normalizedServiceType == nil ? nil : editSetlistServiceTypeId

        switch editSetlistTarget {
        case .currentSetlist:
            engine.currentSetlist.name = name
            engine.currentSetlist.date = mergedDate
            engine.currentSetlist.scheduledDate = mergedDate
            engine.currentSetlist.serviceTime = timeString
            engine.currentSetlist.serviceTimes = formattedTimes.isEmpty ? nil : formattedTimes
            engine.currentSetlist.serviceType = normalizedServiceType
            engine.currentSetlist.serviceTypeId = effectiveServiceTypeId
            engine.markSessionChanged()
            engine.objectWillChange.send()
            navigate(to: .setlistDetail, forward: false)

        case .librarySetlist(let item):
            let update = SessionMetadataUpdate(
                name: name,
                date: mergedDate,
                scheduledDate: mergedDate,
                serviceType: normalizedServiceType,
                serviceTypeId: effectiveServiceTypeId,
                serviceTime: timeString,
                serviceTimes: formattedTimes.isEmpty ? nil : formattedTimes,
                changeDescription: item.source == .cloud ? "Updated setlist info" : nil,
                revisionId: UUID()
            )
            isSavingLibrarySetlistInfo = true
            editSetlistInfoError = nil
            Task.detached(priority: .userInitiated) {
                do {
                    let updatedMeta = try PlaybackFileManager.shared.updateSessionMetadata(at: item.url, update: update)
                    await MainActor.run {
                        self.isSavingLibrarySetlistInfo = false
                        let now = Date()
                        let updatedItem = self.library.applyUpdatedSetlistMetadata(
                            url: item.url,
                            meta: updatedMeta,
                            modifiedDate: now
                        )
                        self.engine.applyExternalSetlistMetadataUpdate(
                            for: item.url,
                            meta: updatedMeta,
                            modifiedDate: now
                        )
                        if let updatedItem {
                            self.selectedLibrarySetlist = updatedItem
                        }
                        self.library.refreshSetlists()
                        self.navigate(to: .librarySetlistDetail, forward: false)
                    }
                } catch {
                    await MainActor.run {
                        self.isSavingLibrarySetlistInfo = false
                        self.editSetlistInfoError = error.localizedDescription
                    }
                }
            }
        }
    }
    
    // MARK: - 3. Current Setlist Detail View (Matching Photo 2)
    
    private var setlistDetailView: some View {
        VStack(spacing: 0) {
            setlistPopoverHeader(title: "Setlist") {
                headerBackChevronButton {
                    navigate(to: .main, forward: false)
                }
            }
            
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    // Top Card: Artwork + Setlist Name + User Date/Time + Songs Count
                    Button(action: openEditSetlistInfo) {
                        HStack(spacing: 12) {
                            setlistThumbnail
                            
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(engine.currentSetlist.name.isEmpty ? "Untitled Setlist" : engine.currentSetlist.name)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(.white)
                                        .lineLimit(1)

                                    storageLocationBadge(currentSetlistLocation)
                                }
                                
                                Text(engine.currentSetlist.formattedUserDateTime)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(Color(white: 0.6))
                                    .lineLimit(1)
                                
                                HStack(spacing: 5) {
                                    Text("\(engine.currentSetlist.songs.count) Songs • \(engine.currentSetlist.formattedDuration)")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(Color(white: 0.6))
                                        .lineLimit(1)

                                    if let serviceType = ServiceTypeManager.normalizedServiceTypeName(engine.currentSetlist.serviceType) {
                                        Text(serviceType)
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundColor(Color(white: 0.84))
                                            .lineLimit(1)
                                            .padding(.horizontal, 4.5)
                                            .padding(.vertical, 1)
                                            .background(Color.white.opacity(0.09))
                                            .cornerRadius(3)
                                    }
                                }
                            }
                            
                            Spacer()
                            
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 13))
                                .foregroundColor(isHoveringCurrentSetlistHeader ? Color(red: 0.28, green: 0.68, blue: 0.98) : Color(white: 0.50))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(isHoveringCurrentSetlistHeader ? Color(red: 0.20, green: 0.21, blue: 0.23) : Color(red: 0.16, green: 0.17, blue: 0.18))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isHoveringCurrentSetlistHeader = $0 }
                    .help("Edit Setlist Info")
                    
                    // SONGS Section Header
                    Text("SONGS")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Color(white: 0.52))
                        .padding(.horizontal, 16)
                        .padding(.top, 14)
                        .padding(.bottom, 6)
                    
                    // Song List
                    if engine.currentSetlist.songs.isEmpty {
                        HStack {
                            Spacer()
                            Text("No songs in setlist")
                                .font(.system(size: 12))
                                .foregroundColor(Color(white: 0.45))
                                .padding(.vertical, 20)
                            Spacer()
                        }
                        .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(engine.currentSetlist.songs.enumerated()), id: \.element.id) { index, song in
                                HStack(spacing: 12) {
                                    // Song thumbnail
                                    if let img = song.albumArtwork {
                                        Image(nsImage: img)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 36, height: 36)
                                            .clipped()
                                            .cornerRadius(3)
                                    } else {
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(coverGradient(for: index))
                                            .frame(width: 36, height: 36)
                                            .overlay(
                                                Text(song.title.prefix(2).uppercased())
                                                    .font(.system(size: 11, weight: .black))
                                                    .foregroundColor(.white.opacity(0.85))
                                            )
                                    }
                                    
                                    let activeArrangementTitle: String = {
                                        if let activeId = song.activeArrangementId,
                                           let match = song.savedArrangements.first(where: { $0.id == activeId }) {
                                            return match.name
                                        }
                                        return "Default Arrangement"
                                    }()

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(song.title)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundColor(.white)
                                            .lineLimit(1)
                                        
                                        Text(activeArrangementTitle)
                                            .font(.system(size: 10))
                                            .foregroundColor(Color(white: 0.55))
                                            .lineLimit(1)
                                        
                                        Text("\(song.formattedDuration) • \(song.effectiveKey) • \(Int(song.bpm)) BPM")
                                            .font(.system(size: 10))
                                            .foregroundColor(Color(white: 0.55))
                                            .lineLimit(1)
                                    }
                                    
                                    Spacer()
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                                
                                if index < engine.currentSetlist.songs.count - 1 {
                                    rowDivider
                                }
                            }
                        }
                        .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                    }
                    
                    // Bottom Destructive: Delete Setlist (Photo 2)
                    VStack(spacing: 0) {
                        Button(action: {
                            showingDeleteSetlistAlert = true
                        }) {
                            HStack {
                                Text("Delete Setlist")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundColor(Color(red: 0.95, green: 0.25, blue: 0.25))
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 16)
                }
            }
        }
        .alert("Delete Setlist?", isPresented: $showingDeleteSetlistAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Delete", role: .destructive) {
                if let sessionURL = engine.currentSessionURL {
                    let standardizedSession = sessionURL.standardizedFileURL.path
                    if let matchingItem = library.setlists.first(where: { $0.url.standardizedFileURL.path == standardizedSession }) {
                        try? library.deleteSetlist(matchingItem)
                    } else if FileManager.default.fileExists(atPath: sessionURL.path) {
                        try? FileManager.default.removeItem(at: sessionURL)
                        library.refreshSetlists()
                    }
                }
                engine.newSession(name: "New Setlist")
                navigate(to: .main, forward: false)
            }
        } message: {
            Text("Are you sure you want to delete '\(engine.currentSetlist.name)'? This action cannot be undone.")
        }
    }
    
    // MARK: - Service Types Helpers & Management Views

    private func applyServiceTypeToNewSetlist(_ profile: ServiceTypeProfile?) {
        newSetlistServiceTypeId = profile?.id
        newSetlistServiceType = profile?.name ?? ""
        guard let profile else { return }

        if profile.defaultWeekday != nil {
            newSetlistDate = profile.nextOccurrenceDate(from: Date())
        }
        newSetlistStartTimes = profile.startTimes
        if library.isCloudConnected {
            newSetlistSaveToCloud = profile.defaultSaveToCloud
        }
        if newSetlistNameIsAuto || newSetlistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            isApplyingAutoName = true
            newSetlistName = profile.renderSetlistName(for: newSetlistDate)
            newSetlistNameIsAuto = true
            DispatchQueue.main.async {
                isApplyingAutoName = false
            }
        }
    }

    @ViewBuilder
    private func serviceTypeMenuPicker(
        selectedId: UUID?,
        selectedName: String,
        returnScreen: SetlistNavScreen,
        onSelect: @escaping (ServiceTypeProfile?) -> Void
    ) -> some View {
        let displayLabel: String = {
            if let profile = serviceTypeManager.profile(forId: selectedId) {
                return profile.name
            }
            return ServiceTypeManager.normalizedServiceTypeName(selectedName) ?? "None"
        }()

        Menu {
            Button(action: {
                onSelect(nil)
            }) {
                if selectedId == nil && ServiceTypeManager.normalizedServiceTypeName(selectedName) == nil {
                    Label("None", systemImage: "checkmark")
                } else {
                    Text("None")
                }
            }
            if !serviceTypeManager.serviceTypes.isEmpty {
                Divider()
                ForEach(serviceTypeManager.serviceTypes) { profile in
                    Button(action: {
                        onSelect(profile)
                    }) {
                        let subtitle = profile.startTimes.isEmpty
                            ? profile.weekdaySummary
                            : "\(profile.weekdaySummary) • \(profile.formattedStartTimes)"
                        let title = "\(profile.name) (\(subtitle))"
                        if selectedId == profile.id {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }
            }
            Divider()
            Button("Manage Service Types...") {
                serviceTypesReturnScreen = returnScreen
                serviceTypeManager.reload()
                navigate(to: .manageServiceTypes, forward: true)
            }
        } label: {
            HStack(spacing: 4) {
                Text(displayLabel)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundColor(displayLabel == "None" ? Color(white: 0.55) : Color(red: 0.28, green: 0.68, blue: 0.98))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
            }
            .frame(maxWidth: 180, alignment: .trailing)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func serviceTimesEditorSection(
        times: Binding<[ServiceStartTime]>,
        isAddingTime: Binding<Bool>,
        pendingTime: Binding<Date>,
        applyProfileTimesAction: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Service Times")
                    .font(.system(size: 13.5))
                    .foregroundColor(.white)

                Spacer()

                if let applyProfileTimesAction {
                    Button("Apply Defaults") {
                        applyProfileTimesAction()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(Color(white: 0.68))
                }

                Button(action: {
                    isAddingTime.wrappedValue.toggle()
                }) {
                    Text(isAddingTime.wrappedValue ? "Done" : "+ Add Time")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                }
                .buttonStyle(.plain)
            }

            if times.wrappedValue.isEmpty {
                Text("No start times set")
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(white: 0.45))
            } else {
                ServiceTimeChipsFlowLayout(spacing: 6) {
                    ForEach(times.wrappedValue, id: \.self) { time in
                        HStack(spacing: 5) {
                            Text(time.formatted)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.white)
                            Button(action: {
                                times.wrappedValue.removeAll { $0 == time }
                            }) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundColor(Color(white: 0.60))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.10))
                        .cornerRadius(5)
                    }
                }
            }

            if isAddingTime.wrappedValue {
                HStack(spacing: 8) {
                    DatePicker(
                        "",
                        selection: pendingTime,
                        displayedComponents: [.hourAndMinute]
                    )
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .colorScheme(.dark)

                    Spacer()

                    Button("Add") {
                        let newTime = ServiceStartTime(date: pendingTime.wrappedValue)
                        var updated = Set(times.wrappedValue)
                        updated.insert(newTime)
                        times.wrappedValue = updated.sorted()
                        isAddingTime.wrappedValue = false
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color(red: 0.28, green: 0.68, blue: 0.98))
                    .cornerRadius(5)
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func beginNewServiceType() {
        editingServiceTypeId = nil
        draftServiceTypeName = ""
        draftServiceTypeWeekday = nil
        draftServiceTypeStartTimes = [ServiceStartTime(hour: 9, minute: 0)]
        draftServiceTypeShowingAddTime = false
        draftServiceTypeTemplate = "{Name} - {M.d.yy}"
        draftServiceTypeDefaultCloud = library.isCloudConnected
        navigate(to: .editServiceType, forward: true)
    }

    private func beginEditServiceType(_ profile: ServiceTypeProfile) {
        editingServiceTypeId = profile.id
        draftServiceTypeName = profile.name
        draftServiceTypeWeekday = profile.defaultWeekday
        draftServiceTypeStartTimes = profile.startTimes
        draftServiceTypeShowingAddTime = false
        draftServiceTypeTemplate = profile.nameTemplate ?? ""
        draftServiceTypeDefaultCloud = profile.defaultSaveToCloud
        navigate(to: .editServiceType, forward: true)
    }

    private func saveDraftServiceType() {
        let trimmedName = draftServiceTypeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        let oldName = editingServiceTypeId.flatMap { serviceTypeManager.profile(forId: $0)?.name }
        let profile = ServiceTypeProfile(
            id: editingServiceTypeId ?? UUID(),
            name: trimmedName,
            defaultWeekday: draftServiceTypeWeekday,
            startTimes: draftServiceTypeStartTimes,
            nameTemplate: draftServiceTypeTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : draftServiceTypeTemplate,
            defaultSaveToCloud: draftServiceTypeDefaultCloud,
            updatedAt: Date()
        )
        serviceTypeManager.save(profile)

        if let oldName {
            setlistFilter.renameServiceType(from: oldName, to: profile.name)
        }
        if newSetlistServiceTypeId == profile.id {
            applyServiceTypeToNewSetlist(profile)
        }
        if editSetlistServiceTypeId == profile.id {
            editSetlistServiceType = profile.name
            if !profile.startTimes.isEmpty {
                editSetlistStartTimes = profile.startTimes
            }
        }
        navigate(to: .manageServiceTypes, forward: false)
    }

    private var manageServiceTypesView: some View {
        let unlinkedNames = serviceTypeManager.unlinkedServiceTypeNames(from: library.setlists)
        return VStack(spacing: 0) {
            setlistPopoverHeader(title: "Service Types") {
                headerBackChevronButton {
                    navigate(to: serviceTypesReturnScreen, forward: false)
                }
            } right: {
                Button(action: beginNewServiceType) {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                }
                .buttonStyle(.plain)
                .help("New Service Type")
            }

            if library.isCloudConnected {
                HStack(spacing: 6) {
                    Image(systemName: "icloud.fill")
                        .font(.system(size: 10))
                        .foregroundColor(Color(red: 0.30, green: 0.85, blue: 0.98))
                    Text("Synced with Cloud Library")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Color(white: 0.78))
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(Color(red: 0.30, green: 0.85, blue: 0.98).opacity(0.08))
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if serviceTypeManager.serviceTypes.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "calendar.badge.plus")
                                .font(.system(size: 24))
                                .foregroundColor(Color(white: 0.45))
                            Text("No Service Types Yet")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                            Text("Create reusable profiles with default days, multiple start times, and auto-name templates.")
                                .font(.system(size: 11))
                                .foregroundColor(Color(white: 0.55))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 20)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 26)
                        .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                        .cornerRadius(10)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(serviceTypeManager.serviceTypes.enumerated()), id: \.element.id) { idx, profile in
                                Button(action: {
                                    beginEditServiceType(profile)
                                }) {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2.5) {
                                            HStack(spacing: 6) {
                                                Text(profile.name)
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundColor(.white)
                                                    .lineLimit(1)
                                                    .truncationMode(.tail)
                                                Text(profile.defaultSaveToCloud ? "Cloud" : "Local")
                                                    .font(.system(size: 9, weight: .semibold))
                                                    .foregroundColor(Color(white: 0.68))
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Color.white.opacity(0.09))
                                                    .cornerRadius(3)
                                            }
                                            Text(profile.startTimes.isEmpty ? "\(profile.weekdaySummary) • No times" : "\(profile.weekdaySummary) • \(profile.formattedStartTimes)")
                                                .font(.system(size: 10.5))
                                                .foregroundColor(Color(white: 0.55))
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundColor(Color(white: 0.38))
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if idx < serviceTypeManager.serviceTypes.count - 1 {
                                    rowDivider
                                }
                            }
                        }
                        .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                        .cornerRadius(10)
                    }

                    if !unlinkedNames.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("FOUND IN EXISTING SETLISTS")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundColor(Color(white: 0.50))

                            ForEach(unlinkedNames, id: \.self) { name in
                                HStack {
                                    Text(name)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundColor(.white.opacity(0.9))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Spacer()
                                    Button("+ Add") {
                                        let imported = serviceTypeManager.importFromExistingSetlistName(name)
                                        beginEditServiceType(imported)
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.09))
                                    .cornerRadius(5)
                                }
                            }
                        }
                        .padding(12)
                        .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                        .cornerRadius(10)
                    }

                    Button(action: beginNewServiceType) {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 13))
                            Text("New Service Type")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                        .cornerRadius(10)
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)
            }
        }
    }

    private var editServiceTypeView: some View {
        let canSave = !draftServiceTypeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let previewProfile = ServiceTypeProfile(
            name: draftServiceTypeName,
            defaultWeekday: draftServiceTypeWeekday,
            startTimes: draftServiceTypeStartTimes,
            nameTemplate: draftServiceTypeTemplate,
            defaultSaveToCloud: draftServiceTypeDefaultCloud
        )
        let previewDate = previewProfile.nextOccurrenceDate(from: Date())
        let previewText = previewProfile.renderSetlistName(for: previewDate)

        return VStack(spacing: 0) {
            setlistPopoverHeader(title: editingServiceTypeId == nil ? "New Service Type" : "Edit Service Type") {
                headerBackChevronButton {
                    navigate(to: .manageServiceTypes, forward: false)
                }
            } right: {
                Button("Save") {
                    saveDraftServiceType()
                }
                .buttonStyle(.plain)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(canSave ? Color(red: 0.28, green: 0.68, blue: 0.98) : Color(white: 0.40))
                .disabled(!canSave)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    // Name & Default Day
                    VStack(spacing: 0) {
                        HStack {
                            Text("Name")
                                .font(.system(size: 13))
                                .foregroundColor(.white)
                            Spacer()
                            RightAlignedTextField("e.g. Sunday Morning", text: $draftServiceTypeName, fontSize: 13, textColor: .white)
                                .frame(maxWidth: 175)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                        rowDivider

                        HStack {
                            Text("Default Day")
                                .font(.system(size: 13))
                                .foregroundColor(.white)
                            Spacer()
                            Picker("Default Day", selection: $draftServiceTypeWeekday) {
                                ForEach(ServiceTypeProfile.weekdayOptions, id: \.label) { opt in
                                    Text(opt.label).tag(opt.value)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 118, alignment: .trailing)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                    }
                    .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                    .cornerRadius(10)

                    // Start Times
                    VStack(spacing: 0) {
                        serviceTimesEditorSection(
                            times: $draftServiceTypeStartTimes,
                            isAddingTime: $draftServiceTypeShowingAddTime,
                            pendingTime: $draftServiceTypePendingTime
                        )
                    }
                    .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                    .cornerRadius(10)

                    // Auto-Name Template
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Auto-Name Template")
                            .font(.system(size: 13))
                            .foregroundColor(.white)

                        TextField("{Name} - {M.d.yy}", text: $draftServiceTypeTemplate)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.28))
                            .cornerRadius(6)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
                            )

                        ServiceTimeChipsFlowLayout(spacing: 5) {
                            ForEach(ServiceTypeProfile.templateTokens, id: \.self) { token in
                                Button(token) {
                                    let needsSpace = !draftServiceTypeTemplate.isEmpty
                                        && !draftServiceTypeTemplate.hasSuffix(" ")
                                        && !draftServiceTypeTemplate.hasSuffix("-")
                                    draftServiceTypeTemplate += (needsSpace ? " " : "") + token
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.09))
                                .cornerRadius(4)
                            }
                        }

                        HStack {
                            Text("Preview")
                                .font(.system(size: 10.5))
                                .foregroundColor(Color(white: 0.50))
                            Spacer()
                            Text(previewText)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.white.opacity(0.88))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .padding(14)
                    .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                    .cornerRadius(10)

                    // Default Location
                    HStack {
                        Text("Default Location")
                            .font(.system(size: 13))
                            .foregroundColor(.white)
                        Spacer()
                        Picker("Default Location", selection: $draftServiceTypeDefaultCloud) {
                            Text("Cloud").tag(true)
                            Text("Local").tag(false)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                        .frame(width: 118)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                    .cornerRadius(10)

                    if editingServiceTypeId != nil {
                        Button(role: .destructive) {
                            showingDeleteServiceTypeAlert = true
                        } label: {
                            Text("Delete Service Type")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(Color(red: 0.96, green: 0.35, blue: 0.35))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                                .cornerRadius(10)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
            }
        }
    }

    // MARK: - Row Builder
    
    private func menuRow(
        title: String,
        showChevron: Bool,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: {
            if isEnabled { action() }
        }) {
            HStack {
                Text(title)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundColor(isEnabled ? .white : Color(white: 0.45))
                
                Spacer()
                
                if showChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(white: 0.4))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    
    private var rowDivider: some View {
        Divider()
            .background(Color.white.opacity(0.08))
            .padding(.leading, 16)
    }
    
    // MARK: - Thumbnail Builder
    
    private var setlistThumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3)
                .fill(Color(red: 0.08, green: 0.09, blue: 0.10))
                .frame(width: 44, height: 44)
            
            let songs = engine.currentSetlist.songs
            if songs.isEmpty {
                Image(systemName: "music.note.list")
                    .font(.system(size: 18))
                    .foregroundColor(Color(white: 0.5))
            } else if songs.count == 1 {
                if let art = songs[0].albumArtwork {
                    Image(nsImage: art)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipped()
                        .cornerRadius(3)
                } else {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(coverGradient(for: 0))
                        .frame(width: 44, height: 44)
                        .overlay(
                            Text(songs[0].title.prefix(2).uppercased())
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white.opacity(0.85))
                        )
                }
            } else {
                // 2x2 collage
                VStack(spacing: 1.5) {
                    HStack(spacing: 1.5) {
                        miniCell(index: 0, song: songs.indices.contains(0) ? songs[0] : nil)
                        miniCell(index: 1, song: songs.indices.contains(1) ? songs[1] : nil)
                    }
                    HStack(spacing: 1.5) {
                        miniCell(index: 2, song: songs.indices.contains(2) ? songs[2] : nil)
                        miniCell(index: 3, song: songs.indices.contains(3) ? songs[3] : nil)
                    }
                }
                .frame(width: 44, height: 44)
                .cornerRadius(3)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 3)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
    }
    
    @ViewBuilder
    private func miniCell(index: Int, song: Song?) -> some View {
        if let s = song {
            if let art = s.albumArtwork {
                Image(nsImage: art)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 21, height: 21)
                    .clipped()
            } else {
                Rectangle()
                    .fill(coverGradient(for: index))
                    .frame(width: 21, height: 21)
                    .overlay(
                        Text(s.title.prefix(1).uppercased())
                            .font(.system(size: 9, weight: .black))
                            .foregroundColor(.white.opacity(0.8))
                    )
            }
        } else {
            Rectangle()
                .fill(Color(red: 0.14, green: 0.15, blue: 0.18))
                .frame(width: 21, height: 21)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 8))
                        .foregroundColor(Color(white: 0.35))
                )
        }
    }
    
    private func coverGradient(for index: Int) -> LinearGradient {
        switch index % 4 {
        case 0:
            return LinearGradient(
                colors: [Color(red: 0.10, green: 0.40, blue: 0.50), Color(red: 0.05, green: 0.15, blue: 0.25)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case 1:
            return LinearGradient(
                colors: [Color(red: 0.45, green: 0.25, blue: 0.15), Color(red: 0.15, green: 0.10, blue: 0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case 2:
            return LinearGradient(
                colors: [Color(red: 0.25, green: 0.20, blue: 0.45), Color(red: 0.10, green: 0.08, blue: 0.20)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        default:
            return LinearGradient(
                colors: [Color(red: 0.15, green: 0.35, blue: 0.25), Color(red: 0.06, green: 0.15, blue: 0.10)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
    
    // MARK: - 4. Saved Setlists Browser (~/Library/Application Support/PeanutButter/Setlists/)

    private var availableBrowserServiceTypeNames: [String] {
        var names: [String] = []
        var seen = Set<String>()
        let allCandidates = serviceTypeManager.serviceTypes.map(\.name)
            + library.setlists.compactMap(\.serviceType)
            + setlistFilter.selectedServiceTypes
        for raw in allCandidates {
            guard let trimmed = ServiceTypeManager.normalizedServiceTypeName(raw) else { continue }
            let lower = trimmed.lowercased()
            if seen.insert(lower).inserted {
                names.append(trimmed)
            }
        }
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private var baseFilteredLibrarySetlists: [SetlistLibraryItem] {
        let filtered = library.setlists.filter { setlistFilter.matches($0) }
        let q = setlistSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return filtered }
        return filtered.filter { item in
            item.name.lowercased().contains(q)
                || (item.serviceType?.lowercased().contains(q) ?? false)
        }
    }

    private func isUpcomingSetlist(_ item: SetlistLibraryItem) -> Bool {
        let startOfToday = Calendar.current.startOfDay(for: Date())
        let itemDate = item.scheduledDate ?? item.modifiedDate
        return itemDate >= startOfToday
    }

    private var upcomingLibrarySetlists: [SetlistLibraryItem] {
        sortLibrarySetlists(baseFilteredLibrarySetlists.filter(isUpcomingSetlist))
    }

    private var pastLibrarySetlists: [SetlistLibraryItem] {
        sortLibrarySetlists(baseFilteredLibrarySetlists.filter { !isUpcomingSetlist($0) })
    }

    private var filteredLibrarySetlists: [SetlistLibraryItem] {
        setlistTimeCategory == .upcoming ? upcomingLibrarySetlists : pastLibrarySetlists
    }

    private var setlistSortDirectionHelpText: String {
        switch setlistSortField {
        case .date:
            return setlistSortAscending ? "Soonest First" : "Latest First"
        case .serviceType, .alphabetical:
            return setlistSortAscending ? "A to Z" : "Z to A"
        case .lastModified:
            return setlistSortAscending ? "Oldest Edited" : "Newest Edited"
        }
    }

    private func sortLibrarySetlists(_ items: [SetlistLibraryItem]) -> [SetlistLibraryItem] {
        items.sorted { a, b in
            let asc = setlistSortAscending
            switch setlistSortField {
            case .date:
                let da = a.scheduledDate ?? a.modifiedDate
                let db = b.scheduledDate ?? b.modifiedDate
                if da != db {
                    return asc ? (da < db) : (da > db)
                }
                let nameCmp = a.name.localizedCaseInsensitiveCompare(b.name)
                return asc ? (nameCmp == .orderedAscending) : (nameCmp == .orderedDescending)

            case .serviceType:
                let sa = (a.serviceType ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let sb = (b.serviceType ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if sa.isEmpty != sb.isEmpty {
                    return !sa.isEmpty
                }
                if !sa.isEmpty && !sb.isEmpty {
                    let cmp = sa.localizedCaseInsensitiveCompare(sb)
                    if cmp != .orderedSame {
                        return asc ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
                    }
                }
                let da = a.scheduledDate ?? a.modifiedDate
                let db = b.scheduledDate ?? b.modifiedDate
                if da != db {
                    return asc ? (da < db) : (da > db)
                }
                let nameCmp = a.name.localizedCaseInsensitiveCompare(b.name)
                return asc ? (nameCmp == .orderedAscending) : (nameCmp == .orderedDescending)

            case .alphabetical:
                let cmp = a.name.localizedCaseInsensitiveCompare(b.name)
                if cmp != .orderedSame {
                    return asc ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
                }
                return a.url.path < b.url.path

            case .lastModified:
                if a.modifiedDate != b.modifiedDate {
                    return asc ? (a.modifiedDate < b.modifiedDate) : (a.modifiedDate > b.modifiedDate)
                }
                let nameCmp = a.name.localizedCaseInsensitiveCompare(b.name)
                return asc ? (nameCmp == .orderedAscending) : (nameCmp == .orderedDescending)
            }
        }
    }

    private var setlistsBrowserView: some View {
        let upcomingCount = upcomingLibrarySetlists.count
        let pastCount = pastLibrarySetlists.count
        let visibleItems = setlistTimeCategory == .upcoming ? upcomingLibrarySetlists : pastLibrarySetlists
        let otherCategory: SetlistTimeCategory = setlistTimeCategory == .upcoming ? .past : .upcoming
        let otherCount = setlistTimeCategory == .upcoming ? pastCount : upcomingCount
        let controlHeight: CGFloat = 28
        let rightControlWidth: CGFloat = 92
        let sortArrowWidth: CGFloat = 26

        return ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
            setlistPopoverHeader(title: "Open Setlist") {
                headerBackChevronButton {
                    navigate(to: .main, forward: false)
                }
            } right: {
                Button("Browse...") {
                    openSessionDialog()
                }
                .buttonStyle(.plain)
                .font(.system(size: 14, weight: .regular))
                .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
            }

            // Bar 1: Search + Compact Split Sort Control
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(white: 0.5))
                    TextField("Search...", text: $setlistSearchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundColor(.white)
                    if !setlistSearchText.isEmpty {
                        Button(action: { setlistSearchText = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10.5))
                                .foregroundColor(Color(white: 0.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .frame(height: controlHeight)
                .background(Color(white: 0.18))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.white.opacity(0.10), lineWidth: 1)
                )

                HStack(spacing: 0) {
                    Menu {
                        ForEach(SetlistSortField.allCases, id: \.self) { field in
                            Button(action: {
                                setlistSortField = field
                                switch field {
                                case .date:
                                    setlistSortAscending = (setlistTimeCategory == .upcoming)
                                case .lastModified:
                                    setlistSortAscending = false
                                case .alphabetical, .serviceType:
                                    setlistSortAscending = true
                                }
                            }) {
                                if setlistSortField == field {
                                    Label(field.rawValue, systemImage: "checkmark")
                                } else {
                                    Text(field.rawValue)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(setlistSortField.shortLabel)
                                .font(.system(size: 11, weight: .medium))
                            Spacer(minLength: 2)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .opacity(0.7)
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 7)
                        .frame(width: rightControlWidth - sortArrowWidth, height: controlHeight)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: rightControlWidth - sortArrowWidth, height: controlHeight)

                    Button(action: {
                        setlistSortAscending.toggle()
                    }) {
                        Image(systemName: setlistSortAscending ? "arrow.up" : "arrow.down")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                            .frame(width: sortArrowWidth, height: controlHeight)
                            .background(Color(red: 0.28, green: 0.68, blue: 0.98).opacity(0.14))
                    }
                    .buttonStyle(.plain)
                    .help(setlistSortDirectionHelpText)
                }
                .frame(width: rightControlWidth, height: controlHeight)
                .background(Color(white: 0.18))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.white.opacity(0.10), lineWidth: 1)
                )
            }
            .padding(.horizontal, 10)
            .padding(.top, 7)
            .padding(.bottom, 5)

            // Bar 2: Upcoming/Past Segmented Control + Fixed-Width Source Dropdown
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    ForEach(SetlistTimeCategory.allCases, id: \.self) { category in
                        let isSelected = setlistTimeCategory == category
                        let count = category == .upcoming ? upcomingCount : pastCount
                        Button(action: {
                            setlistTimeCategory = category
                            if setlistSortField == .date {
                                setlistSortAscending = (category == .upcoming)
                            }
                        }) {
                            HStack(spacing: 4) {
                                Text(category.rawValue)
                                    .font(.system(size: 11, weight: .semibold))
                                Text("\(count)")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.white.opacity(0.14))
                                    .clipShape(Capsule())
                            }
                            .foregroundColor(isSelected ? .white : Color(white: 0.62))
                            .frame(maxWidth: .infinity)
                            .frame(height: controlHeight - 4)
                            .background(isSelected ? Color(red: 0.22, green: 0.45, blue: 0.72) : Color.clear)
                            .cornerRadius(4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .frame(maxWidth: .infinity)
                .frame(height: controlHeight)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.white.opacity(0.10), lineWidth: 1)
                )

                let isAnyFiltered = setlistFilter.isAnyFiltered
                let isHighlighted = isAnyFiltered

                Button(action: {
                    showingSetlistFilterPanel.toggle()
                }) {
                    HStack(spacing: 3) {
                        Text(setlistFilter.buttonLabel)
                            .font(.system(size: 11, weight: isHighlighted ? .semibold : .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .opacity(0.75)
                    }
                    .foregroundColor(isHighlighted ? Color(red: 0.28, green: 0.68, blue: 0.98) : .white)
                    .padding(.horizontal, 8)
                    .frame(width: rightControlWidth, height: controlHeight)
                    .background(isHighlighted ? Color(red: 0.28, green: 0.68, blue: 0.98).opacity(0.16) : Color(white: 0.18))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(isHighlighted ? Color(red: 0.28, green: 0.68, blue: 0.98).opacity(0.40) : Color.white.opacity(0.10), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .frame(width: rightControlWidth, height: controlHeight)
                .help(setlistFilter.helpSummary)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 7)

            Divider()
                .background(Color.white.opacity(0.10))

            if let warning = library.cloudSyncWarning,
               (setlistFilter.source == .all || setlistFilter.source == .cloud) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.icloud")
                        .font(.system(size: 13))
                        .foregroundColor(Color(red: 1.0, green: 0.72, blue: 0.25))
                    Text(warning)
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(red: 1.0, green: 0.85, blue: 0.55))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Retry") {
                        library.refreshSetlists()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(red: 1.0, green: 0.72, blue: 0.25).opacity(0.25))
                    .cornerRadius(4)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color(red: 0.28, green: 0.20, blue: 0.08))
                .cornerRadius(6)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color(red: 1.0, green: 0.72, blue: 0.25).opacity(0.35), lineWidth: 1)
                )
                .padding(.horizontal, 12)
                .padding(.top, 6)
            }

            if library.isScanningSetlists && library.setlists.isEmpty {
                Spacer()
                ProgressView()
                    .controlSize(.small)
                Text("Scanning Local & Cloud Setlists...")
                    .font(.system(size: 11))
                    .foregroundColor(Color(white: 0.55))
                    .padding(.top, 6)
                Spacer()
            } else if visibleItems.isEmpty {
                Spacer()
                if setlistFilter.source == .cloud && !library.isCloudConnected {
                    VStack(spacing: 8) {
                        Image(systemName: "icloud.slash")
                            .font(.system(size: 24))
                            .foregroundColor(Color(white: 0.45))
                        Text("Cloud Library Not Connected")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(Color(white: 0.8))
                        Text("Open Settings (gear icon) and select an iCloud Drive, Dropbox, Google Drive, or OneDrive folder.")
                            .font(.system(size: 10.5))
                            .foregroundColor(Color(white: 0.55))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "music.note.list")
                            .font(.system(size: 24))
                            .foregroundColor(Color(white: 0.45))
                        Text(library.setlists.isEmpty ? "No Saved Setlists Found" : "No \(setlistTimeCategory.rawValue) Setlists")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(Color(white: 0.8))
                        if otherCount > 0 {
                            Button("View \(otherCount) in \(otherCategory.rawValue)") {
                                setlistTimeCategory = otherCategory
                                if setlistSortField == .date {
                                    setlistSortAscending = (otherCategory == .upcoming)
                                }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color(red: 0.28, green: 0.68, blue: 0.98).opacity(0.15))
                            .cornerRadius(5)
                        } else if setlistFilter.isAnyFiltered || !setlistSearchText.isEmpty {
                            Button("Reset Filters") {
                                setlistFilter.reset()
                                setlistSearchText = ""
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color(red: 0.28, green: 0.68, blue: 0.98).opacity(0.15))
                            .cornerRadius(5)
                        } else {
                            Text(setlistFilter.source == .cloud ? (library.cloudSetlistsDirectory?.path ?? "Cloud/Setlists") : "~/Library/Application Support/PeanutButter/Setlists")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(Color(white: 0.5))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .padding(.horizontal, 16)
                            Button("Open from Finder...") {
                                openSessionDialog()
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color(red: 0.28, green: 0.68, blue: 0.98).opacity(0.25))
                            .cornerRadius(5)
                            .padding(.top, 4)
                        }
                    }
                }
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 1) {
                        ForEach(visibleItems) { item in
                            HStack(spacing: 9) {
                                Button(action: {
                                    openLibrarySetlistDetail(item)
                                }) {
                                    HStack(spacing: 9) {
                                        setlistLibraryThumbnail(item.artworks)
                                        VStack(alignment: .leading, spacing: 1.5) {
                                            Text(item.name)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundColor(.white)
                                                .lineLimit(2)
                                                .fixedSize(horizontal: false, vertical: true)

                                            if !item.formattedDate.isEmpty {
                                                Text(item.formattedDate)
                                                    .font(.system(size: 10.5))
                                                    .foregroundColor(Color(white: 0.58))
                                                    .lineLimit(1)
                                            }

                                            HStack(spacing: 5) {
                                                HStack(spacing: 4) {
                                                    Text("\(item.songCount) songs • \(item.formattedDuration)")
                                                        .font(.system(size: 10.5))
                                                        .foregroundColor(Color(white: 0.58))
                                                        .lineLimit(1)

                                                    if let serviceType = ServiceTypeManager.normalizedServiceTypeName(item.serviceType) {
                                                        Text(serviceType)
                                                            .font(.system(size: 9, weight: .semibold))
                                                            .foregroundColor(Color(white: 0.84))
                                                            .lineLimit(1)
                                                            .padding(.horizontal, 4.5)
                                                            .padding(.vertical, 1)
                                                            .background(Color.white.opacity(0.09))
                                                            .cornerRadius(3)
                                                    }
                                                }
                                                .frame(minWidth: 0, alignment: .leading)

                                                Spacer(minLength: 4)

                                                Group {
                                                    if setlistHasCloudUpdate(item) {
                                                        HStack(spacing: 3) {
                                                            Image(systemName: "arrow.triangle.2.circlepath")
                                                                .font(.system(size: 8.5, weight: .bold))
                                                            Text("Update")
                                                                .font(.system(size: 9, weight: .bold))
                                                        }
                                                        .foregroundColor(.black)
                                                        .padding(.horizontal, 5)
                                                        .padding(.vertical, 1.5)
                                                        .background(Color(red: 0.30, green: 0.88, blue: 0.98))
                                                        .cornerRadius(3)
                                                        .help("A newer version of this Cloud Setlist is available")
                                                    } else {
                                                        HStack(spacing: 4) {
                                                            if let dl = library.activeOfflineDownloads[item.url.standardizedFileURL] {
                                                                HStack(spacing: 3) {
                                                                    if let p = dl.progress {
                                                                        Text("\(Int(p * 100))%")
                                                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                                                            .foregroundColor(Color(red: 0.30, green: 0.88, blue: 0.98))
                                                                    } else {
                                                                        ProgressView()
                                                                            .controlSize(.mini)
                                                                            .scaleEffect(0.65)
                                                                    }
                                                                    Button(action: {
                                                                        library.cancelOfflineDownload(for: item.url)
                                                                    }) {
                                                                        Image(systemName: "xmark.circle.fill")
                                                                            .font(.system(size: 10))
                                                                            .foregroundColor(Color(white: 0.7))
                                                                    }
                                                                    .buttonStyle(.plain)
                                                                    .help("Cancel offline download")
                                                                }
                                                            } else if item.source == .cloud && !item.isDownloaded {
                                                                Button(action: {
                                                                    library.downloadSetlistForOffline(item)
                                                                }) {
                                                                    Image(systemName: "icloud.and.arrow.down")
                                                                        .font(.system(size: 10.5))
                                                                        .foregroundColor(.orange)
                                                                }
                                                                .buttonStyle(.plain)
                                                                .help("Download Setlist for Offline Use")
                                                            }
                                                            storageLocationBadge(item.source == .cloud ? .cloud : .local)
                                                        }
                                                    }
                                                }
                                                .fixedSize()
                                            }
                                        }
                                        Spacer(minLength: 2)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if item.source == .local, let cloudSetlistsDir = library.cloudSetlistsDirectory {
                                    Button(action: {
                                        let fileName = LibraryBrowserManager.sanitizedPackageFilename(item.name, ext: "pbsession")
                                        let src = item.url
                                        let dest = cloudSetlistsDir.appendingPathComponent(fileName)
                                        let localRootPath = library.setlistsDirectory.standardizedFileURL.path
                                        let wasCurrent = (engine.currentSessionURL?.standardizedFileURL == src.standardizedFileURL)
                                        statusMessage = "Moving to Cloud..."
                                        Task.detached(priority: .userInitiated) {
                                            do {
                                                try PlaybackFileManager.shared.copyLibraryPackage(from: src, to: dest, isSong: false)
                                                let fm = FileManager.default
                                                if fm.fileExists(atPath: dest.path),
                                                   src.standardizedFileURL != dest.standardizedFileURL {
                                                    let localPrefix = localRootPath.hasSuffix("/") ? localRootPath : localRootPath + "/"
                                                    if src.standardizedFileURL.path.hasPrefix(localPrefix) {
                                                        try? fm.removeItem(at: src)
                                                    }
                                                }
                                                await MainActor.run {
                                                    if wasCurrent {
                                                        engine.currentSessionURL = dest
                                                        engine.currentSessionLoadedModDate = LibraryBrowserManager.packageModificationDate(at: dest)
                                                        UserDefaults.standard.set(dest.path, forKey: "Playback_LastSessionPath")
                                                        engine.updateCloudSetlistUpdateFlag(from: library.setlists)
                                                    }
                                                    statusMessage = nil
                                                    library.refreshSetlists()
                                                }
                                            } catch {
                                                await MainActor.run {
                                                    statusMessage = "Move to Cloud failed: \(error.localizedDescription)"
                                                }
                                            }
                                        }
                                    }) {
                                        Image(systemName: "icloud.and.arrow.up")
                                            .font(.system(size: 11.5))
                                            .foregroundColor(Color(red: 0.45, green: 0.80, blue: 1.0))
                                            .padding(5)
                                            .background(Color(red: 0.14, green: 0.22, blue: 0.30))
                                            .cornerRadius(5)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Move Setlist to Cloud Library")
                                } else if item.source == .cloud {
                                    Button(action: {
                                        let localDir = library.setlistsDirectory
                                        let uniqueName = LibraryBrowserManager.uniqueLocalCopyName(baseName: item.name, in: localDir)
                                        let fileName = LibraryBrowserManager.sanitizedPackageFilename(uniqueName, ext: "pbsession")
                                        let src = item.url
                                        let dest = localDir.appendingPathComponent(fileName)
                                        statusMessage = "Duplicating to Local..."
                                        Task.detached(priority: .userInitiated) {
                                            do {
                                                try PlaybackFileManager.shared.copyLibraryPackage(
                                                    from: src,
                                                    to: dest,
                                                    isSong: false,
                                                    overrideSetlistName: uniqueName,
                                                    progressHandler: { frac, detail in
                                                        let pct = Int((min(1.0, max(0.0, frac)) * 100.0).rounded())
                                                        Task { @MainActor in
                                                            statusMessage = "Duplicating (\(pct)%) · \(detail)"
                                                        }
                                                    }
                                                )
                                                await MainActor.run {
                                                    statusMessage = nil
                                                    library.refreshSetlists()
                                                }
                                            } catch {
                                                await MainActor.run {
                                                    statusMessage = "Duplicate to Local failed: \(error.localizedDescription)"
                                                }
                                            }
                                        }
                                    }) {
                                        Image(systemName: "arrow.down.to.line.compact")
                                            .font(.system(size: 11.5))
                                            .foregroundColor(Color(white: 0.85))
                                            .padding(5)
                                            .background(Color(white: 0.22))
                                            .cornerRadius(5)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Duplicate Setlist to Local Library")
                                }

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(Color(white: 0.45))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                        }
                    }
                }
            }
            }

            if showingSetlistFilterPanel {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        showingSetlistFilterPanel = false
                    }

                setlistFilterPanelView
                    .padding(.top, 114)
                    .padding(.trailing, 10)
            }
        }
        .onChange(of: setlistFilter) { _, newValue in
            newValue.save()
        }
        .onExitCommand {
            if showingSetlistFilterPanel {
                showingSetlistFilterPanel = false
            }
        }
    }

    private var macMenuInsetDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.12))
            .frame(height: 1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
    }

    private func macMenuSectionHeader(_ title: String, topPadding: CGFloat = 2) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(Color.white.opacity(0.48))
            .padding(.horizontal, 10)
            .padding(.top, topPadding)
            .padding(.bottom, 2)
    }

    private var setlistFilterPanelView: some View {
        let serviceNames = availableBrowserServiceTypeNames

        return VStack(alignment: .leading, spacing: 1) {
            macMenuSectionHeader("Location", topPadding: 3)

            ForEach(LibrarySourceFilter.allCases, id: \.self) { filter in
                MacOSFilterMenuRow(
                    title: filter.rawValue,
                    isChecked: setlistFilter.source == filter
                ) {
                    setlistFilter.source = filter
                }
            }

            macMenuInsetDivider

            macMenuSectionHeader("Service Type")

            MacOSFilterMenuRow(
                title: "All Services",
                isChecked: setlistFilter.selectedServiceTypes.isEmpty
            ) {
                setlistFilter.clearServiceTypes()
            }

            if !serviceNames.isEmpty {
                let rowList = VStack(alignment: .leading, spacing: 1) {
                    ForEach(serviceNames, id: \.self) { typeName in
                        MacOSFilterMenuRow(
                            title: typeName,
                            isChecked: setlistFilter.containsServiceType(typeName)
                        ) {
                            setlistFilter.toggleServiceType(typeName)
                        }
                    }
                }

                if serviceNames.count > 7 {
                    ScrollView(.vertical, showsIndicators: true) {
                        rowList
                    }
                    .frame(maxHeight: 168)
                } else {
                    rowList
                }
            }

            if setlistFilter.isAnyFiltered {
                macMenuInsetDivider

                MacOSFilterMenuRow(title: "Reset Filters", isChecked: false) {
                    setlistFilter.reset()
                }
            }

            macMenuInsetDivider

            MacOSFilterMenuRow(title: "Manage Service Types...", isChecked: false) {
                showingSetlistFilterPanel = false
                serviceTypesReturnScreen = .setlistsBrowser
                serviceTypeManager.reload()
                navigate(to: .manageServiceTypes, forward: true)
            }
        }
        .padding(5)
        .frame(width: 196)
        .background(MacOSMenuMaterialBackground())
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.50), radius: 18, x: 0, y: 8)
    }

    // MARK: - 5. Library Setlist Detail View

    private var currentSetlistCloudUpdateItem: SetlistLibraryItem? {
        guard currentSetlistLocation == .cloud,
              let curURL = engine.currentSessionURL?.standardizedFileURL else {
            return nil
        }
        return library.setlists.first { item in
            item.source == .cloud &&
            item.url.standardizedFileURL == curURL &&
            setlistHasCloudUpdate(item)
        }
    }

    private func setlistHasCloudUpdate(_ item: SetlistLibraryItem) -> Bool {
        engine.shouldShowCloudUpdate(for: item)
    }

    private func openLibrarySetlistDetail(_ item: SetlistLibraryItem) {
        selectedLibrarySetlist = item
        selectedSetlistSongs = []
        isLoadingSetlistSongs = true
        navigate(to: .librarySetlistDetail, forward: true)
        let targetItem = item
        Task.detached(priority: .userInitiated) {
            let previews = LibraryBrowserManager.loadSetlistSongsPreview(for: targetItem)
            await MainActor.run {
                if self.selectedLibrarySetlist?.id == targetItem.id {
                    self.selectedSetlistSongs = previews
                    self.isLoadingSetlistSongs = false
                }
            }
        }
    }

    @ViewBuilder
    private var librarySetlistDetailView: some View {
        if let item = selectedLibrarySetlist {
            VStack(spacing: 0) {
                setlistPopoverHeader(title: "Setlist") {
                    headerBackChevronButton {
                        navigate(to: .setlistsBrowser, forward: false)
                    }
                } right: {
                    Button(action: {
                        if setlistHasCloudUpdate(item) {
                            presentCloudUpdateDialog(for: item)
                        } else {
                            loadSetlistAsync(from: item.url, errorPrefix: "Open error")
                        }
                    }) {
                        if isLoadingSetlist {
                            HStack(spacing: 6) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Loading...")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                            }
                        } else {
                            Text("Load")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isLoadingSetlist)
                }

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        // Setlist Summary Card (clickable to edit metadata)
                        HStack(spacing: 8) {
                            Button(action: {
                                openEditLibrarySetlistInfo(item)
                            }) {
                                HStack(spacing: 12) {
                                    setlistLibraryThumbnail(item.artworks)

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(item.name)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundColor(.white)
                                                .lineLimit(1)

                                            storageLocationBadge(item.source == .cloud ? .cloud : .local)
                                        }

                                        if !item.formattedDate.isEmpty {
                                            Text(item.formattedDate)
                                                .font(.system(size: 10.5))
                                                .foregroundColor(Color(white: 0.6))
                                                .lineLimit(1)
                                        }

                                        HStack(spacing: 5) {
                                            Text("\(item.songCount) Songs • \(item.formattedDuration)")
                                                .font(.system(size: 10.5))
                                                .foregroundColor(Color(white: 0.6))
                                                .lineLimit(1)

                                            if let serviceType = ServiceTypeManager.normalizedServiceTypeName(item.serviceType) {
                                                Text(serviceType)
                                                    .font(.system(size: 9, weight: .semibold))
                                                    .foregroundColor(Color(white: 0.84))
                                                    .lineLimit(1)
                                                    .padding(.horizontal, 4.5)
                                                    .padding(.vertical, 1)
                                                    .background(Color.white.opacity(0.09))
                                                    .cornerRadius(3)
                                            }
                                        }
                                    }

                                    Spacer(minLength: 4)

                                    Image(systemName: "square.and.pencil")
                                        .font(.system(size: 13))
                                        .foregroundColor(isHoveringLibrarySetlistHeader ? Color(red: 0.28, green: 0.68, blue: 0.98) : Color(white: 0.50))
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { isHoveringLibrarySetlistHeader = $0 }
                            .help("Edit Setlist Info")

                            if let dl = library.activeOfflineDownloads[item.url.standardizedFileURL] {
                                HStack(spacing: 6) {
                                    if let p = dl.progress {
                                        Text("\(Int(p * 100))%")
                                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                            .foregroundColor(Color(red: 0.30, green: 0.88, blue: 0.98))
                                    } else {
                                        ProgressView()
                                            .controlSize(.small)
                                            .scaleEffect(0.75)
                                    }
                                    Button(action: {
                                        library.cancelOfflineDownload(for: item.url)
                                    }) {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 13))
                                            .foregroundColor(Color(white: 0.7))
                                    }
                                    .buttonStyle(.plain)
                                    .help("Cancel offline download")
                                }
                                .fixedSize()
                            } else if item.source == .cloud && !item.isDownloaded {
                                Button(action: {
                                    library.downloadSetlistForOffline(item)
                                }) {
                                    Image(systemName: "icloud.and.arrow.down")
                                        .font(.system(size: 14))
                                        .foregroundColor(.orange)
                                }
                                .buttonStyle(.plain)
                                .help("Download Setlist for Offline Use")
                                .fixedSize()
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(isHoveringLibrarySetlistHeader ? Color(red: 0.20, green: 0.21, blue: 0.23) : Color(red: 0.16, green: 0.17, blue: 0.18))

                        if setlistHasCloudUpdate(item) {
                            HStack(spacing: 8) {
                                Image(systemName: "icloud.and.arrow.down")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Color(red: 0.30, green: 0.88, blue: 0.98))
                                Text("Cloud update available")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(.white)
                                Spacer()
                                Button(action: {
                                    presentCloudUpdateDialog(for: item)
                                }) {
                                    Text(engine.currentSessionURL == item.url ? "Reload Update" : "Download & Load")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(.black)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color(red: 0.30, green: 0.88, blue: 0.98))
                                        .cornerRadius(5)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Color(red: 0.12, green: 0.20, blue: 0.25))
                        }

                        // SONGS Section Header
                        Text("SONGS")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(Color(white: 0.55))
                            .tracking(0.5)
                            .padding(.horizontal, 16)
                            .padding(.top, 14)
                            .padding(.bottom, 6)

                        if isLoadingSetlistSongs {
                            HStack {
                                Spacer()
                                ProgressView()
                                    .controlSize(.small)
                                    .padding(.vertical, 16)
                                Spacer()
                            }
                            .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                        } else if selectedSetlistSongs.isEmpty {
                            Text(item.isDownloaded ? "No songs in this setlist." : "Setlist is in iCloud — tap Load to download.")
                                .font(.system(size: 11.5))
                                .foregroundColor(Color(white: 0.55))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(selectedSetlistSongs.enumerated()), id: \.element.id) { idx, song in
                                    HStack(spacing: 10) {
                                        if let img = song.artwork {
                                            Image(nsImage: img)
                                                .resizable()
                                                .aspectRatio(contentMode: .fill)
                                                .frame(width: 34, height: 34)
                                                .cornerRadius(4)
                                                .clipped()
                                        } else {
                                            ZStack {
                                                RoundedRectangle(cornerRadius: 4)
                                                    .fill(Color(white: 0.22))
                                                    .frame(width: 34, height: 34)
                                                Image(systemName: "music.note")
                                                    .font(.system(size: 13))
                                                    .foregroundColor(Color(white: 0.6))
                                            }
                                        }

                                        VStack(alignment: .leading, spacing: 1.5) {
                                            Text(song.title)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundColor(.white)
                                                .lineLimit(1)

                                            Text(song.artist.isEmpty ? "Default Arrangement" : song.artist)
                                                .font(.system(size: 10.5))
                                                .foregroundColor(Color(white: 0.58))
                                                .lineLimit(1)

                                            Text("\(song.formattedDuration) • \(song.musicalKey) • \(Int(song.bpm.rounded())) BPM \(song.timeSignature)")
                                                .font(.system(size: 10))
                                                .foregroundColor(Color(white: 0.52))
                                                .lineLimit(1)
                                        }

                                        Spacer()

                                        Image(systemName: song.isDownloaded ? "checkmark.square" : "icloud.and.arrow.down")
                                            .font(.system(size: 13.5))
                                            .foregroundColor(song.isDownloaded ? Color(white: 0.5) : .orange)
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)

                                    if idx < selectedSetlistSongs.count - 1 {
                                        rowDivider
                                    }
                                }
                            }
                            .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                        }

                        // Bottom Actions
                        VStack(spacing: 0) {
                            if item.source == .cloud {
                                if let dl = library.activeOfflineDownloads[item.url.standardizedFileURL] {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(dl.detail)
                                                .font(.system(size: 12, weight: .semibold))
                                                .foregroundColor(.white)
                                            Spacer()
                                            if let p = dl.progress {
                                                Text("\(Int(p * 100))%")
                                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                                    .foregroundColor(Color(red: 0.30, green: 0.88, blue: 0.98))
                                            }
                                            Button("Cancel") {
                                                library.cancelOfflineDownload(for: item.url)
                                            }
                                            .buttonStyle(.plain)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundColor(Color(white: 0.78))
                                        }
                                        ProgressView(value: dl.progress ?? 0.0, total: 1.0)
                                            .progressViewStyle(.linear)
                                            .tint(Color(red: 0.30, green: 0.88, blue: 0.98))
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(Color(red: 0.12, green: 0.20, blue: 0.25))

                                    rowDivider
                                } else if !item.isDownloaded {
                                    Button(action: {
                                        library.downloadSetlistForOffline(item)
                                    }) {
                                        HStack(spacing: 8) {
                                            Image(systemName: "icloud.and.arrow.down")
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundColor(.orange)
                                            Text("Download Setlist for Offline")
                                                .font(.system(size: 13.5, weight: .regular))
                                                .foregroundColor(.orange)
                                            Spacer()
                                        }
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 12)
                                        .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    rowDivider
                                }

                                Button(action: {
                                    library.removeSetlistFromDevice(item)
                                    navigate(to: .setlistsBrowser, forward: false)
                                }) {
                                    HStack {
                                        Text("Remove Setlist From Device")
                                            .font(.system(size: 13.5, weight: .regular))
                                            .foregroundColor(Color(red: 0.28, green: 0.68, blue: 0.98))
                                        Spacer()
                                    }
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                rowDivider
                            }

                            Button(action: {
                                showingDeleteSelectedSetlistAlert = true
                            }) {
                                HStack {
                                    Text("Delete Setlist")
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundColor(Color(red: 0.95, green: 0.25, blue: 0.25))
                                    Spacer()
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .background(Color(red: 0.16, green: 0.17, blue: 0.18))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.top, 14)
                        .onChange(of: library.activeOfflineDownloads[item.url.standardizedFileURL] == nil) { finished in
                            if finished, let latest = library.setlists.first(where: { $0.url.standardizedFileURL == item.url.standardizedFileURL }) {
                                selectedLibrarySetlist = latest
                                Task.detached(priority: .userInitiated) {
                                    let previews = LibraryBrowserManager.loadSetlistSongsPreview(for: latest)
                                    await MainActor.run {
                                        if self.selectedLibrarySetlist?.id == latest.id {
                                            self.selectedSetlistSongs = previews
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.bottom, 12)
                    }
                }
            }
            .alert("Delete Setlist?", isPresented: $showingDeleteSelectedSetlistAlert) {
                Button("Cancel", role: .cancel) { }
                Button("Delete Setlist", role: .destructive) {
                    do {
                        try library.deleteSetlist(item)
                        navigate(to: .setlistsBrowser, forward: false)
                    } catch {
                        statusMessage = "Delete error: \(error.localizedDescription)"
                    }
                }
            } message: {
                Text("Are you sure you want to delete \"\(item.name)\" from \(item.source.rawValue) Setlists? Songs in your library will not be deleted.")
            }
        }
    }

    private func setlistLibraryThumbnail(_ artworks: [NSImage]) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(white: 0.22))
                .frame(width: 40, height: 40)
            if artworks.isEmpty {
                Image(systemName: "music.note.list")
                    .font(.system(size: 15))
                    .foregroundColor(Color(white: 0.6))
            } else if artworks.count == 1 {
                Image(nsImage: artworks[0])
                    .resizable()
                    .scaledToFill()
                    .frame(width: 40, height: 40)
                    .clipped()
                    .cornerRadius(4)
            } else {
                VStack(spacing: 1) {
                    HStack(spacing: 1) {
                        Image(nsImage: artworks[0]).resizable().scaledToFill().frame(width: 19, height: 19).clipped()
                        Image(nsImage: artworks.count > 1 ? artworks[1] : artworks[0]).resizable().scaledToFill().frame(width: 19, height: 19).clipped()
                    }
                    HStack(spacing: 1) {
                        Image(nsImage: artworks.count > 2 ? artworks[2] : artworks[0]).resizable().scaledToFill().frame(width: 19, height: 19).clipped()
                        Image(nsImage: artworks.count > 3 ? artworks[3] : artworks[0]).resizable().scaledToFill().frame(width: 19, height: 19).clipped()
                    }
                }
                .frame(width: 40, height: 40)
                .cornerRadius(4)
            }
        }
    }

    // MARK: - Actions
    
    private func openSessionDialog() {
        let panel = NSOpenPanel()
        panel.directoryURL = LibraryBrowserManager.shared.setlistsDirectory
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        if let sessionType = UTType(filenameExtension: "pbsession") {
            panel.allowedContentTypes = [sessionType, .data, .package]
        } else {
            panel.allowedContentTypes = [.data, .package]
        }
        panel.message = "Choose a Playback Session File (.pbsession)"
        panel.prompt = "Open Session"
        
        if panel.runModal() == .OK, let url = panel.url {
            loadSetlistAsync(from: url, errorPrefix: "Open error")
        }
    }
    
    private func saveSessionQuick(changeDescription: String? = nil) {
        onDismiss()
        engine.saveQuickSession(changeDescription: changeDescription)
    }
    
    private func commitSaveSessionAsNew() {
        let isCloud = (currentSetlistLocation == .cloud && library.cloudSetlistsDirectory != nil)
        guard let targetDir = isCloud ? library.cloudSetlistsDirectory : library.setlistsDirectory else {
            statusMessage = "Cloud Library is not connected."
            return
        }
        let trimmedName = saveAsNewName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? "Untitled Session" : trimmedName
        let trimmedNotes = saveAsNewNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        let changeDescription: String? = (isCloud && !trimmedNotes.isEmpty) ? trimmedNotes : nil

        let destURL = uniqueSessionURL(baseName: finalName, in: targetDir)
        let prev = engine.currentSetlist
        engine.currentSetlist = Setlist(
            name: finalName,
            date: prev.date,
            serviceType: prev.serviceType,
            scheduledDate: prev.scheduledDate,
            songs: prev.songs
        )

        let revisionId = UUID()
        engine.clearSaveAndCloudUpdateIndicators(revisionId: revisionId, targetURLs: [destURL])
        onDismiss()
        Task { @MainActor in
            do {
                try await engine.saveSessionAsync(to: destURL, changeDescription: changeDescription, revisionId: revisionId)
                library.refreshSetlists()
            } catch {
                print("Save error: \(error.localizedDescription)")
            }
        }
    }

    private func uniqueSessionURL(baseName: String, in directory: URL) -> URL {
        let fm = FileManager.default
        let primary = LibraryBrowserManager.sanitizedPackageFilename(baseName, ext: "pbsession")
        let primaryURL = directory.appendingPathComponent(primary)
        if !fm.fileExists(atPath: primaryURL.path) {
            return primaryURL
        }
        let stem = URL(fileURLWithPath: primary).deletingPathExtension().lastPathComponent
        var counter = 2
        while true {
            let candidate = directory.appendingPathComponent("\(stem) (\(counter)).pbsession")
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            counter += 1
        }
    }

    private func saveSessionToLibrary(cloud: Bool, changeDescription: String? = nil) {
        let baseDir: URL? = cloud ? library.cloudSetlistsDirectory : library.setlistsDirectory
        guard let targetDir = baseDir else {
            statusMessage = "Cloud Library is not connected."
            return
        }
        let defaultName = engine.currentSetlist.name.isEmpty ? "Untitled Session" : engine.currentSetlist.name
        let fileName = LibraryBrowserManager.sanitizedPackageFilename(defaultName, ext: "pbsession")
        let destURL = targetDir.appendingPathComponent(fileName)
        let revisionId = UUID()
        engine.clearSaveAndCloudUpdateIndicators(revisionId: revisionId, targetURLs: [destURL])
        onDismiss()
        Task { @MainActor in
            do {
                try await engine.saveSessionAsync(to: destURL, changeDescription: changeDescription, revisionId: revisionId)
                library.refreshSetlists()
            } catch {
                print("Save error: \(error.localizedDescription)")
            }
        }
    }

    private func moveCurrentSetlistToCloud(changeDescription: String? = nil) {
        guard let targetDir = library.cloudSetlistsDirectory else {
            statusMessage = "Cloud Library is not connected."
            return
        }
        let previousLocalURL = engine.currentSessionURL
        let localRootPath = library.setlistsDirectory.standardizedFileURL.path
        let defaultName = engine.currentSetlist.name.isEmpty ? "Untitled Session" : engine.currentSetlist.name
        let fileName = LibraryBrowserManager.sanitizedPackageFilename(defaultName, ext: "pbsession")
        let destURL = targetDir.appendingPathComponent(fileName)
        let revisionId = UUID()
        engine.clearSaveAndCloudUpdateIndicators(revisionId: revisionId, targetURLs: [destURL])
        onDismiss()
        Task { @MainActor in
            do {
                try await engine.saveSessionAsync(
                    to: destURL,
                    changeDescription: changeDescription,
                    revisionId: revisionId
                )
                let fm = FileManager.default
                if fm.fileExists(atPath: destURL.path),
                   let oldURL = previousLocalURL,
                   !LibraryBrowserManager.isURLInCloudLibrary(oldURL),
                   oldURL.standardizedFileURL != destURL.standardizedFileURL {
                    let localPrefix = localRootPath.hasSuffix("/") ? localRootPath : localRootPath + "/"
                    if oldURL.standardizedFileURL.path.hasPrefix(localPrefix) {
                        try? fm.removeItem(at: oldURL)
                    }
                }
                library.refreshSetlists()
            } catch {
                engine.hasUnsavedChanges = true
                statusMessage = "Move to Cloud failed: \(error.localizedDescription)"
            }
        }
    }

    private func duplicateCurrentSetlistToLocal() {
        let localDir = library.setlistsDirectory
        let previousName = engine.currentSetlist.name
        let baseName = previousName.isEmpty ? "Untitled Session" : previousName
        let uniqueName = LibraryBrowserManager.uniqueLocalCopyName(baseName: baseName, in: localDir)
        let fileName = LibraryBrowserManager.sanitizedPackageFilename(uniqueName, ext: "pbsession")
        let destURL = localDir.appendingPathComponent(fileName)
        let revisionId = UUID()
        engine.currentSetlist.name = uniqueName
        engine.clearSaveAndCloudUpdateIndicators(revisionId: revisionId, targetURLs: [destURL])
        onDismiss()
        Task { @MainActor in
            do {
                try await engine.saveSessionAsync(to: destURL, revisionId: revisionId)
                library.refreshSetlists()
            } catch {
                engine.currentSetlist.name = previousName
                engine.hasUnsavedChanges = true
                statusMessage = "Duplicate to Local failed: \(error.localizedDescription)"
            }
        }
    }
    
    private func presentCloudUpdateDialog(for item: SetlistLibraryItem) {
        guard !isFetchingCloudUpdateAlert else { return }
        isFetchingCloudUpdateAlert = true
        Task { @MainActor in
            defer { isFetchingCloudUpdateAlert = false }
            let fetched = (item.source == .cloud)
                ? await LibraryBrowserManager.fetchLatestChangeDescription(for: item.url)
                : nil
            let cached = item.changeDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalDesc = (fetched?.isEmpty == false ? fetched : nil)
                ?? (cached?.isEmpty == false ? cached : nil)
            pendingCloudUpdateAlert = CloudUpdateAlertPayload(item: item, changeDescription: finalDesc)
            showCloudUpdateConfirmAlert = true
        }
    }

    private var currentPracticeBundleFilename: String {
        let baseName = engine.currentSetlist.name.isEmpty ? "Practice Setlist" : engine.currentSetlist.name
        return LibraryBrowserManager.sanitizedPackageFilename(baseName, ext: "jellypractice")
    }

    private var existingCloudPracticeBundleURL: URL? {
        guard let cloudRoot = library.cloudRootURL else { return nil }
        return cloudRoot
            .appendingPathComponent("Jelly", isDirectory: true)
            .appendingPathComponent("Practice", isDirectory: true)
            .appendingPathComponent(currentPracticeBundleFilename)
    }

    private var existingCloudPracticeBundleSizeString: String? {
        guard let url = existingCloudPracticeBundleURL,
              FileManager.default.fileExists(atPath: url.path),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let bytes = attrs[.size] as? Int64 else {
            return nil
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private var exportPracticeView: some View {
        let allSongs = engine.currentSetlist.songs
        let hasSongs = !allSongs.isEmpty
        let selectedSongs = allSongs.filter { exportPracticeSelectedSongIds.contains($0.id) }
        let allSongsSelected = !allSongs.isEmpty && selectedSongs.count == allSongs.count
        let isCloudReady = library.cloudRootURL != nil
        let canPublishCloud = isCloudReady && exportPracticeToCloud
        let canSaveLocal = exportPracticeToLocal
        let canExport = !selectedSongs.isEmpty && (canPublishCloud || canSaveLocal) && !engine.isExportingPracticeBundle
        let existingSize = existingCloudPracticeBundleSizeString

        let ctaTitle: String = {
            if canPublishCloud && canSaveLocal { return "Publish & Save..." }
            if canPublishCloud { return "Publish to Jelly Cloud" }
            if canSaveLocal { return "Save Local Bundle..." }
            return "Select a Destination"
        }()
        let accentBlue = Color(red: 0.28, green: 0.68, blue: 0.98)

        return VStack(spacing: 0) {
            setlistPopoverHeader(title: "Export Practice") {
                headerBackChevronButton(disabled: engine.isExportingPracticeBundle) {
                    navigate(to: .main, forward: false)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
            // Songs Card (matching Export Reference sessionReferenceSection)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Songs to Include (\(selectedSongs.count)/\(allSongs.count))")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)

                    Spacer()

                    if hasSongs {
                        Button(allSongsSelected ? "Select None" : "Select All") {
                            exportPracticeResultMessage = nil
                            if allSongsSelected {
                                exportPracticeSelectedSongIds.removeAll()
                            } else {
                                exportPracticeSelectedSongIds = Set(allSongs.map(\.id))
                            }
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(accentBlue)
                        .buttonStyle(.plain)
                        .disabled(engine.isExportingPracticeBundle)
                    }
                }

                if !hasSongs {
                    Text("No songs in current setlist.")
                        .font(.system(size: 11.5))
                        .foregroundColor(Color(white: 0.55))
                        .padding(.vertical, 8)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(allSongs.enumerated()), id: \.element.id) { idx, song in
                                let isChecked = exportPracticeSelectedSongIds.contains(song.id)
                                let displayKey = (!song.currentTransposedKey.isEmpty && song.currentTransposedKey != "—")
                                    ? song.currentTransposedKey
                                    : song.musicalKey
                                Button(action: {
                                    exportPracticeResultMessage = nil
                                    if isChecked {
                                        exportPracticeSelectedSongIds.remove(song.id)
                                    } else {
                                        exportPracticeSelectedSongIds.insert(song.id)
                                    }
                                }) {
                                    HStack(spacing: 8) {
                                        Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(isChecked ? accentBlue : Color(white: 0.45))

                                        Text("\(idx + 1). \(song.title.isEmpty ? "Untitled" : song.title)")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundColor(isChecked ? .white : Color(white: 0.55))
                                            .lineLimit(1)
                                            .truncationMode(.tail)

                                        Spacer()

                                        if song.skipInJellyCharts {
                                            Text("Skipped")
                                                .font(.system(size: 9.5, weight: .semibold))
                                                .foregroundColor(Color(white: 0.62))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(Color.white.opacity(0.08))
                                                .cornerRadius(4)
                                                .help("Skipped in Jelly Charts")
                                        }

                                        if !displayKey.isEmpty && displayKey != "—" {
                                            Text(displayKey)
                                                .font(.system(size: 10.5, weight: .bold))
                                                .foregroundColor(isChecked ? accentBlue : Color(white: 0.45))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(Color.white.opacity(0.07))
                                                .cornerRadius(4)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(Color.white.opacity(isChecked ? 0.05 : 0.02))
                                    .cornerRadius(5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(engine.isExportingPracticeBundle)
                            }
                        }
                    }
                    .frame(maxHeight: 165)
                }

                if let sizeStr = existingSize {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10.5))
                        Text("Published in Jelly Cloud (\(sizeStr))")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundColor(Color(red: 0.25, green: 0.88, blue: 0.45))
                } else {
                    Text("Exports individual stems with your current arrangement, key, and tempo baked in.")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(white: 0.58))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(white: 0.16))
            .cornerRadius(6)

            // Destination Checkboxes (matching Export Reference common options)
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Publish to Jelly Cloud", isOn: $exportPracticeToCloud)
                    .toggleStyle(.checkbox)
                    .foregroundColor(isCloudReady ? .white : Color(white: 0.45))
                    .disabled(!isCloudReady || engine.isExportingPracticeBundle)
                    .onChange(of: exportPracticeToCloud) { _, _ in
                        exportPracticeResultMessage = nil
                    }

                if !isCloudReady {
                    Text("Connect a Cloud Library folder in Settings to publish to Jelly Cloud.")
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(white: 0.55))
                        .padding(.leading, 18)
                }

                Toggle("Save Local Copy (.jellypractice)", isOn: $exportPracticeToLocal)
                    .toggleStyle(.checkbox)
                    .foregroundColor(.white)
                    .disabled(engine.isExportingPracticeBundle)
                    .onChange(of: exportPracticeToLocal) { _, _ in
                        exportPracticeResultMessage = nil
                    }
            }
            .font(.system(size: 12.5))

            if engine.isExportingPracticeBundle {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: engine.practiceExportProgress, total: 1.0)
                    Text(engine.practiceExportStatus.isEmpty ? "Exporting Practice..." : engine.practiceExportStatus)
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.7))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            if let msg = exportPracticeResultMessage {
                Text(msg)
                    .font(.system(size: 11))
                    .foregroundColor(
                        msg.lowercased().contains("failed")
                            ? Color(red: 0.98, green: 0.35, blue: 0.38)
                            : Color(red: 0.45, green: 0.92, blue: 0.62)
                    )
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            // Action Footer (matching Export Reference)
            HStack {
                Button("Close") {
                    navigate(to: .main, forward: false)
                }
                .keyboardShortcut(.cancelAction)
                .disabled(engine.isExportingPracticeBundle)

                Spacer()

                Button(action: {
                    startPracticeBundleExport(
                        publishToCloud: canPublishCloud,
                        saveLocal: canSaveLocal,
                        includedSongIds: Set(selectedSongs.map(\.id))
                    )
                }) {
                    Label(ctaTitle, systemImage: canPublishCloud ? "icloud.and.arrow.up" : "arrow.down.doc")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canExport)
            }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 325, height: 496)
        .background(Color(red: 0.12, green: 0.13, blue: 0.15))
    }

    private func startPracticeBundleExport(publishToCloud: Bool, saveLocal: Bool, includedSongIds: Set<UUID>) {
        guard !engine.isExportingPracticeBundle else { return }
        guard publishToCloud || saveLocal else { return }
        let selectedSongs = engine.currentSetlist.songs.filter { includedSongIds.contains($0.id) }
        guard !selectedSongs.isEmpty else {
            exportPracticeResultMessage = "Select at least one song before exporting a Practice Bundle."
            return
        }
        exportPracticeResultMessage = nil
        statusMessage = nil

        if saveLocal {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = currentPracticeBundleFilename
            panel.allowedContentTypes = [UTType(filenameExtension: "jellypractice") ?? .zip]
            panel.message = "Export Practice Bundle for Jelly"
            panel.begin { response in
                guard response == .OK, let url = panel.url else { return }
                runPracticeBundleExport(
                    publishToCloud: publishToCloud,
                    localDestURL: url,
                    selectedSongs: selectedSongs,
                    includedSongIds: includedSongIds
                )
            }
        } else {
            runPracticeBundleExport(
                publishToCloud: publishToCloud,
                localDestURL: nil,
                selectedSongs: selectedSongs,
                includedSongIds: includedSongIds
            )
        }
    }

    private func runPracticeBundleExport(
        publishToCloud: Bool,
        localDestURL: URL?,
        selectedSongs: [Song],
        includedSongIds: Set<UUID>
    ) {
        let cloudDestURL = publishToCloud ? existingCloudPracticeBundleURL : nil
        let setlistSnapshotBase = engine.currentSetlist

        Task { @MainActor in
            engine.practiceExportError = nil
            engine.isExportingPracticeBundle = true
            engine.practiceExportProgress = 0.0
            engine.practiceExportStatus = "Preparing practice stems..."

            do {
                let manifest = try await PracticeAudioBouncer.shared.prepareSetlist(
                    engine: engine,
                    includedSongIds: includedSongIds
                ) { st in
                    Task { @MainActor in
                        let fraction = Double(st.completedSongs) / Double(max(1, st.totalSongs))
                        engine.practiceExportProgress = min(0.85, fraction * 0.85)
                        if let title = st.currentSongTitle, !title.isEmpty {
                            engine.practiceExportStatus = "Bouncing \(title)..."
                        } else {
                            engine.practiceExportStatus = "Preparing practice stems..."
                        }
                    }
                }

                var setlistSnapshot = setlistSnapshotBase
                setlistSnapshot.songs = selectedSongs
                let stemMap = PracticeAudioBouncer.shared.stemURLsBySong()

                engine.practiceExportProgress = 0.90
                engine.practiceExportStatus = publishToCloud ? "Publishing to Jelly Cloud..." : "Packaging Practice Bundle..."

                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("pb_practice_\(UUID().uuidString).jellypractice")

                let byteCount: Int64 = try await Task.detached(priority: .userInitiated) {
                    let fm = FileManager.default
                    defer { try? fm.removeItem(at: tempURL) }

                    try PracticeAudioBouncer.writePracticeBundle(
                        setlist: setlistSnapshot,
                        manifest: manifest,
                        stemURLsBySong: stemMap,
                        to: tempURL
                    )

                    let size = (try? fm.attributesOfItem(atPath: tempURL.path)[.size] as? Int64) ?? 0

                    if let localURL = localDestURL {
                        if fm.fileExists(atPath: localURL.path) {
                            try fm.removeItem(at: localURL)
                        }
                        try fm.copyItem(at: tempURL, to: localURL)
                    }

                    if let cloudURL = cloudDestURL {
                        let practiceDir = cloudURL.deletingLastPathComponent()
                        try fm.createDirectory(at: practiceDir, withIntermediateDirectories: true)
                        if fm.fileExists(atPath: cloudURL.path) {
                            _ = try fm.replaceItemAt(cloudURL, withItemAt: tempURL)
                        } else {
                            try fm.moveItem(at: tempURL, to: cloudURL)
                        }
                    }

                    return size
                }.value

                engine.isExportingPracticeBundle = false
                engine.practiceExportProgress = 1.0
                if publishToCloud && localDestURL != nil {
                    engine.practiceExportStatus = "Published & Saved!"
                } else if publishToCloud {
                    engine.practiceExportStatus = "Published to Jelly Cloud!"
                } else {
                    engine.practiceExportStatus = "Practice Export Complete!"
                }

                let sizeText = ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file)
                if publishToCloud && localDestURL != nil {
                    exportPracticeResultMessage = "Published to Jelly Cloud (\(sizeText)) and saved local copy."
                } else if publishToCloud {
                    exportPracticeResultMessage = "Published to Jelly Cloud (\(sizeText)). Google Drive will sync automatically."
                } else {
                    exportPracticeResultMessage = "Saved local Practice Bundle (\(sizeText))."
                }

                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if !engine.isExportingPracticeBundle {
                    engine.practiceExportStatus = ""
                }
            } catch {
                engine.isExportingPracticeBundle = false
                engine.practiceExportError = error.localizedDescription
                engine.practiceExportStatus = "Export failed: \(error.localizedDescription)"
                exportPracticeResultMessage = "Practice export failed: \(error.localizedDescription)"

                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if !engine.isExportingPracticeBundle {
                    engine.practiceExportStatus = ""
                    engine.practiceExportError = nil
                }
            }
        }
    }

    private func loadSetlistAsync(from url: URL, refreshLibraryAfter: Bool = false, errorPrefix: String = "Open error", inPlace: Bool = false) {
        guard !isLoadingSetlist else { return }
        isLoadingSetlist = true
        engine.openSessionInBackground(from: url, refreshLibraryAfter: refreshLibraryAfter, inPlace: inPlace)
        isLoadingSetlist = false
        onDismiss()
    }

    private func restoreFromPreviousSave() {
        if let currentURL = engine.currentSessionURL {
            loadSetlistAsync(from: currentURL, errorPrefix: "Restore error")
        } else {
            openSessionDialog()
        }
    }
}

private struct InlineSetlistDatePickerRow: View {
    @Binding var selectedDate: Date
    @State private var isExpanded: Bool = false
    @State private var displayedMonth: Date
    @State private var isHoveringRow: Bool = false

    private let calendar = Calendar.current
    private let accentBlue = Color(red: 0.28, green: 0.68, blue: 0.98)

    init(selectedDate: Binding<Date>) {
        self._selectedDate = selectedDate
        self._displayedMonth = State(initialValue: selectedDate.wrappedValue)
    }

    private var formattedPillDate: String {
        let df = DateFormatter()
        df.dateFormat = "MMM d, yyyy"
        return df.string(from: selectedDate)
    }

    private var monthYearTitle: String {
        let df = DateFormatter()
        df.dateFormat = "MMMM yyyy"
        return df.string(from: displayedMonth)
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortWeekdaySymbols
        let firstIndex = max(0, min(symbols.count - 1, calendar.firstWeekday - 1))
        return Array(symbols[firstIndex...] + symbols[..<firstIndex])
    }

    private var monthGridInfo: (startOfMonth: Date, leadingDays: Int, totalCells: Int) {
        let comps = calendar.dateComponents([.year, .month], from: displayedMonth)
        let startOfMonth = calendar.date(from: comps) ?? displayedMonth
        let weekday = calendar.component(.weekday, from: startOfMonth)
        let leadingDays = (weekday - calendar.firstWeekday + 7) % 7
        let daysInMonth = calendar.range(of: .day, in: .month, for: startOfMonth)?.count ?? 30
        let totalCells = ((leadingDays + daysInMonth + 6) / 7) * 7
        return (startOfMonth, leadingDays, totalCells)
    }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
            }) {
                HStack {
                    Text("Date")
                        .font(.system(size: 13.5))
                        .foregroundColor(.white)

                    Spacer()

                    HStack(spacing: 6) {
                        Text(formattedPillDate)
                            .font(.system(size: 13, weight: .medium))
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .opacity(0.8)
                    }
                    .foregroundColor(isExpanded ? accentBlue : .white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(isExpanded ? accentBlue.opacity(0.16) : Color.white.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(isExpanded ? accentBlue.opacity(0.45) : Color.white.opacity(0.10), lineWidth: 1)
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(isHoveringRow ? Color(red: 0.20, green: 0.21, blue: 0.23) : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHoveringRow = $0 }

            if isExpanded {
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .frame(height: 1)

                    VStack(spacing: 8) {
                        HStack(spacing: 6) {
                            Button(action: { shiftMonth(by: -1) }) {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 26, height: 26)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(Color.white.opacity(0.06))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(Color.white.opacity(0.10), lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)

                            Button(action: { shiftMonth(by: 1) }) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 26, height: 26)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(Color.white.opacity(0.06))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(Color.white.opacity(0.10), lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)

                            Text(monthYearTitle)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.leading, 2)

                            Spacer()

                            Button(action: {
                                let today = Date()
                                selectedDate = today
                                displayedMonth = today
                            }) {
                                Text("Today")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(accentBlue)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5)
                                            .fill(accentBlue.opacity(0.12))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 5)
                                            .stroke(accentBlue.opacity(0.35), lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }

                        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                                Text(symbol)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(Color(white: 0.56))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 3)
                            }
                        }

                        let grid = monthGridInfo
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(0..<grid.totalCells, id: \.self) { idx in
                                if let cellDate = calendar.date(byAdding: .day, value: idx - grid.leadingDays, to: grid.startOfMonth) {
                                    let dayNumber = calendar.component(.day, from: cellDate)
                                    let isSelected = calendar.isDate(cellDate, inSameDayAs: selectedDate)
                                    let isToday = calendar.isDateInToday(cellDate)
                                    let isCurrentMonth = calendar.isDate(cellDate, equalTo: grid.startOfMonth, toGranularity: .month)

                                    Button(action: {
                                        selectedDate = cellDate
                                        if !isCurrentMonth {
                                            displayedMonth = cellDate
                                        }
                                    }) {
                                        Text("\(dayNumber)")
                                            .font(.system(size: 12.5, weight: (isSelected || isToday) ? .bold : .medium))
                                            .foregroundColor(
                                                isSelected
                                                    ? .white
                                                    : (isToday
                                                        ? accentBlue
                                                        : (isCurrentMonth ? .white : Color.white.opacity(0.28)))
                                            )
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 32)
                                            .background(
                                                Circle()
                                                    .fill(isSelected ? accentBlue : Color.clear)
                                            )
                                            .overlay(
                                                Circle()
                                                    .stroke((isToday && !isSelected) ? accentBlue.opacity(0.65) : Color.clear, lineWidth: 1)
                                            )
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .background(Color(red: 0.135, green: 0.145, blue: 0.16))
            }
        }
        .onChange(of: selectedDate) { newValue in
            if !calendar.isDate(newValue, equalTo: displayedMonth, toGranularity: .month) {
                displayedMonth = newValue
            }
        }
    }

    private func shiftMonth(by offset: Int) {
        if let updated = calendar.date(byAdding: .month, value: offset, to: displayedMonth) {
            displayedMonth = updated
        }
    }
}

private struct ServiceTimeChipsFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            usedWidth = max(usedWidth, currentX + size.width)
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: usedWidth, height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(size))
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

private struct MacOSMenuMaterialBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .menu
        view.blendingMode = .withinWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .menu
        nsView.blendingMode = .withinWindow
        nsView.state = .active
        nsView.appearance = NSAppearance(named: .darkAqua)
    }
}

private struct MacOSFilterMenuRow: View {
    let title: String
    let isChecked: Bool
    var showCheckmarkSlot: Bool = true
    let action: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if showCheckmarkSlot {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .opacity(isChecked ? 1 : 0)
                        .frame(width: 12, alignment: .center)
                }
                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
            }
            .foregroundColor(isHovered ? .white : Color.white.opacity(0.92))
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isHovered ? Color(nsColor: .selectedContentBackgroundColor) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
