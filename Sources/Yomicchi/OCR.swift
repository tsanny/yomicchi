import CoreGraphics
import Vision

/// One recognized line in CG global coordinates, with one rect per Character of `text`.
struct OCRLine {
    let text: String
    let charRects: [CGRect]
}

struct CropSizes: Codable, Equatable {
    static let range: ClosedRange<CGFloat> = 40...1600
    var horizontal = CGSize(width: 800, height: 100)
    var vertical = CGSize(width: 240, height: 700)

    static func load(_ data: Data?) -> Self {
        guard let data, let value = try? JSONDecoder().decode(Self.self, from: data),
              [value.horizontal, value.vertical].allSatisfy({ range.contains($0.width) && range.contains($0.height) })
        else { return Self() }
        return value
    }
}

enum ScanAttempt: String, CaseIterable {
    case horizontal, vertical

    /// Reads `image`, the pixels of `region` on the display (or image) `bounds`.
    /// With `p`, the vertical pass reads only the column at `p`.
    func recognize(_ image: CGImage, _ region: CGRect, at p: CGPoint? = nil,
                   within bounds: CGRect) async throws -> [OCRLine] {
        let lines = switch self {
        case .horizontal: try await recognizeHorizontal(image, region)
        case .vertical: try await recognizeVertical(image, region, at: p)
        }
        return lines.map { whole($0, in: region, within: bounds) }
    }

    /// `line` without the characters at its ends that an edge of `region` may cut, which the OCR misreads.
    /// The edges of `bounds` cut nothing. The sides along the line do not count: large text that fits can touch them.
    func whole(_ line: OCRLine, in region: CGRect, within bounds: CGRect) -> OCRLine {
        let kept = zip(line.text, line.charRects).filter { _, box in
            // Vision's box of a cut character can end 3.3 pt inside the edge.
            let box = box.insetBy(dx: -4, dy: -4).intersection(bounds)
            return self == .horizontal ? box.minX >= region.minX && box.maxX <= region.maxX
                                       : box.minY >= region.minY && box.maxY <= region.maxY
        }
        return OCRLine(text: String(kept.map(\.0)), charRects: kept.map(\.1))
    }

    /// `region` grown to 4 characters across the lines, within `area`, when a character of `lines` is more than half
    /// as large. Such text reads badly, and large vertical text even reads as junk horizontal text. nil when it fits.
    func grown(_ region: CGRect, for lines: [OCRLine], within area: CGRect) -> CGRect? {
        let across = { (r: CGRect) in self == .horizontal ? r.height : r.width }
        let size = lines.flatMap(\.charRects).map(across).max() ?? 0
        guard 2 * size > across(region) else { return nil }
        let grow = (4 * size - across(region)) / 2
        let grown = region.insetBy(dx: self == .horizontal ? 0 : -grow, dy: self == .horizontal ? -grow : 0)
            .intersection(area).integral
        return grown == region ? nil : grown
    }

    /// What one scan captures: the areas of both passes, so the vertical pass needs no second capture.
    static func captureArea(at p: CGPoint, within bounds: CGRect, sizes: CropSizes = CropSizes()) -> CGRect {
        allCases.map { $0.region(at: p, within: bounds, sizes: sizes) }.reduce(.null) { $0.union($1) }
    }

    func region(at p: CGPoint, within bounds: CGRect, sizes: CropSizes = CropSizes()) -> CGRect {
        let (size, pointer) = switch self {
        case .horizontal: (sizes.horizontal, CGPoint(x: 250.0 / 800, y: 0.5))
        case .vertical: (sizes.vertical, CGPoint(x: 0.5, y: 150.0 / 700))
        }
        let origin = CGPoint(x: p.x - (size.width * pointer.x).rounded(),
                             y: p.y - (size.height * pointer.y).rounded())
        return CGRect(origin: origin, size: size).intersection(bounds).integral
    }
}

// Scanner geometry is CG global: points, origin at the top-left of the primary display, y down.
// These functions are the only conversions in or out of it.

/// Maps a Vision normalized box (origin bottom-left) into capture rect `r`.
func globalRect(_ b: CGRect, in r: CGRect) -> CGRect {
    CGRect(x: r.minX + b.minX * r.width, y: r.minY + (1 - b.maxY) * r.height,
           width: b.width * r.width, height: b.height * r.height)
}

private var primaryHeight: CGFloat { CGDisplayBounds(CGMainDisplayID()).height }

/// A Cocoa screen point (origin bottom-left), such as `NSEvent.mouseLocation`.
func cgPoint(fromCocoa p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: primaryHeight - p.y) }

/// A Cocoa window frame for a CG global rect.
func cocoaRect(fromCG r: CGRect) -> CGRect { CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height) }

/// A CG global rect for a Cocoa screen rect. The flip is its own inverse.
func cgRect(fromCocoa r: CGRect) -> CGRect { cocoaRect(fromCG: r) }

extension CGImage {
    /// The pixels of `part`, where this image shows `area`.
    func cropping(to part: CGRect, of area: CGRect) -> CGImage? {
        let scale = CGFloat(width) / area.width
        return cropping(to: part.offsetBy(dx: -area.minX, dy: -area.minY)
            .applying(CGAffineTransform(scaleX: scale, y: scale)))
    }
}

/// A character Vision gives no box for gets `.null`, so indices stay aligned with `text`.
private func ocrLine(_ text: String, in r: CGRect, box: (Range<String.Index>) -> CGRect?) -> OCRLine {
    OCRLine(text: text, charRects: text.indices.map { i in
        box(i..<text.index(after: i)).map { globalRect($0, in: r) } ?? .null
    })
}

