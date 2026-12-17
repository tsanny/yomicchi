import AppKit
import AVFoundation
import WebKit
import YomiCore

/// What the popup shows: a rendered page, and the scanned text's rect in CG global coordinates.
struct PopupContent: Sendable {
    /// A scan's page has no Anki buttons. The popup adds them once AnkiConnect answers.
    let html: String
    let anchor: CGRect
    /// The lookup behind the page and where it came from, for the Anki buttons. nil for messages.
    var result: LookupResult? = nil
    var query = ""
    var scan: ScanContext? = nil
    var states: [AnkiButtonState]? = nil
    /// Entries whose 🔊 found no audio.
    var noAudio: Set<Int> = []

    /// The page with the buttons known so far.
    var page: String { result.map { Renderer.html($0, anki: states, noAudio: noAudio) } ?? html }
}

private let popupSize = NSSize(width: 420, height: 300)

/// 6 pt below `anchor`, flipped above when it does not fit, clamped into `visible`. Cocoa coordinates.
func popupFrame(below anchor: NSRect, in visible: NSRect) -> NSRect {
    var y = anchor.minY - 6 - popupSize.height
    if y < visible.minY { y = anchor.maxY + 6 }
    return NSRect(x: min(max(anchor.minX, visible.minX), visible.maxX - popupSize.width),
                  y: min(max(y, visible.minY), visible.maxY - popupSize.height),
                  width: popupSize.width, height: popupSize.height)
}

/// `states` with a spinner on each entry whose note key is in `adding`. canAddNotes still says ＋ while an add runs.
func markAdding(_ states: [AnkiButtonState], keys: [String], adding: Set<String>) -> [AnkiButtonState] {
    states.enumerated().map { i, state in i < keys.count && adding.contains(keys[i]) ? .adding : state }
}

/// The entries whose note key is `key`. With `showing`, only those whose button is in that state.
func matchingEntries(_ key: String, keys: [String], states: [AnkiButtonState], showing: AnkiButtonState?) -> [Int] {
    states.indices.filter { $0 < keys.count && keys[$0] == key && (showing == nil || states[$0] == showing) }
}

/// The write that ＋ or ↻ on entry `index` starts, from what its button shows (see Mining.write).
/// nil when the button offers none or a write of note `key` already runs.
func startWrite(_ key: String, at index: Int, states: [AnkiButtonState]?, adding: inout Set<String>) -> DuplicateBehavior? {
    guard let states, states.indices.contains(index) else { return nil }
    let write: DuplicateBehavior
    switch states[index] {
    case .add: write = .prevent
    case .added(_, let duplicate, _) where duplicate != .prevent: write = duplicate
    default: return nil
    }
    return adding.insert(key).inserted ? write : nil
}

/// A borderless panel refuses key status by default. Key status lets the user select and copy text.
private final class PopupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// WebKit shows the hand cursor and hover, and acts on a click, only in a key window.
/// So the popup becomes key while the pointer is over it, and leaving gives the focus back.
private final class PopupWebView: WKWebView {
    private lazy var hover = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
    /// Yomicchi was the active app before the pointer came in, so leaving keeps it active.
    private var wasActive = false

    /// For a popup that opens under a pointer that has not moved yet.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if !trackingAreas.contains(hover) { addTrackingArea(hover) }
    }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === hover, let window, !window.isKeyWindow {
            wasActive = NSApp.isActive
            window.makeKey()
        }
        super.mouseEntered(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === hover, window?.isKeyWindow == true, !wasActive { NSApp.deactivate() }
        super.mouseExited(with: event)
    }
}

