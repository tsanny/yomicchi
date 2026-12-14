import AppKit
import YomiCore

/// The menu bar item and its menu. The menu is rebuilt on every open.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let lookup = Lookup()
    private lazy var popup = Popup(lookup: lookup)
    private lazy var scanner = Scanner(popup: popup, lookup: lookup)
    private lazy var browserPause = BrowserPause { [scanner] in scanner.pausedApps = $0 }
    private let updater = Updater()
    private var statusItem: NSStatusItem?
    /// The menu's own store connection, opened on the first menu open so launch never touches the database.
    private var store: DictionaryStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = mainMenu()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = menuBarIcon()
        item.menu = NSMenu()
        item.menu?.delegate = self
        statusItem = item
        scanner.start()
        browserPause.refresh()
        updater.start()
        Task.detached(priority: .utility) { await warmUpOCR() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let update = updater.updateItem() {
            menu.addItem(update)
            menu.addItem(.separator())
        }
        let titles: [String]
        let status: String
        do {
            if store == nil { store = try DictionaryStore(url: DictionaryStore.defaultURL) }
            titles = try store?.dictionaries().map(\.title) ?? []
            status = titles.count == 1 ? "1 dictionary" : "\(titles.count) dictionaries"
        } catch {
            titles = []
            status = "Dictionary error: \(error.localizedDescription)"
        }
        let granted = CGPreflightScreenCaptureAccess()
        menu.addItem(withTitle: granted ? status : "Screen Recording not granted", action: nil, keyEquivalent: "")
        menu.addItem(.separator())

        menu.addItem(withTitle: "Dictionaries…", action: #selector(openDictionaries), keyEquivalent: "").target = self
        for title in titles {
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").indentationLevel = 1
        }
        menu.addItem(.separator())

        let modifiers = NSMenu()
        for modifier in ScanModifier.allCases {
            let item = modifiers.addItem(withTitle: modifier.rawValue.capitalized, action: #selector(pickModifier), keyEquivalent: "")
            item.target = self
            item.representedObject = modifier.rawValue
            item.state = modifier == .current ? .on : .off
        }
        menu.addItem(withTitle: "Scan Modifier", action: nil, keyEquivalent: "").submenu = modifiers
        menu.addItem(browserPause.menuItem())
        let autoPlay = menu.addItem(withTitle: "Play Audio Automatically", action: #selector(toggleAutoPlay), keyEquivalent: "")
        autoPlay.target = self
        autoPlay.state = Popup.autoPlay ? .on : .off
        let scanPopups = menu.addItem(withTitle: "Scan Text in Popups", action: #selector(toggleScanPopups), keyEquivalent: "")
        scanPopups.target = self
        scanPopups.state = Popup.scanPopups ? .on : .off
        menu.addItem(withTitle: "Anki Settings…", action: #selector(openAnkiSettings), keyEquivalent: "").target = self
        if !granted {
            menu.addItem(withTitle: "Grant Screen Recording…", action: #selector(grantScreenRecording), keyEquivalent: "").target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "About Yomicchi \(Version.currentText)", action: #selector(showAbout), keyEquivalent: "").target = self
        menu.addItem(updater.checkItem())
        menu.addItem(withTitle: "Yomicchi on GitHub…", action: #selector(openGitHub), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit Yomicchi", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    }

    @objc private func pickModifier(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let modifier = ScanModifier(rawValue: raw) {
            ScanModifier.current = modifier
        }
    }

    @objc private func toggleAutoPlay() { Popup.autoPlay.toggle() }
    @objc private func toggleScanPopups() { Popup.scanPopups.toggle() }

    @objc private func openAnkiSettings() { AnkiSettingsWindow.show() }

    @objc private func openDictionaries() { DictionariesWindow.show(lookup: lookup) }

    @objc private func openGitHub() { NSWorkspace.shared.open(URL(string: "https://github.com/tsanny/yomicchi")!) }

    /// The standard panel: version, build and the license line from Info.plist.
    @objc private func showAbout() {
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    @objc private func grantScreenRecording() {
        CGRequestScreenCaptureAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
}

/// Shown while a settings window makes Yomicchi a regular app: Quit, and the Edit and Window keys the settings fields need.
func mainMenu() -> NSMenu {
    func submenu(_ title: String, _ items: [(String, Selector, String)]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = NSMenu(title: title)
        for (name, action, key) in items { item.submenu?.addItem(withTitle: name, action: action, keyEquivalent: key) }
        return item
    }
    let menu = NSMenu()
    menu.addItem(submenu("Yomicchi", [("Quit Yomicchi", #selector(NSApplication.terminate(_:)), "q")]))
    menu.addItem(submenu("Edit", [
        ("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"),
        ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
        ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a"),
    ]))
    menu.addItem(submenu("Window", [
        ("Close", #selector(NSWindow.performClose(_:)), "w"), ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
    ]))
    return menu
}
