import AppKit

/// The still captures that the camera button offers. Not the macOS toolbar (`screencapture -U`): it also records
/// video, and it saves to the user's screenshot folder, whatever file it is given.
enum Screenshot: String, CaseIterable {
    case screen = "Capture Entire Screen"
    case window = "Capture Selected Window"
    case portion = "Capture Selected Portion"

    /// The PNG, or nil when the user pressed Escape. `display` is the one that `.screen` captures, without our windows.
    func take(display: CGDirectDisplayID) async throws -> Data? {
        switch self {
        case .screen: try await pngData(ScreenCapturer().capture(CGDisplayBounds(display), display: display))
        case .window: try interactiveCapture(["-w", "-o"])
        case .portion: try interactiveCapture(["-s"])
        }
    }
}

/// Blocks until the user is done.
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
    guard process.terminationStatus == 0 else {
        throw CocoaError(.fileWriteUnknown,
                         userInfo: [NSLocalizedDescriptionKey: "macOS could not take the screenshot."])
    }
    // Escape also exits with 0. The missing file is the only sign of it.
    return files.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
}

func pngData(_ image: CGImage) throws -> Data {
    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return png
}

/// Keep a reference while the menu is open: its items hold their target weakly.
@MainActor
final class ScreenshotMenu: NSObject {
    private var choice: Screenshot?

    /// Blocks while the menu is open. nil when the user closes it.
    func choose() -> Screenshot? {
        let menu = NSMenu()
        for kind in Screenshot.allCases {
            let item = menu.addItem(withTitle: kind.rawValue, action: #selector(pick), keyEquivalent: "")
            item.target = self
            item.representedObject = kind
        }
        choice = nil
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        return choice
    }

    @objc private func pick(_ item: NSMenuItem) { choice = item.representedObject as? Screenshot }
}
