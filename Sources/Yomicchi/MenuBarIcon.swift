import AppKit

/// よ inside four corner marks, like a screenshot frame. A template image, so macOS tints it for the menu bar.
func menuBarIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
        let box = rect.insetBy(dx: 1, dy: 1)
        let arm: CGFloat = 5
        let corners = [
            (NSPoint(x: box.minX, y: box.minY), CGFloat(1), CGFloat(1)),
            (NSPoint(x: box.maxX, y: box.minY), -1, 1),
            (NSPoint(x: box.minX, y: box.maxY), 1, -1),
            (NSPoint(x: box.maxX, y: box.maxY), -1, -1),
        ]
        let marks = NSBezierPath()
        marks.lineWidth = 1.5
        marks.lineCapStyle = .round
        for (corner, dx, dy) in corners {
            marks.move(to: NSPoint(x: corner.x, y: corner.y + dy * arm))
            marks.appendArc(from: corner, to: NSPoint(x: corner.x + dx * arm, y: corner.y), radius: 2.5)
            marks.line(to: NSPoint(x: corner.x + dx * arm, y: corner.y))
        }
        NSColor.black.setStroke()
        marks.stroke()

        let glyph = NSAttributedString(string: "よ", attributes: [
            .font: NSFont(name: "HiraginoSans-W6", size: 11) ?? NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.black,
        ])
        // Center the ink, not the line box, so the glyph sits in the middle of the marks.
        let ink = glyph.boundingRect(with: .zero, options: [.usesDeviceMetrics])
        glyph.draw(with: NSRect(x: rect.midX - ink.midX, y: rect.midY - ink.midY, width: 0, height: 0), options: [.usesDeviceMetrics])
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "Yomicchi"
    return image
}
