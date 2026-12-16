import SwiftUI
import AppKit

/// Manages draggable, resizable macOS editor windows (`NSWindow`) hosted via `NSHostingController`.
@MainActor
public final class FloatingEditorWindowController: NSObject, NSWindowDelegate {
    public static let shared = FloatingEditorWindowController()
    public static let chordProEditorWindowKey = "chordProEditor"

    private var entries: [String: (window: NSWindow, hostingController: NSHostingController<AnyView>)] = [:]

    private override init() {
        super.init()
    }

    public func isOpen(key: String) -> Bool {
        entries[key] != nil
    }

    @discardableResult
    public func bringToFront(key: String) -> Bool {
        guard let entry = entries[key] else { return false }
        entry.window.makeKeyAndOrderFront(nil)
        return true
    }

    public func close(key: String) {
        entries[key]?.window.close()
    }

    public func present<Content: View>(
        key: String,
        title: String,
        defaultSize: NSSize,
        minSize: NSSize,
        autosaveName: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        let root = AnyView(content())
        if let existing = entries[key] {
            existing.window.title = title
            existing.hostingController.rootView = root
            existing.window.makeKeyAndOrderFront(nil)
            return
        }

        let hostingController = NSHostingController(rootView: root)
        hostingController.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.10, green: 0.11, blue: 0.13, alpha: 1.0)
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.contentMinSize = minSize
        window.delegate = self
        window.contentViewController = hostingController
        window.setContentSize(defaultSize)

        if let mainWindow = NSApp.mainWindow {
            let mainFrame = mainWindow.frame
            let origin = NSPoint(
                x: mainFrame.midX - defaultSize.width * 0.5,
                y: mainFrame.midY - defaultSize.height * 0.5
            )
            window.setFrameOrigin(origin)
        } else {
            window.center()
        }

        if let autosaveName = autosaveName {
            window.setFrameAutosaveName(autosaveName)
            window.setFrameUsingName(autosaveName)
        }

        let contentSize = window.contentRect(forFrameRect: window.frame).size
        if contentSize.width < minSize.width || contentSize.height < minSize.height {
            window.setContentSize(NSSize(
                width: max(contentSize.width, defaultSize.width),
                height: max(contentSize.height, defaultSize.height)
            ))
        }

        entries[key] = (window: window, hostingController: hostingController)
        window.makeKeyAndOrderFront(nil)
    }

    public func updateTitle(key: String, title: String) {
        entries[key]?.window.title = title
    }

    public func windowWillClose(_ notification: Notification) {
        guard let closingWindow = notification.object as? NSWindow else { return }
        if let matchedKey = entries.first(where: { $0.value.window === closingWindow })?.key {
            entries.removeValue(forKey: matchedKey)
        }
    }

    public static func presentChordChartEditor(engine: MultitrackAudioEngine, songId: UUID) {
        let song = engine.currentSetlist.songs.first(where: { $0.id == songId }) ?? engine.currentSong
        let keySuffix = song.currentTransposedKey.isEmpty ? "" : " (Key \(song.currentTransposedKey))"
        let title = "Chord Chart - \(song.title)\(keySuffix)"
        shared.present(
            key: chordProEditorWindowKey,
            title: title,
            defaultSize: NSSize(width: 1020, height: 680),
            minSize: NSSize(width: 860, height: 520),
            autosaveName: "PeanutButter.ChordProEditorWindow.v4"
        ) {
            SongChartEditorSheetView(
                engine: engine,
                songId: songId,
                onSongChanged: { newSong in
                    let keySuffix = newSong.currentTransposedKey.isEmpty ? "" : " (Key \(newSong.currentTransposedKey))"
                    shared.updateTitle(key: chordProEditorWindowKey, title: "Chord Chart - \(newSong.title)\(keySuffix)")
                },
                onDismiss: {
                    shared.close(key: chordProEditorWindowKey)
                }
            )
            .id("\(song.id.uuidString)-\(song.chart?.revisionHash ?? "none")")
        }
    }
}
