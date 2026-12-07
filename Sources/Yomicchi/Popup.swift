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

/// A borderless panel refuses key status by default. Key status lets the user select and copy text.
private final class PopupPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The lookup popup and the highlight over the matched text.
@MainActor
final class Popup: NSObject, WKNavigationDelegate {
    private let lookup: Lookup
    private let panel = PopupPanel(contentRect: NSRect(origin: .zero, size: popupSize),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let highlight = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    private let web: WKWebView
    private var loadedHTML: String?
    private var current: PopupContent?
    /// Bumped whenever the page changes, so a slow Anki reply for an older page is dropped.
    private var generation = 0
    /// Escape closes the popup, the same as a click outside it.
    private lazy var escape = EscapeKey { [weak self] in self?.hide() }
    /// The last clip, kept so 🔊 can replay it without a download.
    private var player: (key: String, player: AVAudioPlayer)?
    /// The word asked for last, so an older download does not play over it.
    private var wantedAudio = ""

    /// "Play Audio Automatically" in the menu. Off by default, as in Yomitan.
    static var autoPlay: Bool {
        get { UserDefaults.standard.bool(forKey: "autoPlayAudio") }
        set { UserDefaults.standard.set(newValue, forKey: "autoPlayAudio") }
    }

    init(lookup: Lookup) {
        self.lookup = lookup
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        web = WKWebView(frame: NSRect(origin: .zero, size: popupSize), configuration: config)
        super.init()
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
        current = content
        let anchor = cocoaRect(fromCG: content.anchor)
        highlight.setFrame(anchor.insetBy(dx: -2, dy: -2), display: true)
        highlight.orderFrontRegardless()
        let center = NSPoint(x: anchor.midX, y: anchor.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.screens[0]
        panel.setFrame(popupFrame(below: anchor, in: screen.visibleFrame), display: false)
        load(content.page)
        panel.orderFrontRegardless()
        escape.isActive = true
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
            shown.states = states
            current = shown
            load(shown.page)
        }
    }

    func hide() {
        escape.isActive = false
        player?.player.stop()
        panel.orderOut(nil)
        highlight.orderOut(nil)
        loadedHTML = nil
        current = nil
        generation += 1
    }

    func contains(_ cocoaPoint: NSPoint) -> Bool { panel.isVisible && panel.frame.contains(cocoaPoint) }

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
            if let entry = items.first(where: { $0.name == "entry" })?.value.flatMap(Int.init) { anki(url.path, entry: entry) }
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
                    let states = await Task.detached { Mining.states(result, query: q, scan: nil, settings: settings) }.value
                    content = PopupContent(html: Renderer.html(result, anki: states), anchor: .null, result: result, query: q, states: states)
                } else {
                    content = PopupContent(html: Renderer.html(message: noDictionaryMessage), anchor: .null)
                }
            } catch {
                content = PopupContent(html: Renderer.html(message: "Lookup failed: \(error.localizedDescription)"), anchor: .null)
            }
            current = content
            generation += 1
            load(content.html)
            if Popup.autoPlay { playAudio(entry: 0) }
        }
    }

    /// ＋ adds the entry as a note, with a spinner while it runs. ✓ shows its notes in Anki's browser.
    /// The button then shows the outcome.
    private func anki(_ action: String, entry index: Int) {
        guard let content = current, let result = content.result, result.entries.indices.contains(index) else { return }
        if action != "/view" {
            // A fast double click can send a second ＋ before the spinner replaces it.
            guard let states = content.states, states.indices.contains(index), states[index] == .add else { return }
            setAnkiState(.adding, entry: index)
        }
        let entry = result.entries[index]
        let page = generation
        let settings = loadAnkiSettings()
        Task {
            let translator = await lookup.currentTranslator()
            let state: AnkiButtonState? = await Task.detached {
                do {
                    if action == "/view" {
                        try Mining.view(entry, query: content.query, scan: content.scan, settings: settings)
                        return nil
                    }
                    let id = try Mining.add(entry, query: content.query, scan: content.scan, settings: settings, translator: translator)
                    return .added(noteIDs: [id])
                } catch {
                    return .error(error.localizedDescription)
                }
            }.value
            guard let state, page == generation else { return }
            setAnkiState(state, entry: index)
        }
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
    }
}
