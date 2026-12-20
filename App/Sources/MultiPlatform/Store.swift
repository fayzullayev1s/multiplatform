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
            if ProcessInfo.processInfo.environment["MULTIPLATFORM_KERNEL"] != nil { args.append("-show-kernel") }      // for the self-test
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
            if FileManager.default.fileExists(atPath: magiskKernelURL(api: inst.api).path) { args += ["-kernel", magiskKernelURL(api: inst.api).path] }
        case .playStore: break
        }
        args += extra
        // After the emulator itself crashed once, its next start waits in a hidden window that asks whether to send the crash
        // report to Google ("Showing crashdialog to get consent") and the device never boots. Nothing is sent here anyway
        // (-no-metrics), so the waiting reports go first: the same as answering "don't send". (-crash_report_mode is refused.)
        let crashes = URL(fileURLWithPath: "/tmp/android-\(NSUserName())")
        for db in (try? FileManager.default.contentsOfDirectory(at: crashes, includingPropertiesForKeys: nil)) ?? [] where db.lastPathComponent.hasPrefix("emu-crash-") {
            for part in ["new", "pending", "completed"] {
                let dir = db.appendingPathComponent(part)
                for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.pathExtension == "dmp" || f.pathExtension == "meta" {
                    try? FileManager.default.removeItem(at: f)
                }
            }
        }

        let log = logsURL.appendingPathComponent("MultiPlatform-\(inst.id).log")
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
            if inst.system != nil { let maker = makerSystems.contains { $0.name == inst.system?.family }; Task { await joinWiFi(inst.id, maker: maker) } }
            return true
        } catch { say(L("mStartFail", inst.displayName), bad: true); return false }
    }

    func stop(_ inst: Instance) {
        // SIGTERM lets the emulator save its quick-boot snapshot and exit.
        guard let pid = inst.pid else { return }
        kill(pid, SIGTERM)
        say(L("mStopping", inst.displayName))
        // One UI 14 can hang while the snapshot is saved: after a minute the emulator is stopped for good.
        let id = inst.id
        Task {
            if !(await waitStopped(id, timeout: 60)), let left = await runningPID(id), left == pid { kill(pid, SIGKILL); _ = await waitStopped(id, timeout: 15) }
            if notice == L("mStopping", inst.displayName) { say(L("aiOff", inst.displayName)) }
            reload()
        }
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
    @discardableResult
    func installAPKs(_ inst: Instance, _ files: [URL]) async -> Bool {
        let apks = files.filter { $0.pathExtension.lowercased() == "apk" }
        guard !apks.isEmpty, !busy.contains(inst.id) else { return false }
        busy.insert(inst.id); defer { busy.remove(inst.id) }
        if !inst.running, !launch(inst) { return false }
        say(L("mWaitBoot", inst.displayName))
        guard let serial = await waitForBoot(inst.id) else { say(L("mStartFail", inst.displayName), bad: true); return false }
        var good: [String] = []
        for f in apks {
            say(L("mInstalling", f.lastPathComponent))
            let r = await runTool(adbURL(), ["-s", serial, "install", "-r", f.path], timeout: 300)
            guard r.status == 0, r.output.contains("Success") else {
                // adb explains itself as "Failure [INSTALL_FAILED_…]".
                let why = r.output.range(of: "INSTALL_[A-Z_]+", options: .regularExpression).map { String(r.output[$0]) } ?? "adb \(r.status)"
                say(L("mInstallFail", f.lastPathComponent, why), bad: true); return false
            }
            good.append(f.deletingPathExtension().lastPathComponent)
        }
        say(L("mInstalled", good.joined(separator: ", ")))
        return true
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
        if folder == nil { say(L("mShot")) }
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
        log(L("jDown", pkg))
        _ = await runTool(sdkManagerURL, ["--sdk_root=\(sdkURL.path)", "--licenses"], stdin: String(repeating: "y\n", count: 30))
        let r = await runTool(sdkManagerURL, ["--sdk_root=\(sdkURL.path)", pkg]) { line in
            Task { @MainActor in self.log(line) }
        }
        percent = nil
        guard r.status == 0, FileManager.default.fileExists(atPath: dir.appendingPathComponent("system.img").path) else { log(L("eDownload")); return false }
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

    /// For the AI: true once Android has started; false if the emulator quits or six minutes pass.
    func ready(_ id: String) async -> Bool {
        for n in 0..<36 {
            if await waitForBoot(id, timeout: 10) != nil { return true }
            if n > 0, await runningPID(id) == nil { return false }
        }
        return false
    }
    func off(_ id: String) async -> Bool {
        let gone = await waitStopped(id, timeout: 80)
        if gone, let i = instances.firstIndex(where: { $0.id == id }) { instances[i].running = false; instances[i].pid = nil }
        return gone
    }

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

    /// For the self-test only: what a system that did not start says about itself.
    private func keepLogcat(_ id: String) async {
        guard ProcessInfo.processInfo.environment["MULTIPLATFORM_KERNEL"] != nil else { return }
        for s in await runTool(adbURL(), ["devices"]).output.split(whereSeparator: \.isNewline).filter({ $0.hasSuffix("\tdevice") }).map({ String($0.split(separator: "\t")[0]) }) {
            guard await runTool(adbURL(), ["-s", s, "emu", "avd", "name"], timeout: 15).output.hasPrefix(id) else { continue }
            let t = await runTool(adbURL(), ["-s", s, "shell", "logcat", "-d", "-b", "main,system,crash", "-t", "8000"], timeout: 60).output
            try? t.write(to: supportURL.appendingPathComponent("failed.logcat"), atomically: true, encoding: .utf8)
        }
    }

    /// Google's Android knows the emulator's own network; other systems have to be told.
    /// They remember it afterwards.
    /// Makers' systems without a Wi-Fi part (Nothing OS 15) have only the emulator's mobile
    /// link (eth0 as "radio"); their data switch is off until it is turned on, so `svc data enable`
    /// is run once the system has booted (harmless where Wi-Fi works).
    private func joinWiFi(_ id: String, maker: Bool = false) async {
        guard let serial = await waitForBoot(id) else { return }
        if maker {
            _ = await runTool(adbURL(), ["-s", serial, "shell", "svc", "data", "enable"], timeout: 15)
            // Some makers' first-start wizards hang here and leave a black screen: count the
            // phone as set up and show the home screen. Factory-test apps that keep crashing are switched off.
            _ = await runTool(adbURL(), ["-s", serial, "shell", "settings put global device_provisioned 1; settings put secure user_setup_complete 1; pm disable-user --user 0 com.google.android.setupwizard; pm disable-user --user 0 com.transsion.tranfacmode; for p in com.xiaomi.finddevice com.nothing.factorytool com.mediatek.engineermode com.vivo.setupwizard com.vivo.fingerprintui com.hihonor.hnstartupguide com.hihonor.hiview com.sec.android.app.SecSetupWizard com.bbk.iqoo.logsystem; do pm disable-user --user 0 $p; done; am start -a android.intent.action.MAIN -c android.intent.category.HOME"], timeout: 20)
            // Play Protect asks "Send app for a security check?" for each app installed from the Mac (Nothing OS 16), which stops
            // the install until someone answers; apps installed through adb are not checked.
            _ = await runTool(adbURL(), ["-s", serial, "shell", "settings put global verifier_verify_adb_installs 0; settings put global package_verifier_user_consent -1"], timeout: 15)
            // Nothing OS 13 names its default hotspot after the device name; a long name gives more than 32 bytes, and the
            // Wi-Fi service stops system_server each time someone asks for the hotspot settings. The name gets shorter.
            _ = await runTool(adbURL(), ["-s", serial, "shell", "n=$(settings get global device_name); [ ${#n} -gt 24 ] && settings put global device_name \"${n:0:24}\""], timeout: 15)
            // Systems whose parts do not all match the emulator's (One UI 14, HyperOS 16) say "There's an internal problem with
            // your device" on every start; its OK button gets pressed.
            let ui = await runTool(adbURL(), ["-s", serial, "shell", "uiautomator dump /sdcard/mp-ui.xml >/dev/null; cat /sdcard/mp-ui.xml"], timeout: 20).output
            if ui.contains("internal problem"), let rx = try? NSRegularExpression(pattern: "text=\"(OK|ОК)\"[^>]*?bounds=\"\\[(\\d+),(\\d+)\\]\\[(\\d+),(\\d+)\\]\""),
               let m = rx.firstMatch(in: ui, range: NSRange(ui.startIndex..., in: ui)) {
                let n = (2...5).map { Int((ui as NSString).substring(with: m.range(at: $0))) ?? 0 }
                _ = await runTool(adbURL(), ["-s", serial, "shell", "input", "tap", "\((n[0] + n[2]) / 2)", "\((n[1] + n[3]) / 2)"], timeout: 15)
            }
        }
        for _ in 0..<10 {
            let status = await runTool(adbURL(), ["-s", serial, "shell", "cmd", "wifi", "status"], timeout: 15).output
            if status.contains("connected to") { return }
            // Some makers' systems start with Wi-Fi switched off.
            if status.contains("Wifi is disabled") { _ = await runTool(adbURL(), ["-s", serial, "shell", "svc", "wifi", "enable"], timeout: 15) }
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
        // reload() keeps the old "running" until `ps` has answered, and launch() refuses a running device: the next start, right
        // after this one, was refused ("The rooted device did not boot").
        if await runningPID(id) == nil, let i = instances.firstIndex(where: { $0.id == id }) { instances[i].running = false; instances[i].pid = nil }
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
            log("The result is checked at the end.")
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
            guard makeMagiskKernel(api: api) else { log("Could not prepare the kernel."); try? fm.removeItem(at: magiskRamdiskURL(api: api)); return false }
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
        // Magisk itself puts in a stub of its app soon after the boot, at a moment of its own, also over the full app; the stub only asks
        // to download the rest ("Upgrade to full Magisk"). So the full app is put in again at each try below.
        let apk = work.appendingPathComponent("Apps/Magisk.apk").path
        func installMagisk() async {
            let put = await runTool(adbURL(), ["-s", serial, "install", "-r", apk], timeout: 120)
            if put.output.contains("Success") { return }
            log("The Magisk app was not installed: \(put.output.trimmingCharacters(in: .whitespacesAndNewlines).suffix(150))")
            _ = await runTool(adbURL(), ["-s", serial, "uninstall", "com.topjohnwu.magisk"], timeout: 60)
            _ = await runTool(adbURL(), ["-s", serial, "install", "-r", apk], timeout: 120)
        }
        /// Presses OK of "additional setup". Nil: it is the stub that is open.
        func acceptSetup(attempts: Int) async -> Bool? {
            for _ in 0..<attempts {
                let nodes = await uiNodes(serial)
                if nodes.contains(where: { $0.text.hasPrefix("Upgrade to full Magisk") }) { return nil }
                if nodes.contains(where: { $0.text == "Superuser" }) { return false }       // set up already
                // Android 9: "needs to reflash Magisk" on every start (there is no boot partition to flash); root works without it.
                if nodes.contains(where: { $0.text.contains("reflash") }) { _ = await tap(serial, text: "Cancel", attempts: 2); return false }
                if nodes.contains(where: { $0.text == "OK" }), await tap(serial, text: "OK", attempts: 2) { return true }
                try? await Task.sleep(for: .seconds(2))
            }
            return false
        }
        log("Installing the Magisk app…")

        func openMagisk() async {
            _ = await runTool(adbURL(), ["-s", serial, "shell", "am", "start", "-n", "com.topjohnwu.magisk/.ui.MainActivity"])
        }
        /// What `su` says. Magisk may ask on the screen first; its "Grant" is pressed meanwhile.
        func suAnswer() async -> String {
            let s = serial
            async let said = runTool(adbURL(), ["-s", s, "shell", "su", "-c", "id"], timeout: 15).output
            for _ in 0..<3 {
                if await tap(s, text: "Grant", attempts: 1) { break }
            }
            return await said.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// For the self-test (MULTIPLATFORM_SNAP): what the screen shows at this step.
        func snap(_ step: String) async {
            guard ProcessInfo.processInfo.environment["MULTIPLATFORM_SNAP"] != nil else { return }
            _ = await runTool(adbURL(), ["-s", serial, "shell", "screencap -p /sdcard/s.png; uiautomator dump /sdcard/s.xml"], timeout: 30)
            for e in ["png", "xml"] { _ = await runTool(adbURL(), ["-s", serial, "pull", "/sdcard/s.\(e)", supportURL.appendingPathComponent("root-\(api)-\(step).\(e)").path], timeout: 30) }
        }

        // The app looks for Magisk only when it starts. Opened too soon after the boot it says "Installed: N/A" and has no
        // Superuser list (Android 11), so it is closed and opened again, a few times if need be.
        var answer = ""
        for round in 1...5 {
            if round > 1 { _ = await runTool(adbURL(), ["-s", serial, "shell", "am", "force-stop", "com.topjohnwu.magisk"], timeout: 20) }
            await installMagisk()
            // Android 13 and newer: the question about notifications would lie over the app (older ones refuse the command, harmlessly).
            _ = await runTool(adbURL(), ["-s", serial, "shell", "pm", "grant", "com.topjohnwu.magisk", "android.permission.POST_NOTIFICATIONS"], timeout: 20)
            await openMagisk()
            guard let setup = await acceptSetup(attempts: round == 1 ? 8 : 4) else { await snap("\(round)-stub"); continue }
            if setup {
                log("Magisk asked for additional setup; accepted. The device is rebooting…")
                try? await Task.sleep(for: .seconds(15))
                guard let again = await waitForBoot(id) else { log("It did not come back after the setup reboot."); await stopAndWait(id); return false }
                serial = again
                try? await Task.sleep(for: .seconds(8))
            }
            await snap("\(round)a-app")
            // The first `su` from adb is refused, and that is what makes Magisk list
            // the Shell entry — switched off. Turn it on.
            answer = await suAnswer()
            await snap("\(round)b-su")
            if answer.contains("uid=0") { break }
            log("Allowing the adb shell in Magisk's Superuser list…")
            await openMagisk()
            if await tap(serial, text: "Superuser", attempts: 4, lowest: true) {
                _ = await tapSwitch(serial, attempts: 4)
                try? await Task.sleep(for: .seconds(2))
            }
            await snap("\(round)c-list")
            answer = await suAnswer()
            if answer.contains("uid=0") { break }
        }
        let ok = answer.contains("uid=0")
        log(ok ? "Root check passed: \(answer)" : "Root check FAILED. su said: \(answer.isEmpty ? "(nothing)" : answer)")
        await stopAndWait(id)
        if !ok {
            // Do not leave a device labelled "Root" that is not, nor a boot image
            // that does not work for this Android version.
            try? fm.removeItem(at: rootFlagURL(dir))
            if createdRamdisk { for f in [magiskRamdiskURL(api: api), magiskKernelURL(api: api)] { try? fm.removeItem(at: f) } }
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

    /// Taps the node whose text is exactly `text` (Android 9 writes its buttons in capitals). `lowest` picks the bottom-most
    /// match, which is the tab bar rather than a screen title of the same name.
    private func tap(_ serial: String, text: String, attempts: Int, lowest: Bool = false) async -> Bool {
        for _ in 0..<attempts {
            let hits = await uiNodes(serial).filter { $0.text.caseInsensitiveCompare(text) == .orderedSame }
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
            log(L("jMore", count - 1))
            await clone(first, count: count - 1)
        }
        log(L("done"))
    }

    /// Creates the device and writes its settings; returns its id.
    private func makeDevice(pkg: String, name: String, ram: Int, cores: Int, resolution: Resolution, system: InstalledSystem? = nil) async -> String? {
        let id = uniqueID(from: name)
        log(L("jDevice", id))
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
                guard await fetchPackage(pkg, check: baseDir(api)) else { throw SetupError(L("eNoDown", pkg)) }
            }
            var sys: InstalledSystem
            switch source {
            case .ready(let s): sys = s
            case .build(let b):
                sys = InstalledSystem(id: b.id, name: b.name, api: b.api, short: makerSystems.first { $0.name == b.family }?.short ?? "L", family: b.family ?? "LineageOS", starts: true)
                if !systems.contains(where: { $0.id == b.id }) {
                    let file = try await fetch(b)
                    log(L("jPut", b.name))
                    try await SystemImage.build(sys, base: baseDir(api), file: file)
                    try? FileManager.default.removeItem(at: file)
                }
            case .file(let file, let m, let a):
                let base = sanitizedID("\(m.name)-\(versionName(a))"), taken = Set(systems.map(\.id))
                let id = taken.contains(base) ? (2...).lazy.map { "\(base)-\($0)" }.first { !taken.contains($0) }! : base
                sys = InstalledSystem(id: id, name: "\(m.name) \(versionName(a))\(id == base ? "" : " #" + id.split(separator: "-").last!)", api: a, short: m.short, family: m.name)
                log(L("jPut", file.lastPathComponent))
                try await SystemImage.build(sys, base: baseDir(api), file: file)
            }
            systems = installedSystems()
            guard let id = await makeDevice(pkg: pkg, name: name.isEmpty ? sys.name : name, ram: ram, cores: cores, resolution: resolution, system: sys) else {
                throw SetupError(L("eNoDevice"))
            }
            reload()
            guard let inst = instances.first(where: { $0.id == id }) else { throw SetupError(L("eNoDevice")) }
            if count > 1 { log(L("jMore", count - 1)); await clone(inst, count: count - 1) }
            if sys.starts != true {
                // Nobody has tried this file in the emulator, so find out now. 8 minutes: MIUI 14's first start takes almost 5.
                log(L("jFirst"))
                let up = launch(inst) ? await waitForBoot(id, timeout: 480) : nil
                sys.starts = up != nil
                try? sys.save(in: sys.dir)
                if up == nil { await keepLogcat(id); await stopAndWait(id); throw SetupError(L("sysNoStart", sys.name)) }
            }
            log(L("done"))
        } catch { log(error.localizedDescription); jobFailed = true }
    }

    /// Downloads in four parts at once, because these servers give each connection little
    /// speed, and with resume, because they often break one off half-way.
    private func fetch(_ b: SystemBuild) async throws -> URL {
        let fm = FileManager.default, dir = systemsURL.appendingPathComponent(".downloads")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let first = b.urls.first else { throw SetupError("No address for \(b.name).") }
        // The packed file, the unpacked system and the finished image are on the disk together.
        let free = (try? systemsURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
        let need = Int64((b.gb * 5.5 + 3) * 1e9)
        guard free >= need else { throw SetupError(L("sysNoRoom", b.name, bytes(need), bytes(free))) }
        let file = dir.appendingPathComponent("\(b.id).\(first.pathExtension)")
        for url in b.urls {
            log(L("jDown", "\(url.lastPathComponent) (\(url.host() ?? ""))"))
            guard let total = await remoteSize(url) else { log(L("eServer")); continue }
            // The total is part of the name: pieces of another file are never put together.
            let n = 4, step = (total + Int64(n) - 1) / Int64(n)
            let parts = (0..<n).map { dir.appendingPathComponent("\(b.id).\(total).part\($0)") }
            func have(_ u: URL) -> Int64 { ((try? fm.attributesOfItem(atPath: u.path))?[.size] as? NSNumber)?.int64Value ?? 0 }
            let watch = Task { while !Task.isCancelled { percent = min(99, Double(parts.reduce(0) { $0 + have($1) }) / Double(total) * 100); try? await Task.sleep(for: .seconds(1)) } }
            let done = await withTaskGroup(of: Bool.self) { g in
                for i in 0..<n {
                    let from = Int64(i) * step, to = min(total, from + step)
                    g.addTask { await fetchPart(url, parts[i], from: from, to: to) }
                }
                return await g.reduce(true) { $0 && $1 }
            }
            watch.cancel(); percent = nil
            guard done else { log(L("eBreaks")); continue }
            log(L("jCheck"))
            let joined = await runTool(URL(fileURLWithPath: "/bin/sh"), ["-c", "out=$1; shift; for p; do /bin/cat \"$p\" && /bin/rm \"$p\" || exit 1; done > \"$out\"", "sh", file.path] + parts.map(\.path))
            let sum = await runTool(URL(fileURLWithPath: "/usr/bin/shasum"), ["-a", b.sha256.count == 40 ? "1" : "256", file.path]).output.prefix(b.sha256.count)
            if joined.status == 0, sum == b.sha256 { return file }
            log(L("eWrongFile"))
            try? fm.removeItem(at: file)
        }
        throw SetupError(L("eNoDown", b.name))
    }
}

/// The size of a file on a server that can also send pieces of it.
private func remoteSize(_ url: URL) async -> Int64? {
    for _ in 0..<4 {
        let r = await runTool(URL(fileURLWithPath: "/usr/bin/curl"), ["-sL", "-r", "0-0", "--connect-timeout", "20", "--max-time", "60", "--max-filesize", "1000", "-D", "-", "-o", "/dev/null", url.absoluteString])
        let line = r.output.split(whereSeparator: \.isNewline).last { $0.lowercased().hasPrefix("content-range:") }
        if let n = line?.split(separator: "/").last.flatMap({ Int64($0.trimmingCharacters(in: .whitespaces)) }), n > 0 { return n }
        try? await Task.sleep(for: .seconds(3))
    }
    return nil
}

/// Bytes from..<to of the file, going on after whatever is already in `part`.
private func fetchPart(_ url: URL, _ part: URL, from: Int64, to: Int64) async -> Bool {
    func have() -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: part.path))?[.size] as? NSNumber)?.int64Value ?? 0 }
    var stuck = 0
    while stuck < 6 {
        let before = have()
        if before == to - from { return true }
        if before > to - from { try? FileManager.default.removeItem(at: part); stuck += 1; continue }
        _ = await runTool(URL(fileURLWithPath: "/bin/sh"),
                          ["-c", "/usr/bin/curl -fsSL -r \"$1\" --connect-timeout 20 --speed-limit 60000 --speed-time 30 --max-filesize \"$2\" \"$3\" >> \"$4\"", "sh",
                           "\(from + before)-\(to - 1)", "\(to - from)", url.absoluteString, part.path])
        stuck = have() > before ? 0 : stuck + 1
        if have() != to - from { try? await Task.sleep(for: .seconds(3)) }
    }
    return false
}
