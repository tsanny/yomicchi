import AppKit
import ImageIO
import YomiCore

private func fmt(_ r: CGRect) -> String {
    r.isNull ? "-" : "\(Int(r.minX.rounded())),\(Int(r.minY.rounded())) \(Int(r.width.rounded()))x\(Int(r.height.rounded()))"
}

private func printLines(_ lines: [OCRLine]) {
    for line in lines {
        print("  line: \(line.text)")
        print("  chars: " + zip(line.text, line.charRects).map { "\($0)[\(fmt($1))]" }.joined(separator: " "))
    }
}

private func describe(_ states: [AnkiButtonState]?) -> String {
    guard let states else { return "no buttons (Anki not set up or not reachable)" }
    return states.map { state in
        switch state {
        case .add: "＋"
        case .adding: "…"
        case .added(_, .prevent): "✓"
        case .added(_, .new): "✓＋"
        case .added(_, .overwrite): "✓↻"
        case .error(let message): "error(\(message))"
        }
    }.joined(separator: " ")
}

/// `--ocr <image.png> [x y] [--lookup [--anki-states | --anki-add [--anki-view] [--title T] [--popup-html out.html]]] [--anki-settings anki.json]`:
/// runs the scan attempts on an image file. Image pixel space stands in for a capture rect at origin 0,0 and scale 1.
/// `--anki-states` only prints the button states (read-only). `--anki-add` adds the top entry the way the popup's ＋ does, with the hit's crop as the screenshot.
/// `--anki-view` then opens it the way ✓ does.
/// `--anki-screenshot` adds the image file to the note the way the camera does.
private func runOCRCommand(_ args: [String]) async {
    var flags = Set<String>(), values: [String: String] = [:], rest: [String] = []
    var it = args.makeIterator()
    while let arg = it.next() {
        if ["--title", "--anki-settings", "--popup-html"].contains(arg) {
            values[arg] = it.next() ?? ""
        } else if arg.hasPrefix("--") {
            flags.insert(arg)
        } else {
            rest.append(arg)
        }
    }
    let withLookup = flags.contains("--lookup")
    guard let path = rest.first,
          let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          rest.count == 1 || rest.count == 3
    else {
        print("usage: Yomicchi --ocr <image.png> [x y] [--lookup [--anki-states | --anki-add [--anki-view] [--title T] [--popup-html out.html]]] [--anki-settings anki.json]")
        exit(2)
    }
    let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    do {
        guard rest.count == 3, let x = Double(rest[1]), let y = Double(rest[2]) else {
            for attempt in ScanAttempt.allCases {
                let start = ContinuousClock.now
                let lines = try await attempt.recognize(image, bounds, within: bounds)
                print("attempt \(attempt.rawValue): \(lines.count) lines, \(ContinuousClock.now - start)")
                printLines(lines)
            }
            return
        }
        let p = CGPoint(x: x, y: y)
        var captured: CGImage?
        let hit = try await scan(at: p, within: bounds,
                                 capture: { image.cropping(to: $0)! }) { attempt, image, region in
            captured = image
            let start = ContinuousClock.now
            let lines = try await attempt.recognize(image, region, at: p, within: bounds)
            let found = hitTest(lines, at: p) != nil
            let detail = "\(lines.count) lines, \(found ? "hit" : "no hit"), \(ContinuousClock.now - start)"
            print("attempt \(attempt.rawValue) region \(fmt(region)): \(detail)")
            printLines(lines)
            return lines
        }
        guard let hit else { return print("no character at \(Int(x)),\(Int(y))") }
        print("hit: \(Array(hit.line.text)[hit.index]) at index \(hit.index) of \"\(hit.line.text)\"")
        print("lookup text: \(hit.lookupText)")
        guard withLookup else { return }
        let lookup = Lookup()
        guard let result = try await lookup.lookup(hit.lookupText) else { return print("no dictionaries imported") }
        print("matchLength: \(result.matchLength), highlight: \(fmt(hit.highlight(result.matchLength)))")
        for e in result.entries.prefix(5) { print("  \(e.term) [\(e.reading)] from \(e.matchedText) \(e.inflections)") }
        guard flags.contains("--anki-add") || flags.contains("--anki-states"), let entry = result.entries.first else { return }
        let settings = try AnkiSettings.load(from: ankiSettingsURL)
        guard settings.isConfigured else { return print("anki: not set up in \(ankiSettingsURL.path)") }
        let scanContext = ScanContext(line: hit.line.text, index: hit.index, image: captured, documentTitle: values["--title"] ?? "")
        print("anki: \(settings.server), deck \(settings.deck), note type \(settings.model)")
        let before = Mining.states(result, query: hit.lookupText, scan: scanContext, settings: settings)
        print("anki buttons before: \(describe(before))")
        guard flags.contains("--anki-add") else { return }
        do {
            // Like the popup's button. ✓ alone offers no write, so try a plain ＋ to show that Anki refuses the duplicate.
            let translator = await lookup.currentTranslator()
            var running: Set<String> = []
            let write = startWrite("", at: 0, states: before, adding: &running) ?? .prevent
            let id = try Mining.write(write, entry, query: hit.lookupText, scan: scanContext, settings: settings, translator: translator)
            print("anki: \(write == .overwrite ? "overwrote" : "added") note \(id) for \(entry.term)")
        } catch {
            print("anki: add failed: \(error.localizedDescription)")
        }
        if flags.contains("--anki-view") {
            do {
                try Mining.view(entry, query: hit.lookupText, scan: scanContext, settings: settings)
                print("anki: opened \(entry.term) in the browser")
            } catch {
                print("anki: view failed: \(error.localizedDescription)")
            }
        }
        if flags.contains("--anki-screenshot") {
            do {
                let png = try Data(contentsOf: URL(fileURLWithPath: path))
                try Mining.attachScreenshot(png, to: nil, entry, query: hit.lookupText, scan: scanContext,
                                            settings: settings)
                print("anki: added a screenshot to \(entry.term)")
            } catch {
                print("anki: screenshot failed: \(error.localizedDescription)")
            }
        }
        let after = Mining.states(result, query: hit.lookupText, scan: scanContext, settings: settings)
        print("anki buttons after: \(describe(after))")
        if let out = values["--popup-html"] {
            try Renderer.html(result, anki: after).write(toFile: out, atomically: true, encoding: .utf8)
            print("popup page: \(out)")
        }
    } catch {
        print("error: \(error)")
        exit(1)
    }
}

