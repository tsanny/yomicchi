import AppKit
import UniformTypeIdentifiers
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
    private var importStatus: String?
    private weak var importItem: NSMenuItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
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

        let importItem = menu.addItem(withTitle: importStatus ?? "Import Dictionary…",
                                      action: importStatus == nil ? #selector(importDictionaries) : nil, keyEquivalent: "")
        importItem.target = self
        self.importItem = importItem
        for title in titles {
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").indentationLevel = 1
        }
        menu.addItem(withTitle: "Get Dictionaries…", action: #selector(getDictionaries), keyEquivalent: "").target = self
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

    @objc private func importDictionaries() {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        setImportStatus("Importing…")
        DispatchQueue.global(qos: .userInitiated).async {
            let failure: Error?
            do {
                let store = try DictionaryStore(url: DictionaryStore.defaultURL)
                for (n, url) in urls.enumerated() {
                    var shown = -1
                    try store.importDictionary(zip: url) { progress in
                        let percent = Int(progress * 100)
                        guard percent != shown else { return }
                        shown = percent
                        DispatchQueue.main.async { self.setImportStatus("Importing \(n + 1)/\(urls.count): \(percent)%") }
                    }
                }
                failure = nil
            } catch {
                failure = error
            }
            DispatchQueue.main.async { self.finishImport(failure) }
        }
    }

    private func finishImport(_ failure: Error?) {
        setImportStatus(nil)
        Task { await lookup.reset() }
        guard let failure else { return }
        NSApp.activate()
        NSAlert(error: failure).runModal()
    }

    private func setImportStatus(_ status: String?) {
        importStatus = status
        importItem?.title = status ?? "Import Dictionary…"
    }

    @objc private func pickModifier(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let modifier = ScanModifier(rawValue: raw) {
            ScanModifier.current = modifier
        }
    }

    @objc private func openAnkiSettings() { AnkiSettingsWindow.show() }

    @objc private func getDictionaries() { NSWorkspace.shared.open(URL(string: "https://github.com/yomidevs/jmdict-yomitan/releases")!) }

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
