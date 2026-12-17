import ScreenCaptureKit
import YomiCore

/// The still captures that the camera button offers. Not the macOS toolbar (`screencapture -U`): it also records
/// video, and it saves to the user's screenshot folder, whatever file it is given.
enum Screenshot: String, CaseIterable {
    case screen = "Capture Entire Screen"
    case window = "Capture Selected Window"
    case portion = "Capture Selected Portion"

    var symbol: String {
        switch self {
        case .screen: "menubar.dock.rectangle"
        case .window: "macwindow"
        case .portion: "rectangle.dashed"
        }
    }

    /// The PNG, or nil when the user pressed Escape. `display` is the one that `.screen` captures, without our windows.
    func take(display: CGDirectDisplayID) async throws -> Data? {
        switch self {
        case .screen: try await pngData(ScreenCapturer().capture(CGDisplayBounds(display), display: display))
        case .window: try interactiveCapture(["-w", "-o"])
        case .portion: try interactiveCapture(["-s"])
        }
    }
}

/// Runs the macOS capture into a private folder. Blocks until the user is done, so call it off the main thread.
private func interactiveCapture(_ mode: [String]) throws -> Data? {
    let files = FileManager.default
    let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: folder) }

    let url = folder.appendingPathComponent("capture.png")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    process.arguments = ["-i"] + mode + ["-t", "png", url.path]
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw AnkiConnectError("macOS could not take the screenshot.") }
    // Escape also exits with 0. The missing file is the only sign of it.
    return files.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
}

/// Grabs screen pixels with our own app left out, so the popup and highlight never reach OCR.
/// `sharingType = .none` does not do this: SCK ignores it on macOS 15 and later.
actor ScreenCapturer {
    private var content: SCShareableContent?

    func invalidate() { content = nil }

    /// `rect` is in CG global points and lies inside display `displayID`.
    func capture(_ rect: CGRect, display displayID: CGDirectDisplayID) async throws -> CGImage {
        do {
            let content = try await shareableContent()
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw SCStreamError(.noDisplayList)
            }
            let ownApp = content.applications.filter { $0.processID == getpid() }
            let filter = SCContentFilter(display: display, excludingApplications: ownApp, exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.sourceRect = rect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
            config.width = Int(rect.width * CGFloat(filter.pointPixelScale))
            config.height = Int(rect.height * CGFloat(filter.pointPixelScale))
            config.showsCursor = false
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            content = nil
            throw error
        }
    }

    /// Cached, but refetched while our app is missing from it: our windows must be listed to be excluded.
    private func shareableContent() async throws -> SCShareableContent {
        if let content, content.applications.contains(where: { $0.processID == getpid() }) { return content }
        let fresh = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        content = fresh
        return fresh
    }
}