/// The update decision, the install kind, and Yomitan detection in a fake Application Support folder.
private func selfTestUpdateAndBrowsers() {
    let v = { (text: String) in Version(text)! }
    precondition(v("v0.1.2") > v("0.1.1") && v("v0.2.0") > v("0.1.9") && v("v1.0.0") > v("0.9.9") && v("v0.1.10") > v("0.1.9"))
    precondition(v("v0.1.1") == v("0.1.1") && v("0.1.1-4-g918b170") == v("0.1.1"))
    precondition(Version("0.0.0-dev") == nil && Version("dev") == nil && Version("0.1") == nil)
    precondition(UpdateDecision(current: "0.1.1", latest: v("v0.1.2")) == .available(v("0.1.2")))
    precondition(UpdateDecision(current: "0.1.1", latest: v("v0.2.0")) == .available(v("0.2.0")))
    precondition(UpdateDecision(current: "0.1.1", latest: v("v1.0.0")) == .available(v("1.0.0")))
    precondition(UpdateDecision(current: "0.1.1", latest: v("v0.1.1")) == .upToDate)
    precondition(UpdateDecision(current: "0.1.1-4-g918b170", latest: v("v0.1.1")) == .upToDate)
    precondition(UpdateDecision(current: "0.1.1-4-g918b170", latest: v("v0.1.2")) == .available(v("0.1.2")))
    precondition(UpdateDecision(current: "0.1.2", latest: v("v0.1.1")) == .upToDate)
    precondition(UpdateDecision(current: "0.0.0-dev", latest: v("v0.1.1")) == .devBuild)
    let wheel = "lib/python3.12/site-packages/yomicchi/Yomicchi.app"
    precondition(Install(appPath: "/Applications/Yomicchi.app") == .diskImage)
    precondition(Install(appPath: "/Users/a/.local/pipx/venvs/yomicchi/" + wheel) == .pipx)
    precondition(Install(appPath: "/Users/a/.local/share/uv/tools/yomicchi/" + wheel) == .uv)

    let fm = FileManager.default
    let support = fm.temporaryDirectory.appendingPathComponent("yomicchi-selftest-\(getpid())")
    defer { try? fm.removeItem(at: support) }
    for dir in ["Google/Chrome/Profile 2/Extensions/likgccmbimhjbgkjambclfkhldnlhbnn/25.1_0",
                "com.operasoftware.Opera/Extensions/likgccmbimhjbgkjambclfkhldnlhbnn",
                "Microsoft Edge/Default/Extensions/aaaabbbbccccddddeeeeffffgggghhhh",
                "zen/Profiles/x.Default (release)/extensions",
                "Firefox/Profiles/abc.default-release/extensions"] {
        try! fm.createDirectory(at: support.appendingPathComponent(dir), withIntermediateDirectories: true)
    }
    fm.createFile(atPath: support.appendingPathComponent("Firefox/Profiles/abc.default-release/extensions/{6b733b82-9261-47ee-a595-2dda294a4d08}.xpi").path, contents: Data())
    precondition(Browser.withYomitan(in: support).map(\.name) == ["Chrome", "Opera", "Firefox"])
}

