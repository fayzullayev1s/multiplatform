import AppKit

// Version 1.0.0 was called Multiemu and 1.1.0 was called MultiP-latform. This file brings
// what those versions stored to the new name, once. Nothing is copied over
// something that already exists.
enum OldName {
    /// Runs before anything reads the settings or the support folder.
    static func bring() {
        guard ProcessInfo.processInfo.environment["MULTIPLATFORM_SUPPORT"] == nil else { return }
        let fm = FileManager.default
        let library = homeURL.appendingPathComponent("Library"), support = library.appendingPathComponent("Application Support")
        for name in ["MultiP-latform", "Multiemu"] { move(support.appendingPathComponent(name), to: supportURL) }
        move(support.appendingPathComponent("AndroidManager/rootAVD"), to: supportURL.appendingPathComponent("rootAVD"))
        try? fm.removeItemIfEmpty(support.appendingPathComponent("AndroidManager"))

        for u in (try? fm.contentsOfDirectory(at: logsURL, includingPropertiesForKeys: nil)) ?? [] {
            for old in ["MultiP-latform-", "AndroidManager-"] where u.lastPathComponent.hasPrefix(old) {
                move(u, to: logsURL.appendingPathComponent("MultiPlatform-" + u.lastPathComponent.dropFirst(old.count)))
            }
        }

        let d = UserDefaults.standard
        if !d.bool(forKey: "broughtOldSettings") {
            let old = d.persistentDomain(forName: "io.github.smoker070.multiemu") ?? [:]
            for k in ["lang", "look", "grid"] where d.object(forKey: k) == nil { if let v = old[k] { d.set(v, forKey: k) } }
            d.set(true, forKey: "broughtOldSettings")
        }
        renameApp()
    }

    /// An old version's updater puts the new app under the old file name.
    private static func renameApp() {
        let here = Bundle.main.bundleURL
        let to = here.deletingLastPathComponent().appendingPathComponent("MultiPlatform.app")
        guard ["MultiP-latform.app", "Multiemu.app"].contains(here.lastPathComponent), CommandLine.arguments.count == 1, !FileManager.default.fileExists(atPath: to.path) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; mv -n \"$1\" \"$2\" && open \"$2\" || open \"$1\" --args --keep-name", "sh", here.path, to.path]
        if (try? p.run()) != nil { exit(0) }
    }

    private static func move(_ a: URL, to b: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: a.path), !fm.fileExists(atPath: b.path) else { return }
        try? fm.createDirectory(at: b.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.moveItem(at: a, to: b)
    }
}

private extension FileManager {
    func removeItemIfEmpty(_ u: URL) throws { if try contentsOfDirectory(atPath: u.path).allSatisfy({ $0 == ".DS_Store" }) { try removeItem(at: u) } }
}
