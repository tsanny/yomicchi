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
    case .added(_, let duplicate) where duplicate != .prevent: write = duplicate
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

@MainActor
func clickThroughWindow(level: NSWindow.Level) -> NSWindow {
    let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    window.ignoresMouseEvents = true
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.level = level
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    return window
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
    private weak var parent: Popup?
    /// The first popup of the chain.
    private var root: Popup { parent?.root ?? self }
    private(set) var takingScreenshot = false
    private let screenshotMenu = ScreenshotMenu()
    private let lookup: Lookup
    private let panel = PopupPanel(contentRect: NSRect(origin: .zero, size: popupSize),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let highlight = clickThroughWindow(level: .popUpMenu)
    private let web: WKWebView
    private var loadedHTML: String?
    /// The last message. The Anki buttons can arrive and reload the page right after it, so a new page shows it again.
    private var toast: (html: String, time: Date)?
    private var current: PopupContent?
    /// Bumped whenever the page changes, so a slow Anki reply for an older page is dropped.
    private var generation = 0
    /// Keys of the notes being written (see Mining.noteKey), for the whole chain. It outlives pages and hide(),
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

    init(lookup: Lookup, parent: Popup? = nil) {
        self.lookup = lookup
        self.parent = parent
        depth = parent.map { $0.depth + 1 } ?? 0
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
        panel.orderFrontRegardless()
        escape?.isActive = true
        if !samePage {
            load(content.html)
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
        toast = nil
        current = nil
        generation += 1
    }

    var frame: NSRect? { panel.isVisible ? panel.frame : nil }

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
        if child == nil { child = Popup(lookup: lookup, parent: self) }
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
            case "/screenshot" where action.navigationType == .linkActivated: addScreenshot(entry: entry)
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

    /// ✓ shows the entry's notes in Anki's browser.
    private func viewNotes(entry index: Int) {
        guard let content = current, let result = content.result, result.entries.indices.contains(index) else { return }
        let entry = result.entries[index]
        let settings = loadAnkiSettings()
        Task {
            do {
                try await Task.detached {
                    try Mining.view(entry, query: content.query, scan: content.scan, settings: settings)
                }.value
            } catch {
                announce(.failure(error))
            }
        }
    }

    /// nil when the user cancels. Meanwhile scans stop and Escape goes to macOS.
    private func takeScreenshot() async throws -> Data? {
        guard !takingScreenshot else { return nil }
        takingScreenshot = true
        escape?.isActive = false
        defer {
            takingScreenshot = false
            escape?.isActive = current != nil
        }
        guard let kind = screenshotMenu.choose() else { return nil }
        let chain = sequence(first: self, next: \.child).prefix { $0.current != nil }
        let windows = chain.flatMap { [$0.highlight, $0.panel] }
        let screen = panel.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        // Unlike hide(), this keeps the pages and their scroll positions.
        windows.forEach { $0.orderOut(nil) }
        defer { windows.forEach { $0.orderFrontRegardless() } }
        return try await kind.take(display: screen ?? CGMainDisplayID())
    }

    /// The camera button. A cancelled capture changes nothing.
    private func addScreenshot(entry index: Int) {
        guard let content = current, let result = content.result, result.entries.indices.contains(index),
              let states = content.states, states.indices.contains(index),
              case .added(let ids, _) = states[index] else { return }
        let entry = result.entries[index]
        let settings = loadAnkiSettings()
        guard !settings.screenshotFields.isEmpty else { return askForScreenshotField() }
        let key = Mining.noteKey(entry, query: content.query, scan: content.scan, settings: settings)
        guard !Popup.adding.contains(key) else { return }
        Task {
            do {
                // The popups are hidden meanwhile, so no other write of this note can start.
                guard let png = try await root.takeScreenshot() else { return }
                let fields = settings.screenshotFields.sorted().joined(separator: ", ")
                save(key, settings: settings, before: states[index], message: "Screenshot saved to \(fields)") {
                    try Mining.attachScreenshot(png, to: ids.first, entry, query: content.query, scan: content.scan,
                                                settings: settings)
                    return states[index]
                }
            } catch {
                announce(.failure(error))
            }
        }
    }

    private func askForScreenshotField() {
        root.hide()
        let alert = NSAlert()
        alert.messageText = "Choose a screenshot field"
        alert.informativeText = "Put {screenshot} in the image field in Anki Settings, then click Save."
        alert.addButton(withTitle: "Anki Settings…")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { AnkiSettingsWindow.show() }
    }

    /// ＋ adds the entry as a note and ↻ updates its note.
    private func write(entry index: Int) {
        guard let content = current, let result = content.result, result.entries.indices.contains(index) else { return }
        let entry = result.entries[index]
        let settings = loadAnkiSettings()
        let key = Mining.noteKey(entry, query: content.query, scan: content.scan, settings: settings)
        // A fast double click, or the same note on another entry or page, must not write twice.
        guard let states = content.states,
              let write = startWrite(key, at: index, states: states, adding: &Popup.adding) else { return }
        let message = Mining.message(write, term: entry.term, deck: settings.deck)
        save(key, settings: settings, before: states[index], message: message) { [lookup] in
            let id = try Mining.write(write, entry, query: content.query, scan: content.scan, settings: settings,
                                      translator: await lookup.currentTranslator())
            return .added(noteIDs: [id], duplicate: settings.duplicateBehavior)
        }
    }

    /// Runs `write` for the note `key`, with a spinner on every button of that note.
    /// A failed write brings the buttons back, so the user can try again.
    private func save(_ key: String, settings: AnkiSettings, before: AnkiButtonState, message: String,
                      write: @escaping @Sendable () async throws -> AnkiButtonState) {
        Popup.adding.insert(key)
        setAnkiState(.adding, key: key, settings: settings)
        Task {
            let outcome = await Task.detached(operation: write).result
            Popup.adding.remove(key)
            setAnkiState((try? outcome.get()) ?? before, key: key, settings: settings, showing: .adding)
            announce(outcome.map { _ in message })
        }
    }

    /// Shows the outcome in the popup. Once the popup is closed, only a failure is worth an alert.
    private func announce(_ outcome: Result<String, any Error>) {
        if current != nil {
            toast = (Renderer.toast(outcome), .now)
            if !web.isLoading { showToast() }
        } else if case .failure(let error) = outcome {
            NSApp.activate()
            NSAlert(error: error).runModal()
        }
    }

    private func showToast() {
        guard let toast, toast.time.timeIntervalSinceNow > -3 else { return }
        web.callAsyncJavaScript("""
        document.querySelector('.toast')?.remove();
        document.body.insertAdjacentHTML('beforeend', html);
        """, arguments: ["html": toast.html], in: nil, in: .defaultClient)
    }

    /// Sets `state` on every entry of the current page whose note is `key`. With `showing`, only on entries in that state.
    private func setAnkiState(_ state: AnkiButtonState, key: String, settings: AnkiSettings, showing: AnkiButtonState? = nil) {
        guard let shown = current, let result = shown.result, let states = shown.states else { return }
        let keys = result.entries.map { Mining.noteKey($0, query: shown.query, scan: shown.scan, settings: settings) }
        for i in matchingEntries(key, keys: keys, states: states, showing: showing) { setAnkiState(state, entry: i) }
    }

    /// The only way a button changes once the page shows. It swaps that one element, so the scroll position stays.
    private func setAnkiState(_ state: AnkiButtonState, entry index: Int) {
        guard var shown = current, shown.states?.indices.contains(index) == true else { return }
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
        showToast()
    }
}
