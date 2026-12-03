import AppKit

/// A release version, X.Y.Z.
struct Version: Comparable, CustomStringConvertible {
    let major, minor, patch: Int

    /// "v0.1.2", "0.1.2", or a dev build's "0.1.1-4-g918b170", which counts as 0.1.1. nil for anything else, such as "0.0.0-dev".
    init?(_ text: String) {
        guard let m = text.wholeMatch(of: #/v?(\d+)\.(\d+)\.(\d+)(?:-\d+-g[0-9a-f]+)?/#),
              let major = Int(m.1), let minor = Int(m.2), let patch = Int(m.3) else { return nil }
        (self.major, self.minor, self.patch) = (major, minor, patch)
    }

    static func < (a: Version, b: Version) -> Bool { (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch) }
    var description: String { "\(major).\(minor).\(patch)" }

    /// CFBundleShortVersionString, or "dev" outside an app bundle.
    static let currentText = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
}

/// How this copy was installed, read from where the app lives.
enum Install: Equatable {
    case diskImage, pipx, uv

    /// The wheel puts the app at <venv>/lib/pythonX.Y/site-packages/yomicchi/Yomicchi.app.
    init(appPath: String) {
        // ponytail: a plain `pip install` in a venv also counts as pipx.
        self = !appPath.contains("/site-packages/yomicchi/") ? .diskImage : appPath.contains("/uv/tools/") ? .uv : .pipx
    }

    var upgradeCommand: String? {
        switch self {
        case .diskImage: nil
        case .pipx: "pipx upgrade yomicchi"
        case .uv: "uv tool upgrade yomicchi"
        }
    }
}

enum UpdateDecision: Equatable {
    case devBuild, upToDate, available(Version)

    init(current: String, latest: Version) {
        guard let current = Version(current) else { self = .devBuild; return }
        self = latest > current ? .available(latest) : .upToDate
    }
}

let releasesURL = URL(string: "https://github.com/tsanny/yomicchi/releases/latest")!

/// The tag of the latest published release on GitHub. Drafts and pre-releases do not count.
func fetchLatestVersion() async throws -> Version {
    var request = URLRequest(url: URL(string: "https://api.github.com/repos/tsanny/yomicchi/releases/latest")!, timeoutInterval: 15)
    request.setValue("Yomicchi/\(Version.currentText)", forHTTPHeaderField: "User-Agent")
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    struct Release: Decodable { let tag_name: String }
    guard status == 200, let tag = try? JSONDecoder().decode(Release.self, from: data).tag_name, let version = Version(tag) else {
        throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "Unexpected answer from GitHub (status \(status))."])
    }
    return version
}

/// Checks GitHub about 10 s after launch, then once a day. The defaults key `checkForUpdates` = false turns that off.
/// Remembers the last check and the latest version in UserDefaults, so the menu shows a known update after a relaunch.
@MainActor
final class Updater: NSObject {
    private let defaults = UserDefaults.standard

    private var latest: Version? { defaults.string(forKey: "latestRelease").flatMap(Version.init) }
    private var decision: UpdateDecision? { latest.map { UpdateDecision(current: Version.currentText, latest: $0) } }

    func start() {
        let timer = Timer(fire: Date(timeIntervalSinceNow: 10), interval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func checkIfDue() {
        guard defaults.object(forKey: "checkForUpdates") as? Bool ?? true, Version(Version.currentText) != nil else { return }
        if let last = defaults.object(forKey: "lastUpdateCheck") as? Date, Date().timeIntervalSince(last) < 24 * 3600 { return }
        Task { try? await check() }
    }

    private func check() async throws -> UpdateDecision {
        let version = try await fetchLatestVersion()
        defaults.set(version.description, forKey: "latestRelease")
        defaults.set(Date(), forKey: "lastUpdateCheck")
        return UpdateDecision(current: Version.currentText, latest: version)
    }

    /// "Update to X…", only when a newer release is known.
    func updateItem() -> NSMenuItem? {
        guard case .available(let version) = decision else { return nil }
        let item = NSMenuItem(title: "Update to \(version)…", action: #selector(showKnownUpdate), keyEquivalent: "")
        item.target = self
        return item
    }

    func checkItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Check for Updates…", action: #selector(checkNow), keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func checkNow() {
        guard Version(Version.currentText) != nil else {
            return alert("This is a development build (\(Version.currentText)).", "Development builds do not check for updates.")
        }
        Task {
            do {
                switch try await check() {
                case .available(let version): showUpdate(version)
                case .upToDate, .devBuild: alert("Yomicchi \(Version.currentText) is up to date.", "")
                }
            } catch {
                alert("Could not check for updates.", error.localizedDescription)
            }
        }
    }

    @objc private func showKnownUpdate() {
        if case .available(let version) = decision { showUpdate(version) }
    }

    private func showUpdate(_ version: Version) {
        let a = NSAlert()
        a.messageText = "Yomicchi \(version) is available"
        if let command = Install(appPath: Bundle.main.bundlePath).upgradeCommand {
            a.informativeText = "You have \(Version.currentText). To update, quit Yomicchi, run this in Terminal, then run yomicchi:\n\n\(command)"
            a.addButton(withTitle: "Copy Command")
            a.addButton(withTitle: "Release Notes")
            a.addButton(withTitle: "Later")
            NSApp.activate()
            switch a.runModal() {
            case .alertFirstButtonReturn:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            case .alertSecondButtonReturn: NSWorkspace.shared.open(releasesURL)
            default: break
            }
        } else {
            a.informativeText = "You have \(Version.currentText). Download the new disk image, and drag Yomicchi onto Applications."
            a.addButton(withTitle: "Open Release Page")
            a.addButton(withTitle: "Later")
            NSApp.activate()
            if a.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(releasesURL) }
        }
    }

    private func alert(_ message: String, _ info: String) {
        let a = NSAlert()
        a.messageText = message
        a.informativeText = info
        NSApp.activate()
        a.runModal()
    }
}