/// The reopen case: ＋ on page A, then page B shows the same note (k1) while the add runs, then the add ends.
private func selfTestAnkiAdds() {
    var adding: Set<String> = ["k3"] // another add still running
    precondition(startWrite("k1", at: 0, states: [.add], adding: &adding) == .prevent, "＋ did not start an add")
    // Page B: canAddNotes still says ＋ for k1.
    let keys = ["k0", "k1", "k1", "k3"]
    let states = markAdding([.add, .add, .add, .add], keys: keys, adding: adding)
    precondition(states == [.add, .adding, .adding, .adding], "page B does not show the running adds: \(states)")
    precondition(nil == startWrite("k1", at: 1, states: states.map { _ in .add }, adding: &adding), "a second add of k1 started")
    precondition(startWrite("k5", at: 0, states: [.added(noteIDs: [], duplicate: .new)], adding: &adding) == .new, "＋ beside ✓ did not add again")
    precondition(startWrite("k7", at: 0, states: [.added(noteIDs: [], duplicate: .overwrite)], adding: &adding) == .overwrite, "↻ did not overwrite")
    let deck = "Japanese::Mining Deck"
    precondition(Mining.message(.prevent, term: "猫", deck: deck) == "Added 猫 to Mining Deck", "wrong message for ＋")
    precondition(Mining.message(.new, term: "猫", deck: "Mining") == "Added another 猫 note to Mining",
                 "wrong message for ＋ beside ✓")
    precondition(nil == startWrite("k6", at: 0, states: [.added(noteIDs: [])], adding: &adding), "✓ alone started an add")
    // The add ends: only page B's k1 spinners get the result.
    let done = matchingEntries("k1", keys: keys, states: states, showing: .adding)
    precondition(done == [1, 2], "the result of k1 goes to \(done), not [1, 2]")
}

