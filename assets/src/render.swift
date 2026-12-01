// Render an SVG or HTML file to a PNG with WebKit.
// usage: render <in.svg|in.html> <out.png> <width> <height> [scale]
// The page is laid out at width x height CSS px; the PNG is (width*scale) x (height*scale) px.
import AppKit
import WebKit

final class Renderer: NSObject, WKNavigationDelegate {
    let w: Int, h: Int, scale: Double
    let input: URL, output: URL
    var wrapper: URL?
    let web: WKWebView
    let window: NSWindow

    init(args: [String]) {
        w = Int(args[3])!
        h = Int(args[4])!
        scale = args.count > 5 ? Double(args[5])! : 1
        output = URL(fileURLWithPath: args[2])
        var input = URL(fileURLWithPath: args[1]).standardizedFileURL
        // An SVG is wrapped in a page that stretches it to the viewport.
        if input.pathExtension == "svg" {
            let page = input.deletingLastPathComponent().appendingPathComponent(".render-\(UUID().uuidString).html")
            let html = "<html><body style='margin:0;background:transparent'><img src='\(input.lastPathComponent)' style='display:block;width:\(w)px;height:\(h)px'></body></html>"
            try! html.write(to: page, atomically: true, encoding: .utf8)
            wrapper = page
            input = page
        }
        self.input = input
        let frame = NSRect(x: 0, y: 0, width: w, height: h)
        window = NSWindow(contentRect: frame.offsetBy(dx: -20000, dy: -20000), styleMask: .borderless, backing: .buffered, defer: false)
        web = WKWebView(frame: frame)
        super.init()
        web.setValue(false, forKey: "drawsBackground")
        // Private WebKit setter: lay out in CSS px, rasterize at this device scale.
        let setScale = NSSelectorFromString("_setOverrideDeviceScaleFactor:")
        if web.responds(to: setScale) {
            typealias Fn = @convention(c) (AnyObject, Selector, CGFloat) -> Void
            unsafeBitCast(web.method(for: setScale), to: Fn.self)(web, setScale, CGFloat(scale))
        } else {
            fputs("render: no device scale override\n", stderr)
        }
        window.contentView = web
        web.navigationDelegate = self
        web.loadFileURL(input, allowingReadAccessTo: URL(fileURLWithPath: "/"))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Wait for fonts and images to settle.
        webView.evaluateJavaScript("document.fonts.ready.then(() => 1)") { _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.snap() }
        }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(error) }

    func snap() {
        let config = WKSnapshotConfiguration()
        config.rect = NSRect(x: 0, y: 0, width: w, height: h)
        config.afterScreenUpdates = true
        web.takeSnapshot(with: config) { image, error in
            guard let image, var cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return self.finish(error) }
            let pw = Int((Double(self.w) * self.scale).rounded()), ph = Int((Double(self.h) * self.scale).rounded())
            if cg.width != pw || cg.height != ph {
                // The backing scale did not match: resample to the asked size.
                let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                ctx.interpolationQuality = .high
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: pw, height: ph))
                cg = ctx.makeImage()!
                fputs("render: resampled \(cg.width)x\(cg.height) -> \(pw)x\(ph)\n", stderr)
            }
            try! NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!.write(to: self.output)
            self.finish(nil)
        }
    }

    func finish(_ error: Error?) {
        if let wrapper { try? FileManager.default.removeItem(at: wrapper) }
        if let error { fputs("render: \(error)\n", stderr) }
        exit(error == nil ? 0 : 1)
    }
}

let args = CommandLine.arguments
if args.count < 5 {
    fputs("usage: render <in> <out.png> <w> <h> [scale]\n", stderr)
    exit(2)
}
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let renderer = Renderer(args: args)
app.run()