/// The lookup popup and the highlight over the matched text. Holding the scan key over a popup's text opens a child
/// popup, and so on down to `maxDepth`. A popup has at most one child, and hiding a popup hides its child.
@MainActor
final class Popup: NSObject, WKNavigationDelegate {
    /// How many popups can open below the first one.
    private static let maxDepth = 3
    /// 0 for the popup that scans the screen.
    private let depth: Int
    private(set) var child: Popup?
    private weak var root: Popup?
    private(set) var takingScreenshot = false
    /// What the user chose in the camera menu.
    private var picked: Screenshot?
    private let lookup: Lookup
    private let panel = PopupPanel(contentRect: NSRect(origin: .zero, size: popupSize),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let highlight = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    private let web: WKWebView
    private var loadedHTML: String?
    private var current: PopupContent?
    /// Bumped whenever the page changes, so a slow Anki reply for an older page is dropped.
    private var generation = 0
    /// Keys of the notes being added (see Mining.noteKey), for the whole chain. It outlives pages and hide(),
    /// so any page of any popup shows the spinner and cannot add the same note again.
    private static var adding: Set<String> = []
    /// Escape closes the deepest popup. Only the first popup has it: the hotkey can be registered once.
    private var escape: EscapeKey?
    /// The last clip, kept so 🔊 can replay it without a download.
    private var player: (key: String, player: AVAudioPlayer)?
    /// The word asked for last, so an older download does not play over it.
    private var wantedAudio = ""

    /// "Scan Text in Popups" in the menu. On by default, as in Yomitan.
    static var scanPopups: Bool {
        get { UserDefaults.standard.object(forKey: "scanPopups") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "scanPopups") }
    }

    /// "Play Audio Automatically" in the menu. Off by default, as in Yomitan.
    static var autoPlay: Bool {
        get { UserDefaults.standard.bool(forKey: "autoPlayAudio") }
        set { UserDefaults.standard.set(newValue, forKey: "autoPlayAudio") }
    }