/// `--selftest`: the geometry, update and detection logic, checked with preconditions so release builds keep them.
private func selfTestDeveloperMode() {
    let screen = CGRect(x: -1200, y: 0, width: 1200, height: 1000)
    let p = CGPoint(x: -600, y: 300)
    precondition(ScanAttempt.horizontal.region(at: p, within: screen)
                 == CGRect(x: -850, y: 250, width: 800, height: 100))
    precondition(ScanAttempt.vertical.region(at: p, within: screen)
                 == CGRect(x: -720, y: 150, width: 240, height: 700))
    precondition(ScanAttempt.captureArea(at: p, within: screen) == CGRect(x: -850, y: 150, width: 800, height: 700))
    let sizes = CropSizes(horizontal: CGSize(width: 400, height: 80), vertical: CGSize(width: 120, height: 350))
    let edge = CGPoint(x: -100, y: 20)
    precondition(ScanAttempt.horizontal.region(at: edge, within: screen, sizes: sizes)
                 == CGRect(x: -225, y: 0, width: 225, height: 60))
    precondition(ScanAttempt.vertical.region(at: edge, within: screen, sizes: sizes)
                 == CGRect(x: -160, y: 0, width: 120, height: 295))
    precondition(CropSizes.load(try? JSONEncoder().encode(sizes)) == sizes)
    precondition(CropSizes.load(try? JSONEncoder().encode(CropSizes(horizontal: .zero))) == CropSizes())
    let display = NSRect(x: 0, y: 0, width: 1000, height: 800), label = NSSize(width: 200, height: 14)
    let middle = NSRect(x: 100, y: 300, width: 400, height: 100)
    precondition(readoutFrame(for: middle, size: label, in: display).origin == NSPoint(x: 100, y: 400))
    let topRight = NSRect(x: 900, y: 750, width: 100, height: 50)
    precondition(readoutFrame(for: topRight, size: label, in: display).origin == NSPoint(x: 800, y: 736))
    precondition(readoutFrame(for: display, size: label, in: display).origin == NSPoint(x: 0, y: 786))
    for popup in [NSRect(x: 250, y: 350, width: 420, height: 300), NSRect(x: 150, y: 350, width: 420, height: 300)] {
        let frame = readoutFrame(for: middle, size: label, in: display, avoiding: popup)
        precondition(!frame.intersects(popup) && display.contains(frame))
    }
    let twoLines = NSSize(width: 260, height: 28)
    for y: CGFloat in [0, 20, 350, 680, 700] {
        let crop = NSRect(x: 100, y: y, width: 800, height: 100)
        let popup = popupFrame(below: NSRect(x: 350, y: crop.midY - 10, width: 40, height: 20), in: display)
        let frame = readoutFrame(for: crop, size: twoLines, in: display, avoiding: popup)
        precondition(display.contains(frame) && !frame.intersects(popup) && !frame.intersects(crop))
    }
    let start = ContinuousClock.now
    let usage = { (seconds: Int, cpu: Int, gpu: Int?) in
        ProcessUsage(taken: start + .seconds(seconds), cpu: .milliseconds(cpu), gpu: gpu.map { .milliseconds($0) },
                     memory: 0, neuralEngine: 0)
    }
    let busy = usage(2, 3100, 600).percent(since: usage(0, 100, 100))
    precondition(busy.cpu == 150 && busy.gpu == 25)
    precondition(usage(2, 100, nil).percent(since: usage(0, 100, 100)) == (0, nil))
    precondition(usage(2, 100, 100).percent(since: usage(0, 100, nil)) == (0, nil))
    precondition(usage(2, 100, 50).percent(since: usage(0, 100, 100)) == (0, nil))
}

private func selfTest() {
    selfTestUpdateAndBrowsers()
    selfTestAnkiAdds()
    selfTestDeveloperMode()
    let capture = CGRect(x: 100, y: 200, width: 800, height: 100)
    precondition(globalRect(CGRect(x: 0.5, y: 0, width: 0.25, height: 0.5), in: capture)
                 == CGRect(x: 500, y: 250, width: 200, height: 50))
    let line = OCRLine(text: "猫だ", charRects: [CGRect(x: 0, y: 0, width: 20, height: 20), CGRect(x: 20, y: 0, width: 20, height: 20)])
    precondition(hitTest([line], at: CGPoint(x: 21, y: 10))?.index == 1)
    precondition(hitTest([line], at: CGPoint(x: -1.5, y: 10))?.index == 0)
    precondition(hitTest([line], at: CGPoint(x: 43, y: 10)) == nil)
    precondition(ScanHit(line: line, index: 0).highlight(5) == CGRect(x: 0, y: 0, width: 40, height: 20))
    let strip = CGRect(x: 100, y: 0, width: 80, height: 100)
    let cut = OCRLine(text: "豆待っし", charRects: [103, 104, 156, 157].map { CGRect(x: $0, y: 0, width: 20, height: 100) })
    precondition(ScanAttempt.horizontal.whole(cut, in: strip, within: strip.insetBy(dx: -1, dy: -1)).text == "待っ")
    precondition(ScanAttempt.horizontal.whole(cut, in: strip, within: strip.insetBy(dx: 0, dy: -1)).text == "豆待っし")
    precondition(ScanAttempt.vertical.whole(cut, in: strip, within: strip.insetBy(dx: 0, dy: -1)).text.isEmpty)
    let area = CGRect(x: 0, y: 0, width: 800, height: 700), band = CGRect(x: 0, y: 100, width: 800, height: 100)
    let big = OCRLine(text: "大", charRects: [CGRect(x: 10, y: 120, width: 60, height: 60)])
    precondition(ScanAttempt.horizontal.grown(band, for: [big], within: area)
                 == CGRect(x: 0, y: 30, width: 800, height: 240))
    let small = OCRLine(text: "小", charRects: [CGRect(x: 10, y: 130, width: 40, height: 40)])
    precondition(ScanAttempt.horizontal.grown(band, for: [small], within: area) == nil)
    let visible = NSRect(x: 0, y: 0, width: 1000, height: 800)
    precondition(popupFrame(below: NSRect(x: 100, y: 500, width: 50, height: 20), in: visible).origin == NSPoint(x: 100, y: 194))
    precondition(popupFrame(below: NSRect(x: 100, y: 100, width: 50, height: 20), in: visible).origin == NSPoint(x: 100, y: 126))
    precondition(popupFrame(below: NSRect(x: 900, y: 500, width: 50, height: 20), in: visible).origin.x == 580)
    print("selftest ok")
}

