import AppKit
import YomiCore

/// The key held while moving the mouse to scan. Stored in UserDefaults.
enum ScanModifier: String, CaseIterable {
    case shift, option, control, command

    var flag: CGEventFlags {
        switch self {
        case .shift: .maskShift
        case .option: .maskAlternate
        case .control: .maskControl
        case .command: .maskCommand
        }
    }

    static var current: ScanModifier {
        get { UserDefaults.standard.string(forKey: "scanModifier").flatMap(ScanModifier.init) ?? .shift }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "scanModifier") }
    }
}

private let modifierFlags: CGEventFlags = [.maskShift, .maskAlternate, .maskControl, .maskCommand]

/// A key typed this recently before the scan key goes down means the user is typing, so the press does not scan.
private let typingPause: TimeInterval = 1

/// System uptime of the last key press in any app. Needs no permission and does not say which key.
private var lastKeyDown: TimeInterval {
    ProcessInfo.processInfo.systemUptime - CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
}

/// Polls the modifier and the mouse at 60 Hz, so no Accessibility or Input Monitoring permission is needed.
/// Runs one scan at a time. A point that arrives during a scan replaces the queued one.
@MainActor
final class Scanner {
    private enum ScanState {
        case idle
        case running(next: CGPoint?)
    }

    private let popup: Popup
    private let lookup: Lookup
    private let capturer = ScreenCapturer()
    private var state = ScanState.idle
    /// The cursor at the last scan, or while the modifier is up. After the press, a scan needs 3 pt of movement from here.
    private var anchor: CGPoint?
    private var askedForAccess = false
    private var wasHeld = false
    /// System uptime when the modifier last went down, and when a scan last showed the popup.
    private var pressedAt: TimeInterval = 0
    private var shownAt: TimeInterval = 0
    /// Bundle IDs of apps whose windows do not scan (browsers with Yomitan).
    var pausedApps: Set<String> = []

    init(popup: Popup, lookup: Lookup) {
        self.popup = popup
        self.lookup = lookup
    }

    func start() {
        RunLoop.main.add(Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }, forMode: .common)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [capturer] _ in
            Task { await capturer.invalidate() }
        }
    }

    private func tick() {
        let mouse = NSEvent.mouseLocation
        let p = cgPoint(fromCocoa: mouse)
        let pressed = NSEvent.pressedMouseButtons != 0
        if pressed, !popup.contains(mouse) { popup.hide() }
        let held = CGEventSource.flagsState(.combinedSessionState).intersection(modifierFlags) == ScanModifier.current.flag
        let justPressed = held && !wasHeld
        wasHeld = held
        if justPressed {
            pressedAt = ProcessInfo.processInfo.systemUptime
                - CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .flagsChanged)
        }
        // A key typed while the modifier is down means it was for typing (Shift for a capital), so drop this press's popup.
        if held, shownAt > pressedAt, lastKeyDown > pressedAt {
            popup.hide()
            shownAt = 0
        }
        guard held, !pressed, !popup.contains(mouse), let anchor else {
            anchor = p
            return
        }
        // Like Yomitan, pressing the modifier scans at once, unless the user was just typing.
        let scanOnPress = justPressed && lastKeyDown < pressedAt - typingPause
        guard scanOnPress || hypot(p.x - anchor.x, p.y - anchor.y) >= 3 else { return }
        self.anchor = p
        guard CGPreflightScreenCaptureAccess() else {
            if !askedForAccess {
                askedForAccess = true
                CGRequestScreenCaptureAccess()
            }
            return
        }
        switch state {
        case .idle: run(p)
        case .running: state = .running(next: p)
        }
    }

    private func run(_ p: CGPoint) {
        state = .running(next: nil)
        Task { [pausedApps] in
            let content = await content(at: p, pausedApps: pausedApps)
            // A key typed since the press (Shift for a capital) means the modifier was for typing: show nothing.
            if lastKeyDown <= pressedAt {
                popup.show(content)
                if content != nil { shownAt = ProcessInfo.processInfo.systemUptime }
            }
            if case .running(let next?) = state { run(next) } else { state = .idle }
        }
    }

    /// Capture, OCR, and lookup, off the main thread. nil hides the popup.
    private nonisolated func content(at p: CGPoint, pausedApps: Set<String>) async -> PopupContent? {
        let window = frontWindow(at: p)
        if let id = window?.bundleID, pausedApps.contains(id) { return nil }
        var display = CGDirectDisplayID(), count: UInt32 = 0
        guard CGGetDisplaysWithPoint(p, 1, &display, &count) == .success, count == 1 else { return nil }
        let id = display
        do {
            var captured: CGImage?
            guard let hit = try await scan(at: p, within: CGDisplayBounds(id), capture: {
                let image = try await capturer.capture($0, display: id)
                captured = image
                return image
            }) else { return nil }
            guard let result = try await lookup.lookup(hit.lookupText) else {
                return PopupContent(html: Renderer.html(message: noDictionaryMessage), anchor: hit.highlight(1))
            }
            guard result.matchLength > 0 else { return nil }
            let scan = ScanContext(line: hit.line.text, index: hit.index, image: captured, documentTitle: window?.documentTitle ?? "")
            return PopupContent(html: Renderer.html(result), anchor: hit.highlight(result.matchLength),
                                result: result, query: hit.lookupText, scan: scan)
        } catch {
            NSLog("Yomicchi: scan failed: %@", "\(error)" as NSString)
            return nil
        }
    }
}
