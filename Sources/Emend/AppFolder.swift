import Foundation

/// Where Emend keeps its files: ~/Library/Application Support/Emend.
///
/// The app was called Inkwell up to 0.3.0. The first launch under the new name moves that folder (models, stats, history)
/// across, so nothing is downloaded or lost twice. The bundle identifier and Keychain items kept their old names on
/// purpose: changing them would drop the user's settings, keys and Accessibility permission.
enum AppFolder {
    static let support: URL = {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let new = base.appendingPathComponent("Emend", isDirectory: true)
        let old = base.appendingPathComponent("Inkwell", isDirectory: true)
        if !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) {
            // Only the app itself, started normally, moves the folder. A test run (a build-folder binary, or the app
            // with a flag such as --snapshot) reads the old one in place, so it can't pull the models out from under
            // an installed copy that is still running.
            guard normalLaunch, (try? fm.moveItem(at: old, to: new)) != nil else { return old }
            let logs = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs")
            try? fm.removeItem(at: logs.appendingPathComponent("Inkwell.log"))
        }
        try? fm.createDirectory(at: new, withIntermediateDirectories: true)
        return new
    }()

    private static let normalLaunch = Bundle.main.bundleIdentifier != nil && !CommandLine.arguments.dropFirst().contains { $0.hasPrefix("--") }

    /// An update installs the new version over the old one and keeps the old file name, so someone who updates from
    /// Inkwell would still see "Inkwell" in Applications. This renames the app to Emend.app and starts it again from
    /// there. Returns true when the app is about to restart, so the caller should stop setting up.
    static func adoptNewName() -> Bool {
        let fm = FileManager.default
        let here = Bundle.main.bundleURL
        guard normalLaunch, here.lastPathComponent == "Inkwell.app" else { return false }
        let there = here.deletingLastPathComponent().appendingPathComponent("Emend.app")
        guard !fm.fileExists(atPath: there.path), (try? fm.moveItem(at: here, to: there)) != nil else { return false }
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = ["-n", there.path]
        // Keep a redirected home folder (used when testing this) for the restarted copy.
        if let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] { open.arguments! += ["--env", "CFFIXED_USER_HOME=\(home)"] }
        guard (try? open.run()) != nil else { return false }
        return true
    }
}
