import AppKit

/// How a browser stores extensions in a profile.
enum BrowserKind {
    case chromium, firefox

    /// Yomitan's folder or file inside one profile: stable, testing and (Chromium) Edge store builds.
    var yomitanPaths: [String] {
        switch self {
        case .chromium:
            ["likgccmbimhjbgkjambclfkhldnlhbnn", "glnaenfapkkecknnmginabpmgkenenml", "idelnfbbmikgfiejhgmddlbkfgiifnnn"]
                .map { "Extensions/\($0)" }
        case .firefox:
            ["{6b733b82-9261-47ee-a595-2dda294a4d08}", "{2d13e145-294e-4ead-9bce-b4644b203a00}"].map { "extensions/\($0).xpi" }
        }
    }
}

struct Browser {
    let name: String
    let bundleIDs: [String]
    /// Under ~/Library/Application Support. The profiles are this folder and the folders in it.
    let root: String
    let kind: BrowserKind

    static let all = [
        Browser(name: "Chrome", bundleIDs: ["com.google.Chrome"], root: "Google/Chrome", kind: .chromium),
        Browser(name: "Chromium", bundleIDs: ["org.chromium.Chromium"], root: "Chromium", kind: .chromium),
        Browser(name: "Edge", bundleIDs: ["com.microsoft.edgemac"], root: "Microsoft Edge", kind: .chromium),
        Browser(name: "Brave", bundleIDs: ["com.brave.Browser"], root: "BraveSoftware/Brave-Browser", kind: .chromium),
        Browser(name: "Vivaldi", bundleIDs: ["com.vivaldi.Vivaldi"], root: "Vivaldi", kind: .chromium),
        Browser(name: "Arc", bundleIDs: ["company.thebrowser.Browser"], root: "Arc/User Data", kind: .chromium),
        Browser(name: "Opera", bundleIDs: ["com.operasoftware.Opera"], root: "com.operasoftware.Opera", kind: .chromium),
        Browser(name: "Firefox", bundleIDs: ["org.mozilla.firefox"], root: "Firefox/Profiles", kind: .firefox),
        Browser(name: "Zen", bundleIDs: ["app.zen-browser.zen"], root: "zen/Profiles", kind: .firefox),
        Browser(name: "LibreWolf", bundleIDs: ["net.librewolf.librewolf", "io.gitlab.librewolf-community.librewolf"],
                root: "librewolf/Profiles", kind: .firefox),
        Browser(name: "Floorp", bundleIDs: ["app.floorp.Floorp"], root: "Floorp/Profiles", kind: .firefox),
    ]

    static let supportURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")

    // ponytail: finds store installs only. An unpacked Yomitan gets another id, and Opera side profiles sit one folder deeper. Add a manual browser list if that bites.
    /// Checks only whether Yomitan's path exists in each profile folder.
    func hasYomitan(in support: URL = supportURL) -> Bool {
        let fm = FileManager.default
        let root = support.appendingPathComponent(root)
        let profiles = [root] + ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
        return profiles.contains { profile in kind.yomitanPaths.contains { fm.fileExists(atPath: profile.appendingPathComponent($0).path) } }
    }

    static func withYomitan(in support: URL = supportURL) -> [Browser] { all.filter { $0.hasYomitan(in: support) } }
}

/// The "Pause in Browsers with Yomitan" menu setting. Hands the bundle IDs to pause to `apply`.
@MainActor
final class BrowserPause: NSObject {
    private let apply: @MainActor (Set<String>) -> Void
    private var found: [Browser] = []

    init(apply: @escaping @MainActor (Set<String>) -> Void) { self.apply = apply }

    private var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "pauseInYomitanBrowsers") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "pauseInYomitanBrowsers") }
    }

    /// Detects Yomitan again. Call at launch and on each menu open.
    func refresh() {
        found = Browser.withYomitan()
        apply(isOn ? Set(found.flatMap(\.bundleIDs)) : [])
    }

    func menuItem() -> NSMenuItem {
        refresh()
        let item = NSMenuItem(title: "Pause in Browsers with Yomitan", action: #selector(toggle), keyEquivalent: "")
        item.target = self
        item.state = isOn ? .on : .off
        item.toolTip = found.isEmpty ? "Yomitan was not found in any browser."
            : "Yomitan found in " + found.map(\.name).joined(separator: ", ") + "."
        return item
    }

    @objc private func toggle() {
        isOn.toggle()
        refresh()
    }
}
