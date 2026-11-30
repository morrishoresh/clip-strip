import AppKit
import ServiceManagement
import SwiftUI

/// Menu bar item that shows a strip of recent clipboard items and pastes the chosen one
/// into the frontmost app. The strip panel is non-activating, so that app stays frontmost.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panel: StripPanel?
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private var workspaceObservers: [NSObjectProtocol] = []
    private let store = ClipboardStore()
    private let selection = StripSelection()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "ClipStrip")
            button.action = #selector(toggleStrip(_:))
            button.target = self
        }
        enableLaunchAtLoginOnFirstRun()
    }

    private func enableLaunchAtLoginOnFirstRun() {
        let key = "didSetUpLaunchAtLogin"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        try? SMAppService.mainApp.register()
    }

    // MARK: - Strip

    /// The strip closes like a menu: on a click outside it, an app or Space switch, Escape,
    /// pasting an item, or clicking the status item again.
    @objc private func toggleStrip(_ sender: NSStatusBarButton) {
        if panel != nil {
            closeStrip()
            return
        }
        selection.index = 0
        let panel = StripPanel(
            rootView: StripView(store: store, selection: selection, onPaste: { [weak self] in self?.paste($0) }),
            anchor: sender
        )
        panel.show()
        panel.makeKey()
        self.panel = panel
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event) == true ? nil : event
        }
        // Global monitors see only events sent to other apps, i.e. clicks outside the strip.
        // The status item's click can arrive here too; skip it so toggleStrip closes the strip instead of
        // this closing it on mouse-down and the button's action reopening it on mouse-up.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            guard let self, !self.isOverStatusItem(NSEvent.mouseLocation) else { return }
            self.closeStrip()
        }
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers = [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification].map {
            center.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in self?.closeStrip() }
        }
    }

    private func isOverStatusItem(_ point: NSPoint) -> Bool {
        guard let button = statusItem.button, let window = button.window else { return false }
        return window.convertToScreen(button.convert(button.bounds, to: nil)).contains(point)
    }

    private func closeStrip() {
        panel?.orderOut(nil)
        panel = nil
        for monitor in [keyMonitor, clickMonitor].compactMap({ $0 }) { NSEvent.removeMonitor(monitor) }
        keyMonitor = nil
        clickMonitor = nil
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceObservers = []
    }

    /// Left/Right move the selection, Return pastes, Escape closes.
    private func handleKey(_ event: NSEvent) -> Bool {
        let count = store.items.count
        switch event.keyCode {
        case 123: selection.moveByKeyboard(to: max(selection.index - 1, 0))
        case 124: selection.moveByKeyboard(to: min(selection.index + 1, max(count - 1, 0)))
        case 36, 76:
            if store.items.indices.contains(selection.index) { paste(store.items[selection.index]) }
        case 53: closeStrip()
        default: return false
        }
        return true
    }

    // MARK: - Paste

    private func paste(_ item: ClipItem) {
        store.copy(item)
        closeStrip()

        // Posting ⌘V needs Accessibility. Without it the item is still on the clipboard.
        guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else { return }
        guard let target = NSWorkspace.shared.frontmostApplication,
              target.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        target.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { Self.postCommandV() }
    }

    private static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: keyDown)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }
}
