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
    /// The screen at a CG point, or a popup's page at a Cocoa point, whose result opens the popup's child.
    private enum ScanTarget {
        case screen(CGPoint, ScanMetrics?)
        case page(Popup, NSPoint)
    }

    private enum ScanState {
        case idle
        case running(next: ScanTarget?)
    }

    private let popup: Popup
    private let lookup: Lookup
    private let capturer = ScreenCapturer()
    let developer = DeveloperMode()
    private var state = ScanState.idle
    /// The cursor at the last scan, or while the modifier is up. After the press, a scan needs 3 pt of movement from here.
    private var anchor: CGPoint?
    private var askedForAccess = false
    private var wasHeld = false
    /// System uptime when the modifier last went down, and the popup a scan last showed, with when.
    private var pressedAt: TimeInterval = 0
    private var shown: (popup: Popup, at: TimeInterval)?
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
        guard !popup.takingScreenshot else { return }
        let mouse = NSEvent.mouseLocation
        let p = cgPoint(fromCocoa: mouse)
        let pressed = NSEvent.pressedMouseButtons != 0
        // Over a popup, the scan reads its page for a child popup, unless that is off or the chain is full.
        let over = popup.popup(at: mouse)
        if pressed, over == nil { popup.hide() }
        let held = CGEventSource.flagsState(.combinedSessionState).intersection(modifierFlags) == ScanModifier.current.flag
        let justPressed = held && !wasHeld
        wasHeld = held
        if justPressed {
            pressedAt = ProcessInfo.processInfo.systemUptime
                - CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .flagsChanged)
        }
        // A key typed while the modifier is down means it was for typing (Shift for a capital), so drop this press's popup.
        if held, let shown, shown.at > pressedAt, lastKeyDown > pressedAt {
            shown.popup.hide()
            self.shown = nil
        }
        let scannable = over.map { Popup.scanPopups && $0.canOpenChild } ?? true
        if !held || pressed || over != nil { developer.overlay.hide() }
        guard held, !pressed, scannable, let anchor else {
            anchor = p
            return
        }
        // Like Yomitan, pressing the modifier scans at once, unless the user was just typing.
        let scanOnPress = justPressed && lastKeyDown < pressedAt - typingPause
        guard scanOnPress || hypot(p.x - anchor.x, p.y - anchor.y) >= 3 else { return }
        self.anchor = p
        guard over != nil || CGPreflightScreenCaptureAccess() else {
            if !askedForAccess {
                askedForAccess = true
                CGRequestScreenCaptureAccess()
            }
            return
        }
        let target = over.map { ScanTarget.page($0, mouse) } ?? .screen(p, developer.request(at: p))
        switch state {
        case .idle: run(target)
        case .running: state = .running(next: target)
        }
    }

    private func run(_ target: ScanTarget) {
        state = .running(next: nil)
        Task { [pausedApps, popup] in
            let (content, destination, metrics): (PopupContent?, Popup?, ScanMetrics?) = switch target {
            case .screen(let p, let metrics):
                (await content(at: p, pausedApps: pausedApps, metrics: metrics), popup, metrics)
            case .page(let host, let p): (await host.scanPage(at: p), host.childForShowing(), nil)
            }
            // A key typed since the press (Shift for a capital) means the modifier was for typing: show nothing.
            if lastKeyDown <= pressedAt, !popup.takingScreenshot, let destination {
                destination.show(content)
                metrics?.popupShown(at: destination.frame)
                if content != nil { shown = (destination, ProcessInfo.processInfo.systemUptime) }
            }
            if let metrics { developer.finish(metrics) }
            if case .running(let next?) = state { run(next) } else { state = .idle }
        }
    }

    /// Capture, OCR, and lookup, off the main thread. nil hides the popup.
    private nonisolated func content(at p: CGPoint, pausedApps: Set<String>,
                                     metrics: ScanMetrics?) async -> PopupContent? {
        let window = frontWindow(at: p)
        if let id = window?.bundleID, pausedApps.contains(id) { return nil }
        guard let id = displayID(at: p) else { return nil }
        do {
            var captured: CGImage?
            let bounds = CGDisplayBounds(id)
            let hit = try await metrics.measure(\.scan) {
                try await scan(at: p, within: bounds, sizes: metrics?.sizes ?? CropSizes(),
                               capture: { attempt, region in
                    await metrics?.outline(attempt, region: region)
                    let image = try await metrics.measure(\.capture) { try await capturer.capture(region, display: id) }
                    captured = image
                    return image
                }, recognize: { attempt, image, region in
                    let lines = try await metrics.measure(\.recognition) {
                        try await attempt.recognize(image, region, within: bounds)
                    }
                    metrics?.lines = lines
                    return lines
                })
            }
            metrics?.hit = hit
            guard let hit else { return nil }
            let result = try await metrics.measure(\.query) { try await lookup.lookup(hit.lookupText) }
            guard let result else {
                return PopupContent(html: Renderer.html(message: noDictionaryMessage), anchor: hit.highlight(1))
            }
            guard result.matchLength > 0 else { return nil }
            let context = ScanContext(line: hit.line.text, index: hit.index, image: captured,
                                      documentTitle: window?.documentTitle ?? "")
            return PopupContent(html: Renderer.html(result), anchor: hit.highlight(result.matchLength),
                                result: result, query: hit.lookupText, scan: context)
        } catch {
            NSLog("Yomicchi: scan failed: %@", "\(error)" as NSString)
            return nil
        }
    }
}

func displayID(at p: CGPoint) -> CGDirectDisplayID? {
    var display = CGDirectDisplayID(), count: UInt32 = 0
    guard CGGetDisplaysWithPoint(p, 1, &display, &count) == .success, count == 1 else { return nil }
    return display
}