/// A scan reads the column when the strip has no character at the pointer. Fake passes, so no OCR runs.
private func scanSelfTest() async {
    let bounds = CGRect(x: 0, y: 0, width: 2000, height: 2000), p = CGPoint(x: 1000, y: 1000)
    let blank = CGContext(data: nil, width: 800, height: 700, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!.makeImage()!
    func line(_ text: String, x: CGFloat) -> OCRLine {
        OCRLine(text: text, charRects: [CGRect(x: x, y: 990, width: 20, height: 20)])
    }
    func run(_ h: OCRLine, _ v: OCRLine) async -> String? {
        let hit = try? await scan(at: p, within: bounds, capture: { _ in blank }) { a, _, _ in
            a == .horizontal ? [h] : [v]
        }
        return hit?.line.text
    }
    let both = await run(line("横", x: 990), line("縦", x: 990))
    let caption = await run(line("横", x: 1100), line("縦", x: 990))
    let none = await run(line("横", x: 1100), line("縦", x: 1100))
    precondition(both == "横" && caption == "縦" && none == nil)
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
    Task {
        await scanSelfTest()
        print("scan selftest ok")
        exit(0)
    }
    dispatchMain()
case "--page-selftest":
    MainActor.assumeIsolated {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task {
            await pageHitSelfTest()
            exit(0)
        }
        NSApplication.shared.run()
    }
case "--check-update":
    // `--check-update [version]`: asks the real GitHub API. A version given here stands in for this build's.
    let current = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : Version.currentText
    Task {
        do {
            let latest = try await fetchLatestVersion()
            let install = Install(appPath: Bundle.main.bundlePath)
            print("current: \(current)\nlatest: \(latest)\ninstall: \(install), \(install.upgradeCommand ?? "release page")")
            switch UpdateDecision(current: current, latest: latest) {
            case .devBuild: print("decision: development build, no update check")
            case .upToDate: print("decision: up to date")
            case .available(let version): print("decision: update to \(version)")
            }
            exit(0)
        } catch {
            print("error: \(error.localizedDescription)")
            exit(1)
        }
    }
    dispatchMain()
case "--browsers":
    // `--browsers [x y]`: where Yomitan is installed, then the window under x y (CG global) and whether a scan there pauses.
    let paused = Set(Browser.withYomitan().flatMap(\.bundleIDs))
    for browser in Browser.all {
        let root = Browser.supportURL.appendingPathComponent(browser.root).path
        print("\(browser.name): \(!FileManager.default.fileExists(atPath: root) ? "no profiles" : browser.hasYomitan() ? "Yomitan" : "no Yomitan")")
    }
    let args = CommandLine.arguments
    if args.count == 4, let x = Double(args[2]), let y = Double(args[3]) {
        guard let window = frontWindow(at: CGPoint(x: x, y: y)) else { print("no window at \(Int(x)),\(Int(y))"); break }
        let id = window.bundleID ?? "?"
        print("window at \(Int(x)),\(Int(y)): \(window.owner) (pid \(window.pid), \(id)), scan \(paused.contains(id) ? "paused" : "runs")")
    }
case "--screen-access":
    // Launch with `open --stdout <file> Yomicchi.app --args --screen-access`, so macOS checks the bundle and not the terminal.
    print("screen-access: \(CGPreflightScreenCaptureAccess() ? "granted" : "denied")")
case "--settings-snapshot":
    guard CommandLine.arguments.count >= 3 else {
        print("usage: Yomicchi --settings-snapshot <out.png> [--anki-settings anki.json]")
        exit(2)
    }
    MainActor.assumeIsolated {
        NSApplication.shared.setActivationPolicy(.accessory)
        AnkiSettingsWindow.snapshot(to: CommandLine.arguments[2])
    }
default:
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