/// Horizontal Japanese. `.fast` returns nothing for Japanese, and vertical text returns nothing here.
/// Do not crop to one line to save time: a row across vertical columns then reads as junk.
func recognizeHorizontal(_ image: CGImage, _ r: CGRect) async throws -> [OCRLine] {
    let req = VNRecognizeTextRequest()
    req.recognitionLevel = .accurate
    req.recognitionLanguages = ["ja-JP"]
    req.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: image).perform([req])
    return (req.results ?? []).compactMap { obs in
        obs.topCandidates(1).first.map { c in ocrLine(c.string, in: r) { try? c.boundingBox(for: $0)?.boundingBox } }
    }
}

/// Vertical Japanese columns. It also reads horizontal text, so it runs only when the horizontal pass reads none.
func recognizeVertical(_ image: CGImage, _ r: CGRect, at p: CGPoint?) async throws -> [OCRLine] {
    let column = p.map { columnArea(at: $0, in: image, r) } ?? r
    guard let image = image.cropping(to: column, of: r) else { return [] }
    var req = RecognizeTextRequest()
    req.recognitionLanguages = [Locale.Language(identifier: "ja-JP")]
    req.usesLanguageCorrection = false
    return try await req.perform(on: image).compactMap { obs in
        obs.topCandidates(1).first.map { c in
            ocrLine(c.string, in: column) { c.boundingBox(for: $0)?.boundingBox.cgRect }
        }
    }
}

/// The part of `r` with the column at `p`, or all of `r` when the detector finds none there.
/// Reading takes time for every column, and the detector takes about 10 ms for all of them.
private func columnArea(at p: CGPoint, in image: CGImage, _ r: CGRect) -> CGRect {
    let req = VNDetectTextRectanglesRequest()
    // The detector finds only horizontal text, so it gets the image turned. The top of a box is then its right side.
    try? VNImageRequestHandler(cgImage: image, orientation: .right).perform([req])
    let column = (req.results ?? []).map(\.boundingBox)
        .map { globalRect(CGRect(x: 1 - $0.maxY, y: 0, width: $0.height, height: 1), in: r) }
        .filter { $0.contains(p) }.reduce(CGRect.null) { $0.union($1) }
    guard !column.isNull else { return r }
    return column.insetBy(dx: -column.width / 4, dy: 0).integral.intersection(r)
}

/// The first recognition loads the model (about 860 ms), so run one at launch. A blank image is enough.
func warmUpOCR() async {
    let size = CGRect(x: 0, y: 0, width: 64, height: 32)
    let ctx = CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    ctx?.setFillColor(gray: 1, alpha: 1)
    ctx?.fill(size)
    guard let image = ctx?.makeImage() else { return }
    for attempt in ScanAttempt.allCases { _ = try? await attempt.recognize(image, size, at: .zero, within: size) }
}

/// The character under the cursor, in its line.
struct ScanHit {
    let line: OCRLine
    let index: Int

    /// The line from the hit character to its end. The translator caps it at 16.
    var lookupText: String { String(line.text.dropFirst(index)) }

    func highlight(_ length: Int) -> CGRect {
        line.charRects[index..<min(index + length, line.charRects.count)].reduce(.null) { $0.union($1) }
    }
}

/// The character whose rect, inflated by 2 pt, contains `p`. The nearest center wins when several do.
func hitTest(_ lines: [OCRLine], at p: CGPoint) -> ScanHit? {
    var best: (hit: ScanHit, distance: CGFloat)?
    for line in lines {
        for (i, r) in line.charRects.enumerated() where r.insetBy(dx: -2, dy: -2).contains(p) {
            let d = hypot(r.midX - p.x, r.midY - p.y)
            if d < best?.distance ?? .infinity { best = (ScanHit(line: line, index: i), d) }
        }
    }
    return best?.hit
}

/// Stops at the first attempt that reads any text, hit or not.
/// Horizontal text with no hit means the pointer is in a gap, and the vertical pass would find nothing there.
/// `bounds` is the display (or image) that holds `p`. `capture` returns the pixels of a CG global rect.
/// The passes do not run at the same time: that made horizontal text 14 to 22% slower.
/// Large text gets one more read of each pass, in a grown area but from the same capture.
// ponytail: a horizontal caption next to vertical text (manga) hides the vertical text. Fall through when no line is near `p` if that bites.
func scan(at p: CGPoint, within bounds: CGRect, sizes: CropSizes = CropSizes(),
          capture: (CGRect) async throws -> CGImage,
          recognize: (ScanAttempt, CGImage, CGRect) async throws -> [OCRLine]) async throws -> ScanHit? {
    let area = ScanAttempt.captureArea(at: p, within: bounds, sizes: sizes)
    let captured = try await capture(area)
    for attempt in ScanAttempt.allCases {
        let region = attempt.region(at: p, within: bounds, sizes: sizes)
        guard let image = captured.cropping(to: region, of: area) else { continue }
        var lines = try await recognize(attempt, image, region)
        if let grown = attempt.grown(region, for: lines, within: area),
           let image = captured.cropping(to: grown, of: area) {
            lines = try await recognize(attempt, image, grown)
            // Large text with nothing at `p` is junk from text in the other direction.
            if hitTest(lines, at: p) == nil { continue }
        }
        if !lines.isEmpty { return hitTest(lines, at: p) }
    }
    return nil
}
