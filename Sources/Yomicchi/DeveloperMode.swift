import SwiftUI

final class ScanMetrics {
    let started: ProcessUsage
    let sizes: CropSizes
    let overlay: CropOverlay
    var attempt = ScanAttempt.horizontal
    var lines: [OCRLine] = []
    var hit: ScanHit?
    var scan, capture, recognition, query: Duration?
    var popup: (time: Duration, frame: NSRect)?
    var error: Error?
    var ended: ProcessUsage?

    init(started: ProcessUsage, sizes: CropSizes, overlay: CropOverlay) {
        self.started = started
        self.sizes = sizes
        self.overlay = overlay
    }

    var didScan: Bool { scan != nil }

    func outline(_ attempt: ScanAttempt, region: CGRect) async {
        self.attempt = attempt
        await overlay.show(attempt, region: region, for: self)
    }

    func popupShown(at frame: NSRect?) {
        popup = frame.map { (.now - started.taken, $0) }
    }

    var summary: String {
        guard didScan else { return "Not scanned" }
        let phases = [("scan", scan), ("query", query), ("popup", popup?.time)]
        let times = phases.compactMap { name, time in time.map { "\(name) \($0.milliseconds)" } }
        return ([attempt.rawValue.capitalized + (error == nil ? "" : " failed")] + times).joined(separator: " · ")
    }

    var load: String? {
        guard didScan, let ended else { return nil }
        let percent = ended.percent(since: started)
        return ["CPU \(percent.cpu.percentText)", percent.gpu.map { "GPU \($0.percentText)" }, ended.memory.megabytes]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

extension Duration {
    var milliseconds: String {
        formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1)))
    }
}

extension Optional where Wrapped == ScanMetrics {
    func measure<T>(_ phase: ReferenceWritableKeyPath<ScanMetrics, Duration?>,
                    _ work: () async throws -> T) async rethrows -> T {
        guard let metrics = self else { return try await work() }
        let start = ContinuousClock.now
        defer {
            let elapsed = ContinuousClock.now - start
            metrics[keyPath: phase] = (metrics[keyPath: phase] ?? .zero) + elapsed
        }
        do {
            return try await work()
        } catch {
            metrics.error = error
            throw error
        }
    }
}

func readoutFrame(for crop: NSRect, size: NSSize, in screen: NSRect, avoiding popup: NSRect? = nil) -> NSRect {
    var frame = NSRect(origin: NSPoint(x: max(min(crop.minX, screen.maxX - size.width), screen.minX), y: crop.maxY),
                       size: size)
    if frame.maxY > screen.maxY { frame.origin.y = crop.minY - size.height }
    if frame.minY < screen.minY { frame.origin.y = screen.maxY - size.height }
    if let popup, popup.intersects(frame) {
        let left = popup.minX - size.width
        frame.origin.x = left >= screen.minX ? left : popup.maxX
    }
    return frame
}

@MainActor
final class CropOverlay {
    private let window = clickThroughWindow(level: NSWindow.Level(NSWindow.Level.popUpMenu.rawValue - 1))
    private let border = NSView()
    private let characters = CAShapeLayer()
    private let hit = CAShapeLayer()
    private let readout = NSTextField(labelWithString: "")
    private var newestRequest: ScanMetrics?
    private var crop = NSRect.zero

    init() {
        border.wantsLayer = true
        border.layer?.borderWidth = 2
        for layer in [characters, hit] { border.layer?.addSublayer(layer) }
        characters.fillColor = nil
        characters.strokeColor = NSColor.systemGreen.cgColor
        hit.fillColor = NSColor.systemPink.withAlphaComponent(0.3).cgColor
        hit.strokeColor = NSColor.systemPink.cgColor
        readout.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        readout.textColor = .white
        readout.drawsBackground = true
        readout.backgroundColor = NSColor.black.withAlphaComponent(0.8)
        window.contentView?.addSubview(border)
        window.contentView?.addSubview(readout)
    }

    func begin(_ metrics: ScanMetrics, region: CGRect) {
        newestRequest = metrics
        show(.horizontal, region: region, for: metrics)
    }

    func show(_ attempt: ScanAttempt, region: CGRect, for metrics: ScanMetrics) {
        guard newestRequest === metrics, !region.isEmpty else { return }
        crop = cocoaRect(fromCG: region)
        draw([], in: characters)
        draw([], in: hit)
        border.isHidden = false
        border.layer?.borderColor = (attempt == .horizontal ? NSColor.systemOrange : .systemTeal).cgColor
        layout("\(attempt.rawValue.capitalized) \(Int(region.width)) × \(Int(region.height))")
        if !window.isVisible { window.orderFrontRegardless() }
    }

    func finish(_ metrics: ScanMetrics) {
        guard newestRequest === metrics else { return }
        draw(metrics.lines.flatMap(\.charRects), in: characters)
        draw(metrics.hit.map { [$0.line.charRects[$0.index]] } ?? [], in: hit)
        border.isHidden = !metrics.didScan
        let lines = [metrics.summary, metrics.load].compactMap { $0 }
        layout(lines.joined(separator: " \n "), avoiding: metrics.popup?.frame)
    }

    private func draw(_ rects: [CGRect], in layer: CAShapeLayer) {
        let path = CGMutablePath()
        for rect in rects where !rect.isNull {
            path.addRect(cocoaRect(fromCG: rect).offsetBy(dx: -crop.minX, dy: -crop.minY))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.path = path
        CATransaction.commit()
    }

    func hide() {
        guard newestRequest != nil else { return }
        newestRequest = nil
        window.orderOut(nil)
    }

    private func layout(_ text: String, avoiding popup: NSRect? = nil) {
        readout.stringValue = " \(text) "
        readout.sizeToFit()
        let screen = NSScreen.screens.first { $0.frame.intersects(crop) }?.frame ?? crop
        let label = readoutFrame(for: crop, size: readout.frame.size, in: screen, avoiding: popup)
        let frame = crop.union(label)
        window.setFrame(frame, display: false)
        border.frame = crop.offsetBy(dx: -frame.minX, dy: -frame.minY)
        readout.frame = label.offsetBy(dx: -frame.minX, dy: -frame.minY)
        window.display()
    }
}

@MainActor
final class DeveloperMode: ObservableObject {
    let overlay = CropOverlay()
    @Published var latest: ScanMetrics?
    @Published var enabled = UserDefaults.standard.bool(forKey: "developerMode") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "developerMode")
            overlay.hide()
            latest = nil
        }
    }
    @Published var sizes = CropSizes.load(UserDefaults.standard.data(forKey: "ocrCropSizes")) {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(sizes), forKey: "ocrCropSizes") }
    }

    func request(at p: CGPoint) -> ScanMetrics? {
        guard enabled, let id = displayID(at: p) else { return nil }
        let metrics = ScanMetrics(started: .sample(), sizes: sizes, overlay: overlay)
        overlay.begin(metrics, region: ScanAttempt.horizontal.region(at: p, within: CGDisplayBounds(id), sizes: sizes))
        return metrics
    }

    func finish(_ metrics: ScanMetrics) {
        guard enabled else { return }
        metrics.ended = .sample()
        latest = metrics
        overlay.finish(metrics)
    }
}
