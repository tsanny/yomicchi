import ScreenCaptureKit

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
