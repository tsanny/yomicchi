import AppKit

/// The settings windows. A menu bar app's window does not come to the front from Mission Control,
/// so Yomicchi is a regular app, with a Dock icon, while one of them is open.
@MainActor
enum SettingsWindows {
    /// The close observer of each open window.
    private static var open: [ObjectIdentifier: NSObjectProtocol] = [:]

    /// Open, even while the app is hidden and the window is not visible.
    static func isOpen(_ window: NSWindow) -> Bool { open[ObjectIdentifier(window)] != nil }

    static func show(_ window: NSWindow) {
        let id = ObjectIdentifier(window)
        if open[id] == nil {
            open[id] = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { closed(id) }
            }
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private static func closed(_ id: ObjectIdentifier) {
        if let observer = open.removeValue(forKey: id) { NotificationCenter.default.removeObserver(observer) }
        if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}
