import Foundation
import SwiftUI
import Darwin

@MainActor
final class InstanceStore: ObservableObject {
    @Published var instances: [Instance] = []
    @Published var notice: String = ""
    @Published var noticeBad = false
    @Published var percent: Double?               // of the current download
    @Published var trash: [TrashItem] = []
    @Published var systems: [InstalledSystem] = []
    @Published var builds = bundledBuilds()      // systems the app can download
    @Published var busy = Set<String>()           // devices with a tool at work
    @Published var progress: [String] = []        // live log of a long job
    @Published var jobTitle: String = ""
    @Published var jobRunning = false
    @Published var jobFailed = false

    private var diskCache: [String: Int64] = [:]
    private var timer: Timer?

    init() {
        reload()
        Task { builds = await latestBuilds() }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshRunning() }
        }
    }

    // MARK: Reading

    func reload() {
        let fm = FileManager.default
        let inis = ((try? fm.contentsOfDirectory(at: avdRootURL, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "ini" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        systems = installedSystems()
        var list: [Instance] = []
        for ini in inis {
            let id = ini.deletingPathExtension().lastPathComponent
            let meta = parseIni(ini)
            let dir = URL(fileURLWithPath: meta["path"] ?? avdRootURL.appendingPathComponent("\(id).avd").path)
            let cfg = parseIni(dir.appendingPathComponent("config.ini"))
            guard !cfg.isEmpty else { continue }

            let (api, tag) = imageOf(cfg)
            let flagged = fm.fileExists(atPath: rootFlagURL(dir).path)
            let kind: Kind = tag == "google_apis" ? .root : (flagged ? .playStoreRoot : .playStore)

            let ramRaw = cfg["hw.ramSize"] ?? "2048"
            let ram = ramRaw.hasSuffix("G") ? (Int(ramRaw.dropLast()) ?? 2) * 1024 : Int(ramRaw) ?? 2048

            var inst = Instance(
                id: id,
                displayName: cfg["avd.ini.displayname"] ?? id,
                api: api, kind: kind,
                ramMB: ram, cores: Int(cfg["hw.cpu.ncore"] ?? "") ?? 2,
                width: Int(cfg["hw.lcd.width"] ?? "") ?? 1080,
                height: Int(cfg["hw.lcd.height"] ?? "") ?? 2400,
                density: Int(cfg["hw.lcd.density"] ?? "") ?? 420,
                dir: dir)
            inst.diskBytes = diskCache[id]
            // A device whose system is gone still says so instead of passing for Google's.
            inst.system = systemID(dir).map { sid in systems.first { $0.id == sid } ?? InstalledSystem(id: sid, name: sid, api: api, short: "?", family: "") }
            if let old = instances.first(where: { $0.id == id }) {
                inst.running = old.running; inst.pid = old.pid
            }
            list.append(inst)
        }
        instances = list
        readTrash()
        refreshRunning()
        measureDisks()
    }

    func refreshRunning() {
        Task.detached {
            let r = Process()
            r.executableURL = URL(fileURLWithPath: "/bin/ps")
            r.arguments = ["-Ao", "pid=,command="]
            let pipe = Pipe(); r.standardOutput = pipe
            guard (try? r.run()) != nil else { return }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            r.waitUntilExit()
            var found: [String: Int32] = [:]
            for line in (String(data: data, encoding: .utf8) ?? "").split(separator: "\n") {
                guard line.contains("qemu-system-aarch64"), line.contains(" -avd ") else { continue }
                let tokens = line.split(separator: " ", omittingEmptySubsequences: true)
                guard let i = tokens.firstIndex(of: "-avd"), i + 1 < tokens.count,
                      let pid = Int32(tokens[0]) else { continue }
                found[String(tokens[i + 1])] = pid
            }
            if !found.isEmpty {
                let a = Process(); a.executableURL = sdkURL.appendingPathComponent("platform-tools/adb")
                a.arguments = ["devices"]; let ap = Pipe(); a.standardOutput = ap; a.standardError = ap
                if (try? a.run()) != nil {
                    let t = String(data: ap.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    a.waitUntilExit()
                    if t.contains("\toffline") {
                        let r = Process(); r.executableURL = a.executableURL; r.arguments = ["reconnect", "offline"]
                        r.standardOutput = FileHandle.nullDevice; r.standardError = FileHandle.nullDevice
                        try? r.run(); r.waitUntilExit()
                    }
                }
            }
            await MainActor.run { [found] in
                for idx in self.instances.indices {
                    let id = self.instances[idx].id
                    let pid = found[id]
                    if self.instances[idx].running != (pid != nil) || self.instances[idx].pid != pid {
                        self.instances[idx].running = pid != nil
                        self.instances[idx].pid = pid
                    }
                }
            }
        }
    }

    private func measureDisks() {
        for inst in instances where diskCache[inst.id] == nil {
            let id = inst.id, dir = inst.dir
            Task.detached {
                let r = await runTool(URL(fileURLWithPath: "/usr/bin/du"), ["-sk", dir.path])
                // A failed or interrupted du must not show a device as empty.
                guard r.status == 0, let kb = Int64(r.output.split(separator: "\t").first.map(String.init) ?? ""), kb > 0 else { return }
                await MainActor.run {
                    self.diskCache[id] = kb * 1024
                    if let i = self.instances.firstIndex(where: { $0.id == id }) {
                        self.instances[i].diskBytes = kb * 1024
                    }
                }
            }
        }
    }

    // MARK: Start / stop

    func say(_ s: String, bad: Bool = false) { notice = s; noticeBad = bad }

    func start(_ inst: Instance) { launch(inst) }
    /// Ignores the saved quick-boot state, for a device that came back stuck.
    func coldStart(_ inst: Instance) { launch(inst, extra: ["-no-snapshot-load"]) }

    /// `extra` carries flags for setup runs (for example `-no-snapshot`).
    @discardableResult
    func launch(_ inst: Instance, extra: [String] = []) -> Bool {
        guard !inst.running else { return false }
        var args = ["-avd", inst.id, "-no-boot-anim", "-no-metrics"]
        if let sys = inst.system {
            guard systems.contains(where: { $0.id == sys.id }) else { say(L("mNoSystem", sys.name), bad: true); return false }
            // The system partition is not Google's, so Google's access rules do not fit it.
            args += ["-sysdir", sys.dir.path, "-selinux", "permissive"]
        }
        switch inst.kind {
        case .root:
            // A writable /system makes `adb remount` work at once. That needs a
            // cold boot, so these take about a minute.
            args += ["-writable-system", "-no-snapshot-load"]
        case .playStoreRoot:
            // Root lives in this per-device ramdisk, not in the shared image, so
            // plain Play Store devices of the same version stay unrooted.
            guard magiskReady(api: inst.api) else {
                say(L("mNoRootImg", inst.displayName), bad: true); return false
            }
            args += ["-ramdisk", magiskRamdiskURL(api: inst.api).path]
        case .playStore: break
        }
        args += extra

        let log = logsURL.appendingPathComponent("MultiP-latform-\(inst.id).log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: log) else { say(L("mStartFail", inst.displayName), bad: true); return false }
        let p = Process()
        p.executableURL = emulatorURL
        p.arguments = args
        p.environment = toolEnvironment().merging(dockIconEnvironment(inst)) { $1 }
        p.standardOutput = handle
        p.standardError = handle
        p.standardInput = FileHandle.nullDevice
        // The emulator names the reason when it gives up, most often a full disk.
        p.terminationHandler = { [weak self] _ in
            guard let text = try? String(contentsOf: log, encoding: .utf8),
                  let line = text.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("FATAL") }) else { return }
            let why = text.contains("Not enough space") ? L("mNoSpace") : line.drop { $0 != "|" }.dropFirst().trimmingCharacters(in: .whitespaces)
            Task { @MainActor in self?.log(why); self?.say("\(inst.displayName): \(why)", bad: true) }
        }
        do {
            try p.run()
            say(L("mStarting", inst.displayName))
            if let i = instances.firstIndex(where: { $0.id == inst.id }) { instances[i].running = true }
            if inst.system != nil { Task { await joinWiFi(inst.id) } }
            return true
        } catch { say(L("mStartFail", inst.displayName), bad: true); return false }
    }

    func stop(_ inst: Instance) {
        // SIGTERM lets the emulator save its quick-boot snapshot and exit.
        guard let pid = inst.pid else { return }
        kill(pid, SIGTERM)
        say(L("mStopping", inst.displayName))
    }

    // MARK: Delete / clone / settings

    /// Erases a device for good. The window never calls this; it moves devices to the Trash.
    func delete(_ inst: Instance) {
        guard !inst.running else { return }
        try? FileManager.default.removeItem(at: inst.dir)
        try? FileManager.default.removeItem(at: avdRootURL.appendingPathComponent("\(inst.id).ini"))
        diskCache[inst.id] = nil
        reload()
    }

    // MARK: Trash

    private var trashURL: URL { supportURL.appendingPathComponent("Trash") }

    func moveToTrash(_ inst: Instance) {
        guard !inst.running else { say(L("needOff"), bad: true); return }
        let fm = FileManager.default
        let box = trashURL.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000))-\(inst.id)")
        do {
            try fm.createDirectory(at: box, withIntermediateDirectories: true)
            // The folder keeps its name, so the box always says which device it holds.
            try fm.moveItem(at: inst.dir, to: box.appendingPathComponent("\(inst.id).avd"))
            try fm.removeItem(at: avdRootURL.appendingPathComponent("\(inst.id).ini"))
            diskCache[inst.id] = nil
            say(L("mTrashed", inst.displayName))
        } catch { say(L("mMoveFail", inst.displayName), bad: true) }
        reload()
    }

    private func readTrash() {
        let fm = FileManager.default
        trash = ((try? fm.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil)) ?? []).compactMap { box in
            guard let avd = (try? fm.contentsOfDirectory(at: box, includingPropertiesForKeys: nil))?.first(where: { $0.pathExtension == "avd" }),
                  let ms = Double(box.lastPathComponent.prefix(while: \.isNumber)) else { return nil }
            let cfg = parseIni(avd.appendingPathComponent("config.ini"))
            let id = avd.deletingPathExtension().lastPathComponent, img = imageOf(cfg)
            return TrashItem(url: box, avd: id, name: cfg["avd.ini.displayname"] ?? id, api: img.api, tag: img.tag,
                             width: Int(cfg["hw.lcd.width"] ?? "") ?? 1080, height: Int(cfg["hw.lcd.height"] ?? "") ?? 2400,
                             date: Date(timeIntervalSince1970: ms / 1000), systemID: systemID(avd))
        }.sorted { $0.date > $1.date }
    }

    func restore(_ t: TrashItem) {
        let fm = FileManager.default
        let id = uniqueID(from: t.avd)
        let dir = avdRootURL.appendingPathComponent("\(id).avd")
        do {
            try fm.moveItem(at: t.url.appendingPathComponent("\(t.avd).avd"), to: dir)
            if id != t.avd {
                // Its old name was taken meanwhile; a saved state names the old path.
                try? fm.removeItem(at: dir.appendingPathComponent("snapshots"))
                try editIni(dir.appendingPathComponent("config.ini"), set: ["AvdId": id])
            }
            try writeIni(id: id, dir: dir, api: t.api)
            try? fm.removeItem(at: t.url)
            say(L("mRestored", t.name))
        } catch { say(L("mMoveFail", t.name), bad: true) }
        reload()
    }

    func emptyTrash() {
        let boxes = trash.map(\.url)
        trash = []
        Task.detached {
            boxes.forEach { try? FileManager.default.removeItem(at: $0) }
            await MainActor.run { self.say(L("mEmptied")); self.readTrash() }
        }
    }

    private func writeIni(id: String, dir: URL, api: Int) throws {
        try "avd.ini.encoding=UTF-8\npath=\(dir.path)\npath.rel=avd/\(id).avd\ntarget=\(api == 37 ? "android-37.0" : "android-\(api)")\n"
            .write(to: avdRootURL.appendingPathComponent("\(id).ini"), atomically: true, encoding: .utf8)
    }

    // MARK: Tools for a running device

    /// Starts the device if it is off, waits for Android, then installs each file.
    func installAPKs(_ inst: Instance, _ files: [URL]) async {
        let apks = files.filter { $0.pathExtension.lowercased() == "apk" }
        guard !apks.isEmpty, !busy.contains(inst.id) else { return }
        busy.insert(inst.id); defer { busy.remove(inst.id) }
        if !inst.running, !launch(inst) { return }
        say(L("mWaitBoot", inst.displayName))
        guard let serial = await waitForBoot(inst.id) else { say(L("mStartFail", inst.displayName), bad: true); return }
        var good: [String] = []
        for f in apks {
            say(L("mInstalling", f.lastPathComponent))
            let r = await runTool(adbURL(), ["-s", serial, "install", "-r", f.path], timeout: 300)
            guard r.status == 0, r.output.contains("Success") else {
                // adb explains itself as "Failure [INSTALL_FAILED_…]".
                let why = r.output.range(of: "INSTALL_[A-Z_]+", options: .regularExpression).map { String(r.output[$0]) } ?? "adb \(r.status)"
                say(L("mInstallFail", f.lastPathComponent, why), bad: true); return
            }
            good.append(f.deletingPathExtension().lastPathComponent)
        }
        say(L("mInstalled", good.joined(separator: ", ")))
    }

    @discardableResult
    func screenshot(_ inst: Instance, to folder: URL? = nil) async -> URL? {
        guard !busy.contains(inst.id) else { return nil }
        busy.insert(inst.id); defer { busy.remove(inst.id) }
        guard let serial = await waitForBoot(inst.id, timeout: 30) else { say(L("mShotFail"), bad: true); return nil }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let dest = (folder ?? homeURL.appendingPathComponent("Desktop"))
            .appendingPathComponent("\(sanitizedID(inst.displayName)) \(df.string(from: Date())).png")
        // Straight to the Mac: on Android 12 screencap may not write to /sdcard.
        let r = await runTool(URL(fileURLWithPath: "/bin/sh"),
                              ["-c", "\"$1\" -s \"$2\" exec-out screencap -p > \"$3\"", "sh", adbURL().path, serial, dest.path], timeout: 30)
        let png = (try? Data(contentsOf: dest))?.starts(with: [0x89, 0x50, 0x4E, 0x47]) ?? false
        guard r.status == 0, png else {
            try? FileManager.default.removeItem(at: dest)
            say(L("mShotFail"), bad: true); return nil
        }
        say(L("mShot"))
        return dest
    }

    // MARK: Android versions on disk

    func users(api: Int, tag: String) -> Int {
        instances.filter { $0.system == nil && $0.api == api && $0.kind.tag == tag }.count + trash.filter { $0.api == api && $0.tag == tag }.count
    }

    func removeImage(api: Int, kind: Kind) {
        guard users(api: api, tag: kind.tag) == 0 else { say(L("inUse"), bad: true); return }
        do {
            try FileManager.default.trashItem(at: imageDir(api: api, tag: kind.tag), resultingItemURL: nil)
            say(L("mImgGone", "Android \(versionName(api))"))
        } catch { say(L("mMoveFail", "Android \(versionName(api))"), bad: true) }
    }

    func users(_ s: InstalledSystem) -> Int {
        instances.filter { $0.system?.id == s.id }.count + trash.filter { $0.systemID == s.id }.count
    }

    func removeSystem(_ s: InstalledSystem) {
        guard users(s) == 0 else { say(L("inUse"), bad: true); return }
        do { try FileManager.default.trashItem(at: s.dir, resultingItemURL: nil); say(L("mImgGone", s.name)) }
        catch { say(L("mMoveFail", s.name), bad: true) }
        reload()
    }

    func download(version: AndroidVersion, kind: Kind) async {
        guard !jobRunning else { return }
        begin("\(version.title) · \(kind == .root ? "Root" : "Play Store")"); defer { jobRunning = false }
        jobFailed = !(await fetchImage(version: version, kind: kind))
        if !jobFailed { log(L("done")) }
        objectWillChange.send()
    }

    private func begin(_ title: String) { jobTitle = title; progress = []; percent = nil; jobRunning = true; jobFailed = false }

    private func fetchImage(version: AndroidVersion, kind: Kind) async -> Bool {
        if imageInstalled(api: version.api, kind: kind) { return true }
        return await fetchPackage("system-images;android-\(version.api);\(kind.tag);arm64-v8a", check: imageDir(api: version.api, tag: kind.tag))
    }

    private func fetchPackage(_ pkg: String, check dir: URL) async -> Bool {
        log("Downloading \(pkg). This happens once per version.")
        _ = await runTool(sdkManagerURL, ["--sdk_root=\(sdkURL.path)", "--licenses"], stdin: String(repeating: "y\n", count: 30))
        let r = await runTool(sdkManagerURL, ["--sdk_root=\(sdkURL.path)", pkg]) { line in
            Task { @MainActor in self.log(line) }
        }
        percent = nil
        guard r.status == 0, FileManager.default.fileExists(atPath: dir.appendingPathComponent("system.img").path) else { log("Download failed."); return false }
        return true
    }

    private func uniqueID(from base: String) -> String {
        let existing = Set(instances.map(\.id))
        var n = 2
        var candidate = sanitizedID(base)
        while existing.contains(candidate) { candidate = "\(sanitizedID(base))_\(n)"; n += 1 }
        return candidate
    }

    /// A clone is a full independent device, so the same Android version can run
    /// several times at once. The copy is an APFS clone (`cp -c`): instant, and
    /// it only costs disk for what each copy later changes.
    func clone(_ inst: Instance, count: Int) async {
        for _ in 1...max(1, count) {
            let newID = uniqueID(from: inst.id)
            let newDir = avdRootURL.appendingPathComponent("\(newID).avd")
            let r = await runTool(URL(fileURLWithPath: "/bin/cp"), ["-c", "-R", inst.dir.path, newDir.path])
            guard r.status == 0 else { say(L("mCloneFail", inst.displayName), bad: true); return }
            let fm = FileManager.default
            // Locks and quick-boot state belong to the original; a copy must not
            // inherit either. Its first start is a cold boot.
            if let items = try? fm.contentsOfDirectory(at: newDir, includingPropertiesForKeys: nil) {
                for u in items where u.lastPathComponent.hasSuffix(".lock")
                    || u.lastPathComponent == "snapshots" || u.lastPathComponent == "hardware-qemu.ini"
                    || u.lastPathComponent == "multiinstance.lock" { try? fm.removeItem(at: u) }
            }
            let taken = Set(instances.map(\.displayName))
            let name = (2...).lazy.map { "\(inst.displayName) #\($0)" }.first { !taken.contains($0) }!
            try? editIni(newDir.appendingPathComponent("config.ini"),
                         set: ["AvdId": newID, "avd.ini.displayname": name])
            try? writeIni(id: newID, dir: newDir, api: inst.api)
            reload()
        }
        say(L("mCloned", count))
    }

    func apply(_ inst: Instance, name: String, ram: Int, cores: Int, resolution: Resolution) {
        guard !inst.running else { say(L("needOff"), bad: true); return }
        do {
            // A device skin pins the window to its own size, so drop it when the
            // resolution changes and let the framebuffer set the window.
            try editIni(inst.dir.appendingPathComponent("config.ini"),
                        set: ["avd.ini.displayname": name,
                              "hw.ramSize": String(ram), "hw.cpu.ncore": String(cores),
                              "hw.lcd.width": String(resolution.width),
                              "hw.lcd.height": String(resolution.height),
                              "hw.lcd.density": String(resolution.density),
                              "showDeviceFrame": "no"],
                        remove: ["skin.name", "skin.path"])
            say(L("mSaved"))
        } catch { say(L("mSaveFail"), bad: true) }
        reload()
    }

    // MARK: New instance (with download when the image is missing)

    private func log(_ s: String) {
        // sdkmanager redraws "[====   ] 34% Downloading…" many times a second: that is
        // the bar, not a line of the log.
        if s.hasPrefix("["), let m = s.range(of: "[0-9]+(?=%)", options: .regularExpression), let p = Double(s[m]) {
            if percent != p { percent = p }
            return
        }
        progress.append(s); if progress.count > 400 { progress.removeFirst(100) }
    }

    private func adbURL() -> URL { sdkURL.appendingPathComponent("platform-tools/adb") }

    /// The adb serial of the running emulator that is AVD `id`, once it has booted.
    private func waitForBoot(_ id: String, timeout: TimeInterval = 360) async -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let listing = await runTool(adbURL(), ["devices"]).output
            // With the Magisk ramdisk, adbd restarts early in boot and the host's
            // adb server is left holding a dead "offline" connection to a device
            // that is in fact running. Reconnecting is what brings it back.
            if listing.contains("\toffline") { _ = await runTool(adbURL(), ["reconnect", "offline"]) }
            let devs = listing.split(separator: "\n").dropFirst()
                .compactMap { $0.contains("\tdevice") ? String($0.split(separator: "\t")[0]) : nil }
            for s in devs where s.hasPrefix("emulator-") {
                // The reply is "<name>\r\nOK\r\n". Swift treats "\r\n" as ONE character,
                // so splitting on "\n" never splits it and the name never matched.
                let name = await runTool(adbURL(), ["-s", s, "emu", "avd", "name"]).output
                    .split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard name == id else { continue }
                let done = await runTool(adbURL(), ["-s", s, "shell", "getprop", "sys.boot_completed"]).output
                if done.trimmingCharacters(in: .whitespacesAndNewlines) == "1" { return s }
            }
            try? await Task.sleep(for: .seconds(3))
        }
        return nil
    }

    /// Google's Android knows the emulator's own network; other systems have to be told.
    /// They remember it afterwards.
    private func joinWiFi(_ id: String) async {
        guard let serial = await waitForBoot(id) else { return }
        for _ in 0..<10 {
            if await runTool(adbURL(), ["-s", serial, "shell", "cmd", "wifi", "status"], timeout: 15).output.contains("connected to") { return }
            _ = await runTool(adbURL(), ["-s", serial, "shell", "cmd", "wifi", "connect-network", "AndroidWifi", "open"], timeout: 15)
            // Android 13 keeps that command for root; a suggestion is open to everyone.
            _ = await runTool(adbURL(), ["-s", serial, "shell", "cmd", "wifi", "add-suggestion", "AndroidWifi", "open"], timeout: 15)
            try? await Task.sleep(for: .seconds(8))
        }
    }

    private func runningPID(_ id: String) async -> Int32? {
        let out = await runTool(URL(fileURLWithPath: "/bin/ps"), ["-Ao", "pid=,command="]).output
        for line in out.split(separator: "\n") where line.contains("qemu-system-aarch64") {
            let t = line.split(separator: " ", omittingEmptySubsequences: true)
            if let i = t.firstIndex(of: "-avd"), i + 1 < t.count, t[i + 1] == id, let pid = Int32(t[0]) { return pid }
        }
        return nil
    }

    private func waitStopped(_ id: String, timeout: TimeInterval = 90) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await runningPID(id) == nil { return true }
            try? await Task.sleep(for: .seconds(2))
        }
        return false
    }

    private func stopAndWait(_ id: String) async {
        if let pid = await runningPID(id) { kill(pid, SIGTERM) }
        if !(await waitStopped(id)), let pid = await runningPID(id) { kill(pid, SIGKILL); _ = await waitStopped(id, timeout: 15) }
        reload()
    }

    /// rootAVD writes next to itself, and a signed app bundle must stay untouched,
    /// so it runs from a working copy.
    private func rootAVDWorkdir() -> URL? {
        let fm = FileManager.default
        let work = supportURL.appendingPathComponent("rootAVD")
        if fm.fileExists(atPath: work.appendingPathComponent("rootAVD.sh").path) { return work }
        guard let res = Bundle.main.resourceURL?.appendingPathComponent("rootAVD"),
              fm.fileExists(atPath: res.appendingPathComponent("rootAVD.sh").path) else { return nil }
        try? fm.createDirectory(at: work.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? fm.copyItem(at: res, to: work)) != nil ? work : nil
    }

    /// Gives a new Play Store device root. The root boot image is made once per
    /// Android version; after that, each device only needs the Magisk app inside.
    private func makeRooted(id: String, api: Int) async -> Bool {
        let fm = FileManager.default
        let imgDir = imageDir(api: api, tag: Kind.playStore.tag)
        let plain = imgDir.appendingPathComponent("ramdisk.img")
        let backup = imgDir.appendingPathComponent("ramdisk.img.backup")
        let dir = avdRootURL.appendingPathComponent("\(id).avd")
        guard let work = rootAVDWorkdir() else { log("rootAVD files are missing from the app."); return false }
        reload()
        guard let inst = instances.first(where: { $0.id == id }) else { return false }

        var createdRamdisk = false
        if !magiskReady(api: api) {
            log("First root for Android \(versionName(api)): patching its boot image with Magisk (about 2–3 minutes).")
            log("Only Android 12 has been verified; the result is checked at the end.")
            let orig = imgDir.appendingPathComponent("ramdisk.img.orig-backup")
            if !fm.fileExists(atPath: orig.path) { try? fm.copyItem(at: plain, to: orig) }

            log("Booting the new device once…")
            guard launch(inst, extra: ["-no-snapshot"]), let serial = await waitForBoot(id) else {
                log("The device did not boot."); await stopAndWait(id); return false
            }
            log("Running rootAVD on \(serial)…")
            let r = await runTool(URL(fileURLWithPath: "/bin/bash"),
                                  ["rootAVD.sh", "system-images/android-\(api)/\(Kind.playStore.tag)/arm64-v8a/ramdisk.img"],
                                  stdin: "\n\n\n", cwd: work, env: ["ANDROID_SERIAL": serial]) { line in
                Task { @MainActor in self.log(line) }
            }
            log("rootAVD finished (exit \(r.status)). Waiting for the device to shut down…")
            await stopAndWait(id)

            let patchedSize = (try? fm.attributesOfItem(atPath: plain.path)[.size] as? Int) ?? 0
            let originalSize = (try? fm.attributesOfItem(atPath: backup.path)[.size] as? Int) ?? 0
            guard r.status == 0, originalSize > 0, patchedSize != originalSize else {
                log("rootAVD did not produce a patched boot image."); return false
            }
            // Keep root out of the shared image: patched one gets its own name and
            // the untouched ramdisk goes back.
            do {
                try? fm.removeItem(at: magiskRamdiskURL(api: api))
                try fm.moveItem(at: plain, to: magiskRamdiskURL(api: api))
                try fm.copyItem(at: backup, to: plain)
            } catch { log("Could not arrange the boot images: \(error)"); return false }
            createdRamdisk = true
            log("Root boot image saved (\(patchedSize) bytes).")
        } else {
            log("The root boot image for Android \(versionName(api)) already exists.")
        }

        fm.createFile(atPath: rootFlagURL(dir).path, contents: Data())
        reload()
        guard let rooted = instances.first(where: { $0.id == id }), rooted.kind == .playStoreRoot else { return false }

        // Boot with the root image and finish Magisk's own setup. Verified by
        // hand on a fresh device: the app needs its "additional setup" (one
        // reboot), and `adb shell` is refused until its Superuser entry is on.
        log("Booting with root to set up Magisk…")
        guard launch(rooted, extra: ["-no-snapshot"]), var serial = await waitForBoot(id) else {
            log("The rooted device did not boot."); await stopAndWait(id); return false
        }
        let have = await runTool(adbURL(), ["-s", serial, "shell", "pm", "list", "packages", "com.topjohnwu.magisk"]).output
        if !have.contains("com.topjohnwu.magisk") {
            log("Installing the Magisk app…")
            _ = await runTool(adbURL(), ["-s", serial, "install", "-r", work.appendingPathComponent("Apps/Magisk.apk").path], timeout: 120)
        }

        func openMagisk() async {
            _ = await runTool(adbURL(), ["-s", serial, "shell", "am", "start", "-n", "com.topjohnwu.magisk/.ui.MainActivity"])
        }
        func suAnswer() async -> String {
            await runTool(adbURL(), ["-s", serial, "shell", "su", "-c", "id"], timeout: 15).output
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        await openMagisk()
        if await tap(serial, text: "OK", attempts: 8) {
            log("Magisk asked for additional setup; accepted. The device is rebooting…")
            try? await Task.sleep(for: .seconds(15))
            guard let again = await waitForBoot(id) else { log("It did not come back after the setup reboot."); await stopAndWait(id); return false }
            serial = again
            try? await Task.sleep(for: .seconds(8))
        }

        // The first `su` from adb is refused, and that is what makes Magisk list
        // the Shell entry — switched off. Turn it on.
        var answer = await suAnswer()
        if !answer.contains("uid=0") {
            log("Allowing the adb shell in Magisk's Superuser list…")
            await openMagisk()
            _ = await tap(serial, text: "Superuser", attempts: 6, lowest: true)
            _ = await tapSwitch(serial, attempts: 6)
            try? await Task.sleep(for: .seconds(2))
            answer = await suAnswer()
        }
        let ok = answer.contains("uid=0")
        log(ok ? "Root check passed: \(answer)" : "Root check FAILED. su said: \(answer.isEmpty ? "(nothing)" : answer)")
        await stopAndWait(id)
        if !ok {
            // Do not leave a device labelled "Root" that is not, nor a boot image
            // that does not work for this Android version.
            try? fm.removeItem(at: rootFlagURL(dir))
            if createdRamdisk { try? fm.removeItem(at: magiskRamdiskURL(api: api)) }
            log("Root did not work on Android \(versionName(api)). The device was kept as a plain Play Store device"
                + (createdRamdisk ? " and the unusable root image was removed." : "."))
            log("For root on this version, create a device of type Root instead.")
            reload()
        }
        return ok
    }

    // MARK: Driving the guest's screen (for Magisk's own dialogs)

    private struct UINode { let text: String; let checkable: Bool; let cx: Int; let cy: Int }

    private func uiNodes(_ serial: String) async -> [UINode] {
        _ = await runTool(adbURL(), ["-s", serial, "shell", "uiautomator", "dump", "/sdcard/ui.xml"], timeout: 25)
        let xml = await runTool(adbURL(), ["-s", serial, "shell", "cat", "/sdcard/ui.xml"]).output
        guard let node = try? NSRegularExpression(pattern: "<node[^>]*>"),
              let text = try? NSRegularExpression(pattern: "text=\"([^\"]*)\""),
              let chk = try? NSRegularExpression(pattern: "checkable=\"(true|false)\""),
              let bnd = try? NSRegularExpression(pattern: "bounds=\"\\[(\\d+),(\\d+)\\]\\[(\\d+),(\\d+)\\]\"") else { return [] }
        let ns = xml as NSString
        return node.matches(in: xml, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            let n = ns.substring(with: m.range) as NSString
            let full = NSRange(location: 0, length: n.length)
            guard let b = bnd.firstMatch(in: n as String, range: full) else { return nil }
            func g(_ r: NSTextCheckingResult, _ i: Int) -> String { n.substring(with: r.range(at: i)) }
            let nums = (1...4).compactMap { Int(g(b, $0)) }
            guard nums.count == 4 else { return nil }
            let t = text.firstMatch(in: n as String, range: full).map { g($0, 1) } ?? ""
            let c = chk.firstMatch(in: n as String, range: full).map { g($0, 1) == "true" } ?? false
            return UINode(text: t, checkable: c, cx: (nums[0] + nums[2]) / 2, cy: (nums[1] + nums[3]) / 2)
        }
    }

    /// Taps the node whose text is exactly `text`. `lowest` picks the bottom-most
    /// match, which is the tab bar rather than a screen title of the same name.
    private func tap(_ serial: String, text: String, attempts: Int, lowest: Bool = false) async -> Bool {
        for _ in 0..<attempts {
            let hits = await uiNodes(serial).filter { $0.text == text }
            if let hit = lowest ? hits.max(by: { $0.cy < $1.cy }) : hits.first {
                _ = await runTool(adbURL(), ["-s", serial, "shell", "input", "tap", "\(hit.cx)", "\(hit.cy)"])
                try? await Task.sleep(for: .seconds(2))
                return true
            }
            try? await Task.sleep(for: .seconds(2))
        }
        return false
    }

    private func tapSwitch(_ serial: String, attempts: Int) async -> Bool {
        for _ in 0..<attempts {
            if let sw = await uiNodes(serial).first(where: { $0.checkable }) {
                _ = await runTool(adbURL(), ["-s", serial, "shell", "input", "tap", "\(sw.cx)", "\(sw.cy)"])
                return true
            }
            try? await Task.sleep(for: .seconds(2))
        }
        return false
    }

    func create(version: AndroidVersion, kind: Kind, name: String, ram: Int, cores: Int, resolution: Resolution, count: Int = 1) async {
        guard !jobRunning else { return }
        begin("\(version.title) · \(kind.rawValue)")
        defer { jobRunning = false }

        let pkg = "system-images;android-\(version.api);\(kind.tag);arm64-v8a"
        guard await fetchImage(version: version, kind: kind) else { jobFailed = true; return }

        guard let id = await makeDevice(pkg: pkg, name: name.isEmpty ? version.title : name, ram: ram, cores: cores, resolution: resolution) else { jobFailed = true; return }

        if kind == .playStoreRoot, !(await makeRooted(id: id, api: version.api)) { jobFailed = true; reload(); return }
        reload()
        if count > 1, let first = instances.first(where: { $0.id == id }) {
            log("Making \(count - 1) more…")
            await clone(first, count: count - 1)
        }
        log(L("done"))
    }

    /// Creates the device and writes its settings; returns its id.
    private func makeDevice(pkg: String, name: String, ram: Int, cores: Int, resolution: Resolution, system: InstalledSystem? = nil) async -> String? {
        let id = uniqueID(from: name)
        log("Creating device \(id)…")
        let r = await runTool(avdManagerURL, ["create", "avd", "-n", id, "-k", pkg, "-d", "pixel_6", "--force"], stdin: "no\n")
        guard r.status == 0 else { log(r.output); return nil }
        let dir = avdRootURL.appendingPathComponent("\(id).avd")
        do {
            try editIni(dir.appendingPathComponent("config.ini"),
                        set: ["avd.ini.displayname": name,
                              "hw.ramSize": String(ram), "hw.cpu.ncore": String(cores),
                              "hw.keyboard": "yes", "hw.gpu.enabled": "yes",
                              "hw.lcd.width": String(resolution.width),
                              "hw.lcd.height": String(resolution.height),
                              "hw.lcd.density": String(resolution.density),
                              "showDeviceFrame": "no"],
                        remove: ["skin.name", "skin.path"])
            if let system { try system.id.write(to: systemFlagURL(dir), atomically: true, encoding: .utf8) }
        } catch { log("Could not write settings: \(error)"); return nil }
        return id
    }

    // MARK: Other systems

    enum SystemSource { case ready(InstalledSystem), build(SystemBuild), file(URL, MakerSystem, api: Int) }

    func create(system source: SystemSource, name: String, ram: Int, cores: Int, resolution: Resolution, count: Int = 1) async {
        guard !jobRunning else { return }
        let api: Int
        switch source {
        case .ready(let s): api = s.api; begin(s.name)
        case .build(let b): api = b.api; begin(b.name)
        case .file(_, let m, let a): api = a; begin("\(m.name) · Android \(versionName(a))")
        }
        defer { jobRunning = false; percent = nil; reload() }
        do {
            let pkg = "system-images;\(basePath(api));default;arm64-v8a"
            if !FileManager.default.fileExists(atPath: baseDir(api).appendingPathComponent("system.img").path) {
                guard await fetchPackage(pkg, check: baseDir(api)) else { throw SetupError("Google's base for this Android version did not download.") }
            }
            var sys: InstalledSystem
            switch source {
            case .ready(let s): sys = s
            case .build(let b):
                sys = InstalledSystem(id: b.id, name: b.name, api: b.api, short: "L", family: "LineageOS", starts: true)
                if !systems.contains(where: { $0.id == b.id }) {
                    let file = try await fetch(b)
                    log("Putting \(b.name) into the emulator image…")
                    try await SystemImage.build(sys, base: baseDir(api), file: file)
                    try? FileManager.default.removeItem(at: file)
                }
            case .file(let file, let m, let a):
                let base = sanitizedID("\(m.name)-\(versionName(a))"), taken = Set(systems.map(\.id))
                let id = taken.contains(base) ? (2...).lazy.map { "\(base)-\($0)" }.first { !taken.contains($0) }! : base
                sys = InstalledSystem(id: id, name: "\(m.name) \(versionName(a))\(id == base ? "" : " #" + id.split(separator: "-").last!)", api: a, short: m.short, family: m.name)
                log("Putting \(file.lastPathComponent) into the emulator image…")
                try await SystemImage.build(sys, base: baseDir(api), file: file)
            }
            systems = installedSystems()
            guard let id = await makeDevice(pkg: pkg, name: name.isEmpty ? sys.name : name, ram: ram, cores: cores, resolution: resolution, system: sys) else {
                throw SetupError("The device was not created.")
            }
            reload()
            guard let inst = instances.first(where: { $0.id == id }) else { throw SetupError("The device was not created.") }
            if count > 1 { log("Making \(count - 1) more…"); await clone(inst, count: count - 1) }
            if sys.starts != true {
                // Nobody has tried this file in the emulator, so find out now.
                log("First start, to see whether this system works here (up to 5 minutes)…")
                let up = launch(inst) ? await waitForBoot(id, timeout: 300) : nil
                sys.starts = up != nil
                try? sys.save(in: sys.dir)
                if up == nil { await stopAndWait(id); throw SetupError(L("sysNoStart", sys.name)) }
            }
            log(L("done"))
        } catch { log(error.localizedDescription); jobFailed = true }
    }

    /// Downloads with resume: these servers often break a connection off half-way.
    private func fetch(_ b: SystemBuild) async throws -> URL {
        let fm = FileManager.default, dir = systemsURL.appendingPathComponent(".downloads")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let first = b.urls.first else { throw SetupError("No address for \(b.name).") }
        let file = dir.appendingPathComponent("\(b.id).\(first.pathExtension)")
        func size() -> Double { ((try? fm.attributesOfItem(atPath: file.path))?[.size] as? Double) ?? 0 }
        let watch = Task { while !Task.isCancelled { percent = min(99, size() / (b.gb * 1e9) * 100); try? await Task.sleep(for: .seconds(1)) } }
        defer { watch.cancel(); percent = nil }
        for url in b.urls {
            log("Downloading \(url.lastPathComponent) from \(url.host() ?? "")…")
            var stuck = 0
            while stuck < 4 {
                let before = size()
                let r = await runTool(URL(fileURLWithPath: "/usr/bin/curl"),
                                      ["-fL", "-sS", "-C", "-", "--connect-timeout", "20", "--speed-limit", "1000", "--speed-time", "60", "-o", file.path, url.absoluteString])
                // 22 on a file that has begun: the server has nothing after what is here.
                if r.status == 0 || (r.status == 22 && before > 0) { break }
                stuck = size() > before ? 0 : stuck + 1
                log("The connection broke off, going on from \(bytes(Int64(size()))).")
                try? await Task.sleep(for: .seconds(2))
            }
            guard stuck < 4 else { continue }
            log("Checking the file…")
            let sum = await runTool(URL(fileURLWithPath: "/usr/bin/shasum"), ["-a", "256", file.path]).output.prefix(64)
            if sum == b.sha256 { return file }
            log("The file is not the expected one.")
            try? fm.removeItem(at: file)
        }
        throw SetupError("\(b.name) did not download.")
    }
}
