import SwiftUI

@MainActor
enum AboutWindow {
    private static var window: NSWindow?

    static var isOpen: Bool { window.map(SettingsWindows.isOpen) ?? false }

    static func show(_ mode: DeveloperMode) {
        if let window, isOpen { return SettingsWindows.show(window) }
        let window = NSWindow(contentViewController: NSHostingController(rootView: AboutView(mode: mode)))
        window.title = "About Yomicchi"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        float(mode.enabled)
        SettingsWindows.show(window)
    }

    /// Stays above other apps in Developer Mode, so the numbers are visible while you scan them.
    static func float(_ on: Bool) { window?.level = on ? .floating : .normal }
}

private struct AboutView: View {
    @ObservedObject var mode: DeveloperMode
    private let info = Bundle.main.infoDictionary

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            VStack(spacing: 4) {
                Text("Yomicchi").font(.title.bold())
                let build = (info?["CFBundleVersion"] as? String).map { " (\($0))" } ?? ""
                Text("Version \(Version.currentText)\(build)")
                if let license = info?["NSHumanReadableCopyright"] as? String {
                    Text(license).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            Divider()
            Toggle(isOn: $mode.enabled) {
                Text("Developer Mode")
                Text("Outline each scan, time it, and resize the OCR area.")
            }.toggleStyle(.switch)
            if mode.enabled {
                HStack {
                    Text("OCR area in points").font(.headline)
                    Spacer()
                    Button("Reset Sizes") { mode.sizes = CropSizes() }.disabled(mode.sizes == CropSizes())
                }
                Grid(horizontalSpacing: 20, verticalSpacing: 6) {
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        Text("Width")
                        Text("Height")
                    }.foregroundStyle(.secondary)
                    crop("Horizontal", .orange, $mode.sizes.horizontal)
                    crop("Vertical", .teal, $mode.sizes.vertical)
                }
                Text("Hold the scan modifier over screen text. The outline turns teal for the vertical pass.")
                    .font(.callout).foregroundStyle(.secondary)
                Divider()
                LiveUsage()
                Divider()
                VStack(spacing: 6) {
                    Text(lastScan).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
                    time("Scan", mode.latest?.scan)
                    time("Capture", mode.latest?.capture).padding(.leading)
                    time("Recognition", mode.latest?.recognition).padding(.leading)
                    time("Dictionary query", mode.latest?.query)
                    time("Time to popup", mode.latest?.popup?.time)
                    row("Character at pointer", character)
                    Text("Recognized text").frame(maxWidth: .infinity, alignment: .leading)
                    ScrollView([.horizontal, .vertical]) {
                        Text(recognized).foregroundStyle(.secondary).textSelection(.enabled).fixedSize()
                    }
                    .defaultScrollAnchor(.topLeading)
                    .frame(width: 340, height: 100)
                }
                Text("Time to popup includes queueing and ends when the panel opens, before the page finishes loading.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 340).padding(20).fixedSize()
        .onChange(of: mode.enabled) { AboutWindow.float(mode.enabled) }
    }

    private var lastScan: String {
        guard let latest = mode.latest, latest.didScan else { return "Last screen scan" }
        return "Last screen scan (\(latest.attempt.rawValue)\(latest.error == nil ? "" : ", failed"))"
    }

    private var character: String {
        mode.latest?.hit.map { String($0.lookupText.prefix(1)) } ?? "—"
    }

    private var recognized: String {
        guard let latest = mode.latest else { return "" }
        if let error = latest.error { return error.localizedDescription }
        if !latest.didScan { return "Not scanned" }
        return latest.lines.isEmpty ? "No text read" : latest.lines.map(\.text).joined(separator: "\n")
    }

    private func crop(_ title: String, _ color: Color, _ size: Binding<CGSize>) -> some View {
        GridRow {
            Label(title, systemImage: "rectangle").foregroundStyle(color).gridColumnAlignment(.leading)
            dimension("\(title) width", size.width)
            dimension("\(title) height", size.height)
        }
    }

    private func dimension(_ label: String, _ value: Binding<CGFloat>) -> some View {
        Stepper(value: value, in: CropSizes.range, step: 10) {
            Text("\(Int(value.wrappedValue))").monospacedDigit().frame(width: 40, alignment: .trailing)
        }
        .accessibilityLabel(label)
    }

    private func time(_ label: String, _ duration: Duration?) -> some View {
        row(label, duration?.milliseconds ?? "—")
    }
}

private struct LiveUsage: View {
    @State private var usage: ProcessUsage?
    @State private var percent: (cpu: Double, gpu: Double?)?

    var body: some View {
        VStack(spacing: 6) {
            Text("Live usage").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
            row("CPU (of one core)", percent?.cpu.percentText ?? "—")
            row("Memory", usage?.memory.megabytes ?? "—")
            row("Neural Engine memory", usage?.neuralEngine.megabytes ?? "—")
            row("GPU", percent?.gpu?.percentText ?? "—")
        }
        .task {
            var last = ProcessUsage.sample()
            usage = last
            // SwiftUI does not cancel this task when the window closes.
            while (try? await Task.sleep(for: .seconds(1))) != nil, AboutWindow.isOpen {
                let now = ProcessUsage.sample()
                percent = now.percent(since: last)
                usage = now
                last = now
            }
        }
    }
}

private func row(_ label: String, _ value: String) -> some View {
    HStack {
        Text(label)
        Spacer()
        Text(value).monospacedDigit()
    }.accessibilityElement(children: .combine)
}
