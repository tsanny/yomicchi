import AppKit
import ImageIO

private func fmt(_ r: CGRect) -> String {
    r.isNull ? "-" : "\(Int(r.minX.rounded())),\(Int(r.minY.rounded())) \(Int(r.width.rounded()))x\(Int(r.height.rounded()))"
}

private func printLines(_ lines: [OCRLine]) {
    for line in lines {
        print("  line: \(line.text)")
        print("  chars: " + zip(line.text, line.charRects).map { "\($0)[\(fmt($1))]" }.joined(separator: " "))
    }
}

/// `--ocr <image.png> [x y] [--lookup]`: runs the scan attempts on an image file.
/// Image pixel space stands in for a capture rect at origin 0,0 and scale 1.
private func runOCRCommand(_ args: [String]) async {
    let withLookup = args.contains("--lookup")
    let rest = args.filter { $0 != "--lookup" }
    guard let path = rest.first,
          let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          rest.count == 1 || rest.count == 3
    else {
        print("usage: Yomiscan --ocr <image.png> [x y] [--lookup]")
        exit(2)
    }
    let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    do {
        guard rest.count == 3, let x = Double(rest[1]), let y = Double(rest[2]) else {
            for attempt in scanAttempts {
                let start = ContinuousClock.now
                let lines = try await attempt.recognize(image, bounds)
                print("attempt \(attempt.name): \(lines.count) lines, \(ContinuousClock.now - start)")
                printLines(lines)
            }
            return
        }
        let p = CGPoint(x: x, y: y)
        var start = ContinuousClock.now
        let hit = try await scan(at: p, within: bounds, capture: { image.cropping(to: $0)! }) { attempt, region, lines in
            let found = hitTest(lines, at: p) != nil
            print("attempt \(attempt.name) region \(fmt(region)): \(lines.count) lines, \(found ? "hit" : "no hit"), \(ContinuousClock.now - start)")
            printLines(lines)
            start = ContinuousClock.now
        }
        guard let hit else { return print("no character at \(Int(x)),\(Int(y))") }
        print("hit: \(Array(hit.line.text)[hit.index]) at index \(hit.index) of \"\(hit.line.text)\"")
        print("lookup text: \(hit.lookupText)")
        guard withLookup else { return }
        guard let result = try await Lookup().lookup(hit.lookupText) else { return print("no dictionaries imported") }
        print("matchLength: \(result.matchLength), highlight: \(fmt(hit.highlight(result.matchLength)))")
        for e in result.entries.prefix(5) { print("  \(e.term) [\(e.reading)] from \(e.matchedText) \(e.inflections)") }
    } catch {
        print("error: \(error)")
        exit(1)
    }
}

/// `--selftest`: the pure geometry, checked with preconditions so release builds keep them.
private func selfTest() {
    let capture = CGRect(x: 100, y: 200, width: 800, height: 100)
    precondition(globalRect(CGRect(x: 0.5, y: 0, width: 0.25, height: 0.5), in: capture)
                 == CGRect(x: 500, y: 250, width: 200, height: 50))
    let line = OCRLine(text: "猫だ", charRects: [CGRect(x: 0, y: 0, width: 20, height: 20), CGRect(x: 20, y: 0, width: 20, height: 20)])
    precondition(hitTest([line], at: CGPoint(x: 21, y: 10))?.index == 1)
    precondition(hitTest([line], at: CGPoint(x: -1.5, y: 10))?.index == 0)
    precondition(hitTest([line], at: CGPoint(x: 43, y: 10)) == nil)
    precondition(ScanHit(line: line, index: 0).highlight(5) == CGRect(x: 0, y: 0, width: 40, height: 20))
    let visible = NSRect(x: 0, y: 0, width: 1000, height: 800)
    precondition(popupFrame(below: NSRect(x: 100, y: 500, width: 50, height: 20), in: visible).origin == NSPoint(x: 100, y: 194))
    precondition(popupFrame(below: NSRect(x: 100, y: 100, width: 50, height: 20), in: visible).origin == NSPoint(x: 100, y: 126))
    precondition(popupFrame(below: NSRect(x: 900, y: 500, width: 50, height: 20), in: visible).origin.x == 580)
    print("selftest ok")
}

switch CommandLine.arguments.dropFirst().first {
case "--ocr":
    Task {
        await runOCRCommand(Array(CommandLine.arguments.dropFirst(2)))
        exit(0)
    }
    dispatchMain()
case "--selftest":
    selfTest()
default:
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