    init(lookup: Lookup, depth: Int = 0) {
        self.lookup = lookup
        self.depth = depth
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        web = PopupWebView(frame: NSRect(origin: .zero, size: popupSize), configuration: config)
        super.init()
        if depth == 0 { escape = EscapeKey { [weak self] in self?.deepest.hide() } }
        web.navigationDelegate = self
        web.autoresizingMask = [.width, .height]

        let box = NSView(frame: web.frame)
        box.wantsLayer = true
        box.layer?.cornerRadius = 8
        box.layer?.masksToBounds = true
        box.addSubview(web)
        panel.contentView = box
        panel.level = .popUpMenu
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let mark = NSView()
        mark.wantsLayer = true
        mark.layer?.borderWidth = 1.5
        mark.layer?.borderColor = NSColor.controlAccentColor.cgColor
        mark.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.15).cgColor
        mark.layer?.cornerRadius = 3
        highlight.contentView = mark
        highlight.ignoresMouseEvents = true
        highlight.isOpaque = false
        highlight.backgroundColor = .clear
        highlight.hasShadow = false
        highlight.level = .popUpMenu
        highlight.collectionBehavior = panel.collectionBehavior
    }

    /// nil hides the popup and the highlight, like Yomitan when the scan finds nothing.
    func show(_ content: PopupContent?) {
        guard var content else { return hide() }
        let samePage = content.html == current?.html
        // Same entries, such as another point on the same word: keep the buttons and any Anki reply still on its way.
        if samePage {
            content.states = current?.states
            content.noAudio = current?.noAudio ?? []
        } else {
            generation += 1
        }
        child?.hide()
        current = content
        let anchor = cocoaRect(fromCG: content.anchor)
        highlight.setFrame(anchor.insetBy(dx: -2, dy: -2), display: true)
        highlight.orderFrontRegardless()
        let center = NSPoint(x: anchor.midX, y: anchor.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.screens[0]
        panel.setFrame(popupFrame(below: anchor, in: screen.visibleFrame), display: false)
        load(content.page)
        panel.orderFrontRegardless()
        escape?.isActive = true
        if !samePage {
            fillAnkiButtons()
            if Popup.autoPlay { playAudio(entry: 0) }
        }
    }

    /// Asks AnkiConnect which entries are already notes, off the main thread, and redraws the page with the buttons.
    private func fillAnkiButtons() {
        guard let content = current, let result = content.result else { return }
        let page = generation
        let settings = loadAnkiSettings()
        Task {
            let states = await Task.detached { Mining.states(result, query: content.query, scan: content.scan, settings: settings) }.value
            guard let states, page == generation, var shown = current else { return }
            shown.states = withAdds(states, result, query: content.query, scan: content.scan, settings: settings)
            current = shown
            load(shown.page)
        }
    }

    /// AnkiConnect's states, with a spinner on each entry whose note is still being added.
    private func withAdds(_ states: [AnkiButtonState]?, _ result: LookupResult, query: String, scan: ScanContext?,
                          settings: AnkiSettings) -> [AnkiButtonState]? {
        guard !Popup.adding.isEmpty, let states else { return states }
        let keys = result.entries.map { Mining.noteKey($0, query: query, scan: scan, settings: settings) }
        return markAdding(states, keys: keys, adding: Popup.adding)
    }

    func hide() {
        child?.hide()
        escape?.isActive = false
        player?.player.stop()
        panel.orderOut(nil)
        highlight.orderOut(nil)
        loadedHTML = nil
        current = nil
        generation += 1
    }

    /// The deepest shown popup of this chain that contains the point.
    func popup(at cocoaPoint: NSPoint) -> Popup? {
        if let hit = child?.popup(at: cocoaPoint) { return hit }
        return panel.isVisible && panel.frame.contains(cocoaPoint) ? self : nil
    }

    private var deepest: Popup {
        var p = self
        while let c = p.child, c.panel.isVisible { p = c }
        return p
    }

    var canOpenChild: Bool { depth < Popup.maxDepth }

    /// The child popup to show a page scan in, made on first use. nil when the chain is full or this popup is hidden.
    func childForShowing() -> Popup? {
        guard canOpenChild, panel.isVisible else { return nil }
        if child == nil {
            child = Popup(lookup: lookup, depth: depth + 1)
            child?.root = root ?? self
        }
        return child
    }

    /// The lookup for the word under `p` (Cocoa) in this page, for the child popup. nil when no word is there.
    func scanPage(at p: NSPoint) async -> PopupContent? {
        let page = generation
        guard panel.isVisible, !web.isLoading else { return nil }
        let point = web.convert(panel.convertPoint(fromScreen: p), from: nil) // WKWebView is flipped: top-left origin, as in CSS
        guard let hit = await readPageHit(web, at: point), let result = try? await lookup.lookup(hit.text), result.matchLength > 0,
              page == generation else { return nil }
        let match = hit.rects.prefix(result.matchLength).reduce(CGRect.null) { $0.union($1) }
        let anchor = cgRect(fromCocoa: panel.convertToScreen(web.convert(match, to: nil)))
        let scan = ScanContext(line: hit.line, index: hit.index, image: nil, documentTitle: current?.scan?.documentTitle ?? "")
        return PopupContent(html: Renderer.html(result), anchor: anchor, result: result, query: hit.text, scan: scan)
    }

    /// Skips identical pages, so moving within one word does not reload and flicker.
    private func load(_ html: String) {
        guard html != loadedHTML else { return }
        loadedHTML = html
        web.loadHTMLString(html, baseURL: nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        // loadHTMLString with a nil base URL loads about:blank. That is the only navigation we allow.
        if url?.scheme == "about", action.navigationType == .other { return decisionHandler(.allow) }
        decisionHandler(.cancel)
        guard let url, url.scheme == "yomicchi" else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.host {
        case "lookup":
            if let q = items.first(where: { $0.name == "q" })?.value { lookUp(q) }
        case "anki":
            guard let entry = items.first(where: { $0.name == "entry" })?.value.flatMap(Int.init) else { break }
            switch url.path {
            case "/view": viewNotes(entry: entry)
            case "/write": write(entry: entry)
            case "/screenshot" where action.navigationType == .linkActivated: screenshot(entry: entry)
            default: break
            }
        case "audio":
            if let entry = items.first(where: { $0.name == "entry" })?.value.flatMap(Int.init) { playAudio(entry: entry) }
        default:
            break
        }
    }

    /// A lookup link: the new page replaces the old one in place.
    private func lookUp(_ q: String) {
        Task {
            var content: PopupContent
            do {
                if let result = try await lookup.lookup(q) {
                    let settings = loadAnkiSettings()
                    let states = withAdds(await Task.detached { Mining.states(result, query: q, scan: nil, settings: settings) }.value,
                                          result, query: q, scan: nil, settings: settings)
                    content = PopupContent(html: Renderer.html(result, anki: states), anchor: .null, result: result, query: q, states: states)
                } else {
                    content = PopupContent(html: Renderer.html(message: noDictionaryMessage), anchor: .null)
                }
            } catch {
                content = PopupContent(html: Renderer.html(message: "Lookup failed: \(error.localizedDescription)"), anchor: .null)
            }
            current = content
            generation += 1
            child?.hide()
            load(content.html)
            if Popup.autoPlay { playAudio(entry: 0) }
        }
    }

    /// ✓ shows the entry's notes in Anki's browser. An error replaces the button.
    private func viewNotes(entry index: Int) {
        guard let content = current, let result = content.result, result.entries.indices.contains(index) else { return }
        let entry = result.entries[index]
        let page = generation
        let settings = loadAnkiSettings()
        Task {
            let failure = await Task.detached { () -> String? in
                do {
                    try Mining.view(entry, query: content.query, scan: content.scan, settings: settings)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            if let failure, page == generation { setAnkiState(.error(failure), entry: index) }
        }
    }

    /// While the user picks and takes a screenshot, scans stop and Escape goes to macOS.
    private func setCaptureMode(_ active: Bool) {
        takingScreenshot = active
        escape?.isActive = !active && current != nil
    }

    /// Takes the chain off the screen but keeps its pages and their scroll positions, unlike hide().
    private func setOffScreen(_ off: Bool) {
        var popup: Popup? = self
        while let p = popup, p.current != nil {
            for window in [p.highlight, p.panel] {
                if off { window.orderOut(nil) } else { window.orderFrontRegardless() }
            }
            popup = p.child
        }
    }

    @objc private func pick(_ item: NSMenuItem) { picked = item.representedObject as? Screenshot }

    /// Blocks while the menu is open. nil when the user closes it.
    private func pickScreenshot() -> Screenshot? {
        let menu = NSMenu()
        for kind in Screenshot.allCases {
            let item = menu.addItem(withTitle: kind.rawValue, action: #selector(pick), keyEquivalent: "")
            item.target = self
            item.representedObject = kind
            item.image = NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil)
        }
        picked = nil
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        return picked
    }

    /// The camera captures the screen and adds the image to the entry's note. The button shows how it went.
    private func screenshot(entry index: Int) {
        let owner = root ?? self
        guard !owner.takingScreenshot, let content = current, let entries = content.result?.entries,
              entries.indices.contains(index), let states = content.states, states.indices.contains(index),
              case .added(let ids, let duplicate, _) = states[index] else { return }
        let settings = loadAnkiSettings()
        guard settings.isConfigured, !settings.screenshotFields.isEmpty else {
            owner.hide()
            let alert = NSAlert()
            alert.messageText = "Choose a screenshot field"
            alert.informativeText = "Put {screenshot} in the image field in Anki Settings, then click Save."
            alert.addButton(withTitle: "Anki Settings…")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn { AnkiSettingsWindow.show() }
            return
        }
        let key = Mining.noteKey(entries[index], query: content.query, scan: content.scan, settings: settings)
        guard !Popup.adding.contains(key) else { return }
        owner.setCaptureMode(true)
        guard let kind = pickScreenshot() else { return owner.setCaptureMode(false) }
        Popup.adding.insert(key)
        let screen = panel.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        let page = generation
        func note(_ screenshot: ScreenshotState) -> AnkiButtonState {
            .added(noteIDs: ids, duplicate: duplicate, screenshot: screenshot)
        }
        if kind != .screen { owner.setOffScreen(true) }
        Task {
            let capture = await Task.detached { try await kind.take(display: screen ?? CGMainDisplayID()) }.result
            if kind != .screen { owner.setOffScreen(false) }
            owner.setCaptureMode(false)
            var outcome = states[index]
            do {
                if let png = try capture.get() {
                    setAnkiState(note(.saving), key: key, settings: settings)
                    try await Task.detached {
                        try Mining.attachScreenshot(png, id: ids.first, key: key, settings: settings)
                    }.value
                    outcome = note(.saved(fields: settings.screenshotFields.sorted().joined(separator: ", ")))
                }
            } catch {
                outcome = note(.failed(error.localizedDescription))
                // The page that would show it is gone.
                if page != generation {
                    NSApp.activate()
                    NSAlert(error: error).runModal()
                }
            }
            Popup.adding.remove(key)
            setAnkiState(outcome, key: key, settings: settings)
        }
    }

    /// ＋ adds the entry as a note and ↻ updates its note, with a spinner while it runs.
    /// The outcome goes to every button of that note on the page shown when it ends.
    private func write(entry index: Int) {
        guard let content = current, let result = content.result, result.entries.indices.contains(index) else { return }
        let entry = result.entries[index]
        let settings = loadAnkiSettings()
        let key = Mining.noteKey(entry, query: content.query, scan: content.scan, settings: settings)
        // A fast double click, or the same note on another entry or page, must not write twice.
        guard let write = startWrite(key, at: index, states: content.states, adding: &Popup.adding) else { return }
        setAnkiState(.adding, key: key, settings: settings)
        Task {
            let translator = await lookup.currentTranslator()
            let state: AnkiButtonState = await Task.detached {
                do {
                    let id = try Mining.write(write, entry, query: content.query, scan: content.scan, settings: settings, translator: translator)
                    return .added(noteIDs: [id], duplicate: settings.duplicateBehavior)
                } catch {
                    return .error(error.localizedDescription)
                }
            }.value
            Popup.adding.remove(key)
            setAnkiState(state, key: key, settings: settings, showing: .adding)
        }
    }

    /// Sets `state` on every entry of the current page whose note is `key`. With `showing`, only on entries in that state.
    private func setAnkiState(_ state: AnkiButtonState, key: String, settings: AnkiSettings, showing: AnkiButtonState? = nil) {
        guard let shown = current, let result = shown.result, let states = shown.states else { return }
        let keys = result.entries.map { Mining.noteKey($0, query: shown.query, scan: shown.scan, settings: settings) }
        for i in matchingEntries(key, keys: keys, states: states, showing: showing) { setAnkiState(state, entry: i) }
    }

    /// The only way a button changes once the page shows. It swaps that one element, so the scroll position stays.
    private func setAnkiState(_ state: AnkiButtonState, entry index: Int) {
        guard var shown = current, let states = shown.states, states.indices.contains(index),
              states[index] != state else { return }
        shown.states?[index] = state
        current = shown
        // A page still loading has no button to swap.
        if web.isLoading { return load(shown.page) }
        let reload = { [weak self] in
            guard let self, let page = current?.page else { return }
            loadedHTML = nil
            load(page)
        }
        guard let literal = try? JSONEncoder().encode(Renderer.ankiButton(state, entry: index)) else { return reload() }
        loadedHTML = shown.page
        let js = "document.getElementById('anki-\(index)').outerHTML = " + String(decoding: literal, as: UTF8.self)
        web.evaluateJavaScript(js, in: nil, in: .defaultClient) { result in
            if case .failure = result { reload() }
        }
    }

    /// 🔊 plays the entry's audio, from the sources in the Anki settings. With none found it turns into 🔇.
    /// A newer page or a hidden popup drops a clip that is still downloading.
    private func playAudio(entry index: Int) {
        guard let result = current?.result, result.entries.indices.contains(index) else { return }
        let entry = result.entries[index]
        let key = entry.term + "\u{0}" + entry.reading
        wantedAudio = key
        player?.player.stop()
        if let player, player.key == key {
            player.player.currentTime = 0
            player.player.play()
            return
        }
        let page = generation
        let sources = loadAnkiSettings().audioSourcesToTry
        Task {
            let clip = await Task.detached { AudioSource.firstClip(term: entry.term, reading: entry.reading, sources: sources) }.value
            guard page == generation else { return }
            guard let clip, let audio = try? AVAudioPlayer(data: clip.data) else {
                if var shown = current {
                    shown.noAudio.insert(index)
                    current = shown
                    load(shown.page)
                }
                return
            }
            guard wantedAudio == key else { return }
            player?.player.stop()
            player = (key, audio)
            audio.play()
        }
    }

    /// The shadow follows the rounded content, so recompute it once the page draws.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        panel.invalidateShadow()
    }
}
