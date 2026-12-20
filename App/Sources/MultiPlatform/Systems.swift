import Foundation
import CryptoKit

// Android systems other than Google's: LineageOS, and the makers' own (One UI, HyperOS…).
//
// They come as a GSI, a generic system partition that runs on any standard Android base.
// Google's emulator image is such a base: it keeps its kernel and drivers, and only the
// "system" partition inside its "super" partition is replaced. MultiPlatform does that on a
// copy, so Google's own image is never changed.

/// A system the app downloads by itself, from the people who build it. Each one was
/// started in the emulator first. The lists are systems.json (LineageOS) and makers.json
/// (phone makers), shipped inside the app; a newer copy from the project's repository
/// replaces them, so a moved file needs no new release of the app. They are two files
/// because versions up to 1.1.1 take everything in systems.json for LineageOS.
struct SystemBuild: Identifiable, Hashable, Codable {
    let id: String          // folder name
    let name: String        // "LineageOS 22.2"
    var family: String?     // a maker's system; nil is LineageOS
    let api: Int            // the Google base it runs on
    let gb: Double          // download size
    let play: Bool          // Google Play is inside
    let sha256: String      // the file is refused when it differs, whatever mirror it came from
    let urls: [URL]         // tried in order
}

private let lists = ["systems", "makers"]
func bundledBuilds() -> [SystemBuild] { lists.flatMap(bundledList) }
private func bundledList(_ name: String) -> [SystemBuild] {
    // MULTIPLATFORM_MAKERS: files still to be tested, for the self-test.
    let own = name == "makers" ? ProcessInfo.processInfo.environment["MULTIPLATFORM_MAKERS"].map { URL(fileURLWithPath: $0) } : nil
    return (own ?? Bundle.main.url(forResource: name, withExtension: "json")).flatMap { try? Data(contentsOf: $0) }
        .flatMap { try? JSONDecoder().decode([SystemBuild].self, from: $0) } ?? []
}
func latestBuilds() async -> [SystemBuild] {
    var all: [SystemBuild] = []
    for name in lists { all += await latestList(name) }
    return all
}
private func latestList(_ name: String) async -> [SystemBuild] {
    if name == "makers", ProcessInfo.processInfo.environment["MULTIPLATFORM_MAKERS"] != nil { return bundledList(name) }
    // By the repository's number: it stays the same when the repository or its owner is renamed.
    var q = URLRequest(url: URL(string: "https://api.github.com/repositories/1348913020/contents/\(name).json")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
    q.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
    guard let (d, r) = try? await URLSession.shared.data(for: q), (r as? HTTPURLResponse)?.statusCode == 200,
          let list = try? JSONDecoder().decode([SystemBuild].self, from: d), !list.isEmpty,
          // The id becomes a folder name and the files are system images: nothing odd, nothing unencrypted.
          list.allSatisfy({ sanitizedID($0.id) == $0.id && !$0.id.hasPrefix(".") && $0.urls.allSatisfy { $0.scheme == "https" } }) else { return bundledList(name) }
    return list
}

/// A maker's system. These are unofficial ports made by others. One tested file for each
/// Android version is downloaded from where its makers keep it (makers.json); for any other
/// file the app opens their page and takes what the person chose. The project hosts none.
struct MakerSystem: Identifiable, Hashable {
    let name: String, makers: String, versions: String, short: String
    let folder: String
    var real: URL?          // the maker's real phones over the internet
    var id: String { name }
    var page: URL { URL(string: "https://sourceforge.net/projects/mystic-gsi-updates/files/\(folder)/")! }
}

private let streaming = URL(string: "https://developer.android.com/studio/run/android-device-streaming")!
let makerSystems: [MakerSystem] = [
    .init(name: "One UI", makers: "Samsung", versions: "12–16", short: "S", folder: "OneUI", real: URL(string: "https://developer.samsung.com/remote-test-lab")!),
    .init(name: "HyperOS", makers: "Xiaomi, Redmi, Poco", versions: "13–16", short: "H", folder: "HyperOS", real: streaming),
    .init(name: "MIUI", makers: "Xiaomi, Redmi, Poco", versions: "12–14", short: "M", folder: "MIUI", real: streaming),
    .init(name: "OriginOS", makers: "Vivo, iQOO", versions: "13–16", short: "V", folder: "OriginOS", real: streaming),
    .init(name: "Funtouch OS", makers: "Vivo, iQOO", versions: "13–14", short: "F", folder: "FuntouchOS", real: streaming),
    .init(name: "HiOS", makers: "Tecno", versions: "13–15", short: "T", folder: "Tecno", real: streaming),
    .init(name: "XOS", makers: "Infinix", versions: "12–13", short: "I", folder: "XOS", real: streaming),
    .init(name: "MagicOS", makers: "Honor", versions: "12–16", short: "HN", folder: "Honor"),
    .init(name: "ColorOS", makers: "Oppo", versions: "13–16", short: "C", folder: "ColorOS", real: streaming),
    .init(name: "OxygenOS", makers: "OnePlus", versions: "13–16", short: "O", folder: "Oxygen", real: streaming),
    .init(name: "realme UI", makers: "Realme", versions: "13–15", short: "R", folder: "RealmeUI"),
    .init(name: "Nothing OS", makers: "Nothing", versions: "13–16", short: "N", folder: "Nothing"),
]

/// A system that is ready on this Mac.
struct InstalledSystem: Identifiable, Hashable, Codable {
    let id: String, name: String, api: Int, short: String
    var family: String
    var starts: Bool?       // nil until it was started once
    var dir: URL { systemsURL.appendingPathComponent(id) }
    func save(in folder: URL) throws { try JSONEncoder().encode(self).write(to: folder.appendingPathComponent("multiplatform.json"), options: .atomic) }
}

let systemsURL = supportURL.appendingPathComponent("Systems")
func systemFlagURL(_ avdDir: URL) -> URL { avdDir.appendingPathComponent("multiplatform-system") }
func systemID(_ avdDir: URL) -> String? {
    // The second name is the one version 1.1.0 wrote.
    [systemFlagURL(avdDir), avdDir.appendingPathComponent("multip-latform-system")].lazy.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.first
}

/// Google's open-source image ("default", no Google apps) is the base: its kernel and
/// drivers are free to change, which the Play Store image's licence does not allow.
let systemAPIs = [31, 32, 33, 34, 35, 36, 37]     // older ones hold 32-bit programs Apple Silicon cannot run
func basePath(_ api: Int) -> String { "android-\(api == 37 ? "37.0" : "\(api)")" }
func baseDir(_ api: Int) -> URL { sdkURL.appendingPathComponent("system-images/\(basePath(api))/default/arm64-v8a") }

func installedSystems() -> [InstalledSystem] {
    ((try? FileManager.default.contentsOfDirectory(at: systemsURL, includingPropertiesForKeys: nil)) ?? []).compactMap { dir in
        // The second name is the one version 1.1.0 wrote.
        ["multiplatform.json", "multip-latform.json"].lazy.compactMap { try? Data(contentsOf: dir.appendingPathComponent($0)) }.first
            .flatMap { try? JSONDecoder().decode(InstalledSystem.self, from: $0) }
    }.sorted { ($0.name, $0.api) < ($1.name, $1.api) }
}

/// "Hyperos-pudding-16-OS3.0…-AB-20260122-MysticGSI.zip" → 36.
func guessAPI(_ file: String) -> Int? {
    let names = ["S": 31, "Tiramisu": 33, "UpsideDownCake": 34, "VanillaIceCream": 35, "Baklava": 36, "CinnamonBun": 37]
    let num = ["12": 31, "13": 33, "14": 34, "15": 35, "16": 36, "17": 37]
    return file.split(whereSeparator: { $0 == "-" || $0 == "_" }).dropFirst().lazy.compactMap { num[String($0)] ?? names[String($0)] }.first
}

// MARK: - Little-endian helpers

private extension Data {
    func u16(_ o: Int) -> Int { Int(self[startIndex + o]) | Int(self[startIndex + o + 1]) << 8 }
    func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
    func u64(_ o: Int) -> Int { u32(o) | u32(o + 4) << 32 }
    mutating func put32(_ v: Int, _ o: Int) { for i in 0..<4 { self[startIndex + o + i] = UInt8(v >> (8 * i) & 255) } }
    mutating func put64(_ v: Int, _ o: Int) { put32(v & 0xffffffff, o); put32(v >> 32, o + 4) }
    func cut(_ o: Int, _ n: Int) -> Data { Data(self[(startIndex + o)..<(startIndex + o + n)]) }
}

private func crc32(_ d: Data) -> Int {
    var c: UInt32 = 0xffffffff
    for b in d { c ^= UInt32(b); for _ in 0..<8 { c = c & 1 == 1 ? c >> 1 ^ 0xEDB88320 : c >> 1 } }
    return Int(c ^ 0xffffffff)
}

private func up(_ n: Int, _ to: Int) -> Int { (n + to - 1) / to * to }

// MARK: - Putting a system into an emulator image

enum SystemImage {
    /// The kinds of file a system partition can be.
    enum Format { case sparse, raw, unknown }

    static func format(_ url: URL) -> Format {
        guard let f = try? FileHandle(forReadingFrom: url), let head = try? f.read(upToCount: 4096), head.count == 4096 else { return .unknown }
        defer { try? f.close() }
        if head.u32(0) == 0xED26FF3A { return .sparse }
        if head.u16(1024 + 56) == 0xEF53 { return .raw }          // ext4
        if head.u32(1024) == 0xE0F5E1E2 { return .raw }           // erofs
        return .unknown
    }

    /// Copies `gsi` to the end of the super partition of `image` (a private copy of Google's
    /// system.img, changed in place) and points the "system" partition at it.
    static func replaceSystem(in image: URL, with gsi: URL, maker: Bool, base: URL? = nil) throws {
        let S = 512, f = try FileHandle(forUpdating: image)
        defer { try? f.close() }
        func read(_ o: Int, _ n: Int) throws -> Data {
            try f.seek(toOffset: UInt64(o))
            guard let d = try f.read(upToCount: n), d.count == n else { throw SetupError("The base image ends too early.") }
            return d
        }
        func write(_ o: Int, _ d: Data) throws { try f.seek(toOffset: UInt64(o)); try f.write(contentsOf: d) }

        // The disk: a GUID partition table with "vbmeta" and "super".
        let gpt = try read(S, 92)
        guard gpt.cut(0, 8) == Data("EFI PART".utf8) else { throw SetupError("This Android version has no replaceable system partition.") }
        let count = gpt.u32(80), size = gpt.u32(84)
        var entries = try read(2 * S, count * size)
        guard let e = (0..<count).first(where: { String(data: entries.cut($0 * size + 56, 72), encoding: .utf16LittleEndian)?.hasPrefix("super\0") == true }) else {
            throw SetupError("This Android version has no replaceable system partition.")
        }
        let superAt = entries.u64(e * size + 32) * S, oldSize = entries.u64(e * size + 40) * S + S - superAt
        let systemSize = up(try unpackedSize(gsi), 4096), systemAt = up(oldSize, 1 << 20), newSize = up(systemAt + systemSize, 1 << 20)

        // Inside super: Android's table of logical partitions (liblp).
        let geometry = try read(superAt + 4096, 52)
        guard geometry.u32(0) == 0x616c4467 else { throw SetupError("Unknown super partition.") }
        let room = geometry.u32(40), slots = geometry.u32(44)
        let meta = try read(superAt + 12288, room)
        guard meta.u32(0) == 0x414C5030 else { throw SetupError("Unknown partition table.") }
        let headSize = meta.u32(8), tables = meta.cut(headSize, meta.u32(44))
        func rows(_ i: Int) -> [Data] {
            let o = meta.u32(80 + 12 * i), n = meta.u32(84 + 12 * i), w = meta.u32(88 + 12 * i)
            return (0..<n).map { tables.cut(o + $0 * w, w) }
        }
        var parts = rows(0), groups = rows(2), devices = rows(3)
        let oldExtents = rows(1)
        var extents: [Data] = []
        for i in parts.indices {
            let first = parts[i].u32(40), n = parts[i].u32(44)
            var mine = Array(oldExtents[first..<first + n])
            if parts[i].cut(0, 7) == Data("system\0".utf8) {
                var x = Data(count: 24); x.put64(systemSize / S, 0); x.put64(systemAt / S, 12)
                mine = [x]
            }
            parts[i].put32(extents.count, 40); parts[i].put32(mine.count, 44)
            extents += mine
        }
        for i in groups.indices where groups[i].u64(40) > 0 { groups[i].put64(newSize, 40) }
        devices[0].put64(newSize, 16)
        var head = meta.cut(0, headSize), body = Data()
        for (i, t) in [parts, extents, groups, devices].enumerated() {
            head.put32(body.count, 80 + 12 * i); head.put32(t.count, 84 + 12 * i)
            t.forEach { body.append($0) }
        }
        guard headSize + body.count <= room else { throw SetupError("The partition table is full.") }
        head.put32(body.count, 44)
        head.replaceSubrange(48..<80, with: Data(SHA256.hash(data: body)))
        head.replaceSubrange(12..<44, with: Data(count: 32))
        head.replaceSubrange(12..<44, with: Data(SHA256.hash(data: head)))
        var blob = head + body; blob.append(Data(count: room - blob.count))

        // A longer disk needs its partition table moved to the new end.
        let end = superAt + newSize, disk = up(end + 33 * S, 1 << 20), last = disk / S - 1
        try f.truncate(atOffset: UInt64(disk))
        entries.put64(end / S - 1, e * size + 40)
        let sum = crc32(entries)
        func gptHeader(at here: Int, other: Int, table: Int) -> Data {
            var h = gpt
            h.put32(0, 16); h.put64(here, 24); h.put64(other, 32); h.put64(last - 33, 48); h.put64(table, 72); h.put32(sum, 88)
            h.put32(crc32(h), 16)
            return h + Data(count: S - h.count)
        }
        for s in 0..<slots * 2 { try write(superAt + 12288 + s * room, blob) }
        try write(S, gptHeader(at: 1, other: last, table: 2)); try write(2 * S, entries)
        try write((last - 32) * S, entries); try write(last * S, gptHeader(at: last, other: 1, table: last - 32))

        try copy(gsi, into: f, at: superAt + systemAt)
        if maker { fitFiles(image, system: superAt + systemAt, base: base) }
        try fitToEmulator(f, system: superAt + systemAt, maker: maker)
        try f.synchronize()
    }

    // MARK: - Files inside a maker's system partition

    /// debugfs of e2fsprogs: the copy inside the app first, then Homebrew's. Without it the file changes of
    /// fitFiles are skipped (a release build has to bundle it, with its libraries).
    private static var debugfs: URL? {
        [Bundle.main.resourceURL?.appendingPathComponent("e2fsprogs/debugfs"),
         URL(fileURLWithPath: "/opt/homebrew/opt/e2fsprogs/sbin/debugfs"), URL(fileURLWithPath: "/usr/local/opt/e2fsprogs/sbin/debugfs")]
            .compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static func run(_ tool: URL, _ args: [String]) -> String {
        let p = Process(), out = Pipe()
        p.executableURL = tool; p.arguments = args; p.standardOutput = out; p.standardError = out
        guard (try? p.run()) != nil else { return "" }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return String(decoding: d, as: UTF8.self)
    }

    /// Where Google's "system" partition lies inside the base image, in bytes (the same reading as replaceSystem).
    private static func systemOffset(of image: URL) -> Int? { partitionRange(of: image, named: "system")?.at }

    /// Where a logical partition of the base image's super partition lies, in bytes (nil when it has no single extent).
    static func partitionRange(of image: URL, named name: String) -> (at: Int, size: Int)? {
        let S = 512
        guard let f = try? FileHandle(forReadingFrom: image) else { return nil }
        defer { try? f.close() }
        func read(_ o: Int, _ n: Int) -> Data? {
            guard (try? f.seek(toOffset: UInt64(o))) != nil, let d = try? f.read(upToCount: n), d.count == n else { return nil }
            return d
        }
        guard let gpt = read(S, 92), gpt.cut(0, 8) == Data("EFI PART".utf8), let entries = read(2 * S, gpt.u32(80) * gpt.u32(84)) else { return nil }
        let size = gpt.u32(84)
        guard let e = (0..<gpt.u32(80)).first(where: { String(data: entries.cut($0 * size + 56, 72), encoding: .utf16LittleEndian)?.hasPrefix("super\0") == true }) else { return nil }
        let superAt = entries.u64(e * size + 32) * S
        guard let geometry = read(superAt + 4096, 52), geometry.u32(0) == 0x616c4467, let meta = read(superAt + 12288, geometry.u32(40)), meta.u32(0) == 0x414C5030 else { return nil }
        let tables = meta.cut(meta.u32(8), meta.u32(44))
        func rows(_ i: Int) -> [Data] {
            let o = meta.u32(80 + 12 * i), n = meta.u32(84 + 12 * i), w = meta.u32(88 + 12 * i)
            return (0..<n).map { tables.cut(o + $0 * w, w) }
        }
        let extents = rows(1)
        guard let p = rows(0).first(where: { $0.cut(0, name.utf8.count + 1) == Data((name + "\0").utf8) }), p.u32(44) == 1 else { return nil }
        return (superAt + extents[p.u32(40)].u64(12) * S, extents[p.u32(40)].u64(0) * S)
    }

    private static func isExt4(_ url: URL, at: Int) -> Bool {
        guard let f = try? FileHandle(forReadingFrom: url), (try? f.seek(toOffset: UInt64(at + 1024 + 56))) != nil, let d = try? f.read(upToCount: 2), d.count == 2 else { return false }
        try? f.close(); return d.u16(0) == 0xEF53
    }

    /// Adds, replaces and removes files in the maker's system partition (ext4 only; erofs images are left as they are),
    /// with debugfs working on the partition inside the image file ("file?offset=N"). `base` is Google's image of the
    /// same Android version: files that must be Google's own are read from its system partition, never written to.
    /// - An empty /metadata is added when the image has none: init moves the mount of /metadata into the new root
    ///   and stops when the folder is missing (One UI 12: "Unable to move mount at '/metadata'").
    /// - A stand-in of a vndk apex (a text file of ~100 bytes where the apex should be) makes apexd stop at
    ///   "Invalid file" and nothing starts (One UI 14: v32, v33). Google's base has no such apex and its vendor part asks
    ///   for none, so the stand-ins are removed.
    /// - A vndk apex of the base's version (OriginOS 13) and real apex files (One UI 12 has only folders) are copied from the base: see the comment at the code.
    /// - /system_ext as a link to /system/system_ext (HiOS 15, realme UI 13): see the comment at the code.
    /// - A maker's init that needs a function (LogDirFiles) which the same system's libfs_mgr.so lacks cannot start
    ///   (Nothing OS 14, OxygenOS 13): init, libfs_mgr.so and libfs_mgr_binder.so become Google's, which belong together.
    private static func fitFiles(_ image: URL, system at: Int, base: URL?) {
        guard let tool = debugfs, isExt4(image, at: at) else { return }
        let fm = FileManager.default, tmp = fm.temporaryDirectory.appendingPathComponent("multiplatform-\(UUID().uuidString)")
        guard (try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)) != nil else { return }
        defer { try? fm.removeItem(at: tmp) }
        let mine = "\(image.path)?offset=\(at)"
        func ask(_ request: String) -> String { run(tool, ["-R", request, mine]) }
        func exists(_ path: String) -> Bool { ask("stat \(path)").contains("Inode: ") }
        /// A file holding the text and a closing zero byte, which is how SELinux labels are stored.
        var labels = 0
        func labelFile(_ text: String) -> String {
            labels += 1; let u = tmp.appendingPathComponent("label-\(labels)"); try? (Data(text.utf8) + Data([0])).write(to: u); return u.path
        }
        var commands: [String] = []
        if !exists("/metadata") { commands += ["mkdir /metadata", "ea_set -f \(labelFile("u:object_r:metadata_file:s0")) /metadata security.selinux"] }
        // Samsung's own "critical" eBPF programs (schedcls, which bpfloader permits only for the tethering module) fail to load here,
        // and bpfloader then restarts the phone ("bpfloader-failed"). They serve only Samsung's network extras.
        for name in ["semSmartHS.o", "ztdPkt.o", "semUidBPF.o", "mnxbNetd.o"] where exists("/system/etc/bpf/\(name)") {
            commands.append("rm /system/etc/bpf/\(name)")
        }
        // vivo's display code starts "roundphone" (ctl.start) and dies when init refuses it: the program's domain is defined only in
        // vivo's own vendor policy ("incorrect label or no domain transition"). The service now runs `true` in a domain every system has.
        if exists("/system/etc/init/roundphone.rc") {
            let rc = tmp.appendingPathComponent("roundphone.rc")
            try? "service roundphone /system/bin/true\n    class core\n    user graphics\n    group graphics\n    disabled\n    oneshot\n    seclabel u:r:shell:s0\n".write(to: rc, atomically: true, encoding: .utf8)
            commands += ["rm /system/etc/init/roundphone.rc", "write \(rc.path) /system/etc/init/roundphone.rc",
                         "ea_set -f \(labelFile("u:object_r:system_file:s0")) /system/etc/init/roundphone.rc security.selinux"]
        }
        // The base's kernel modules live in system_dlkm and are reached through the link /system/lib/modules, which some
        // systems lack (OriginOS 14): the vendor's dlkm_loader then cannot load rfkill.ko and aborts.
        if exists("/system_dlkm"), !exists("/system/lib/modules") {
            let label = labelFile("u:object_r:system_file:s0")
            if !exists("/system/lib") { commands += ["mkdir /system/lib", "ea_set -f \(label) /system/lib security.selinux"] }
            commands += ["symlink /system/lib/modules /system_dlkm/lib/modules", "ea_set -f \(label) /system/lib/modules security.selinux"]
        }
        // The link /system_ext → /system/system_ext shows zygote the path /system/system_ext/..., which its list of allowed files
        // (written for /system_ext/...) does not know: it stops at one of MediaTek's or Unisoc's files. The link becomes a folder,
        // and init binds the real one onto it (the base's own system_ext part is skipped by the first mount in any case).
        // Only for systems that have such a file; the rc file also reads the folder's start files, which init would
        // otherwise miss because it parses them before the bind.
        if ask("stat /system_ext").contains("Type: symlink"),
           ["/system/system_ext/framework/mediatek-telephony-base.jar", "/system/system_ext/framework/unisoc-framework.jar", "/system/system_ext/app/mediatek-res/mediatek-res.apk"].contains(where: exists) {
            let rc = tmp.appendingPathComponent("multiplatform.rc")
            try? "import /system/system_ext/etc/init\non early-init\n    mount none /system/system_ext /system_ext bind\n".write(to: rc, atomically: true, encoding: .utf8)
            let label = labelFile("u:object_r:system_file:s0")
            commands += ["rm /system_ext", "mkdir /system_ext", "ea_set -f \(label) /system_ext security.selinux",
                         "write \(rc.path) /system/etc/init/multiplatform.rc", "ea_set -f \(label) /system/etc/init/multiplatform.rc security.selinux"]
        }
        for v in 28...37 {
            let apex = "/system/apex/com.android.vndk.v\(v).apex", info = ask("stat \(apex)")
            if let n = info.range(of: "Size:").flatMap({ Int(info[$0.upperBound...].drop { $0 == " " }.prefix { $0.isNumber }) }), n < 4096 { commands.append("rm \(apex)") }
        }
        let google = base.map { $0.appendingPathComponent("system.img") }
        var googleInit = false
        if let google, let gat = systemOffset(of: google), isExt4(google, at: gat), exists("/system/bin/init"), exists("/system/lib64/libfs_mgr.so") {
            let theirs = "\(google.path)?offset=\(gat)"
            let initFile = tmp.appendingPathComponent("init"), lib = tmp.appendingPathComponent("libfs_mgr.so")
            _ = ask("dump /system/bin/init \(initFile.path)"); _ = ask("dump /system/lib64/libfs_mgr.so \(lib.path)")
            // init asks libfs_mgr for a function the library does not have (LogDirFiles: OriginOS; fs_mgr_setup_verity: Nothing OS 14),
            // so the linker stops init and the kernel panics.
            let needs = ["LogDirFiles", "_Z19fs_mgr_setup_verityPN7android6fs_mgr10FstabEntryEb"]
            if let a = fm.contents(atPath: initFile.path), let b = fm.contents(atPath: lib.path),
               needs.contains(where: { a.range(of: Data($0.utf8)) != nil && b.range(of: Data($0.utf8)) == nil }) {
                googleInit = true
                for (i, path) in ["/system/bin/init", "/system/lib64/libfs_mgr.so", "/system/lib64/libfs_mgr_binder.so"].enumerated() {
                    let copy = tmp.appendingPathComponent("google\(i)")
                    _ = run(tool, ["-R", "dump \(path) \(copy.path)", theirs])
                    guard fm.fileExists(atPath: copy.path), exists(path) else { continue }
                    // The old file's owner, mode and label stay (init is 0750 root:shell); a file without a label gets Google's, because init stops when its own file has none.
                    let old = ask("stat \(path)"), label = tmp.appendingPathComponent("old\(i)")
                    func field(_ n: String) -> String { old.range(of: n + ":").map { String(old[$0.upperBound...].drop { $0 == " " }.prefix { $0.isNumber }) } ?? "" }
                    _ = ask("ea_get -f \(label.path) \(path) security.selinux")
                    if (fm.contents(atPath: label.path)?.count ?? 0) == 0 { _ = run(tool, ["-R", "ea_get -f \(label.path) \(path) security.selinux", theirs]) }
                    commands += ["rm \(path)", "write \(copy.path) \(path)", "set_inode_field \(path) mode 0100\(field("Mode").suffix(3))",
                                 "set_inode_field \(path) uid \(field("User"))", "set_inode_field \(path) gid \(field("Group"))"]
                    if (fm.contents(atPath: label.path)?.count ?? 0) > 0 { commands.append("ea_set -f \(label.path) \(path) security.selinux") }
                }
            }
        }
        // The package manager stops system_server when nothing provides the "android.ext.shared" library (ExtShared.apk);
        // MagicOS 13 has no such app. The base's own copy goes in.
        if let google, let gat = systemOffset(of: google), isExt4(google, at: gat), exists("/system/app"),
           !["/system/app/ExtShared", "/system/product/app/ExtShared", "/system/system_ext/app/ExtShared"].contains(where: exists) {
            let theirs = "\(google.path)?offset=\(gat)", apk = tmp.appendingPathComponent("ExtShared.apk"), label = tmp.appendingPathComponent("label-extshared")
            _ = run(tool, ["-R", "dump /system/app/ExtShared/ExtShared.apk \(apk.path)", theirs])
            _ = run(tool, ["-R", "ea_get -f \(label.path) /system/app/ExtShared/ExtShared.apk security.selinux", theirs])
            if (fm.contents(atPath: apk.path)?.count ?? 0) > 0, (fm.contents(atPath: label.path)?.count ?? 0) > 0 {
                commands += ["mkdir /system/app/ExtShared", "ea_set -f \(label.path) /system/app/ExtShared security.selinux",
                             "write \(apk.path) /system/app/ExtShared/ExtShared.apk", "ea_set -f \(label.path) /system/app/ExtShared/ExtShared.apk security.selinux",
                             "set_inode_field /system/app/ExtShared mode 040755", "set_inode_field /system/app/ExtShared/ExtShared.apk mode 0100644",
                             "set_inode_field /system/app/ExtShared/ExtShared.apk uid 0", "set_inode_field /system/app/ExtShared/ExtShared.apk gid 0"]
            }
        }
        // Android 13 and older: apexd needs the base's version of the vndk apex (the linkerconfig of the vendor part asks for
        // /apex/com.android.vndk.vNN, NN being the base's Android version: "Unable to access VNDK APEX", OriginOS 13 ships v30-v32 only),
        // and real apex files, not folders: One UI 12 has its apexes as folders ("flattened"), which apexd ignores while the base's
        // vendor part says ro.apex.updatable=true: it activates nothing, and there is no runtime apex at all. What the maker's system
        // lacks is copied from the base's system partition (a vndk apex under the name of its version), and the maker's older vndk apexes
        // (useless with the base's vendor part, ~100 MB each) go when the room is short. Only if all of it fits.
        if let google, let gat = systemOffset(of: google), isExt4(google, at: gat), exists("/system/apex"),
           let api = base?.pathComponents.first(where: { $0.hasPrefix("android-") }).flatMap({ Int($0.dropFirst(8).prefix(while: \.isNumber)) }), api <= 33 {
            let theirs = "\(google.path)?offset=\(gat)"
            func apexFiles(_ image: String) -> [(name: String, size: Int)] {
                run(tool, ["-R", "ls -l /system/apex", image]).split(separator: "\n").compactMap { line in
                    let f = line.split(separator: " ")
                    guard f.count >= 9, f[1].hasPrefix("100"), let size = Int(f[5]) else { return nil }
                    return (String(f[8]), size)
                }
            }
            let ours = apexFiles(mine).filter { $0.size >= 4096 }, theirsFiles = apexFiles(theirs), have = Set(ours.map(\.name))
            let wanted = "com.android.vndk.v\(api)"
            var copies: [(from: String, to: String, size: Int)] = []
            if !have.contains("com.android.runtime.apex"), !have.contains("com.android.runtime.capex"), exists("/system/apex/com.android.runtime") {
                copies = theirsFiles.filter { !have.contains($0.name) }.map { ($0.name, $0.name, $0.size) }
            } else if !have.contains("\(wanted).apex"), let current = theirsFiles.first(where: { $0.name == "com.android.vndk.current.apex" }) {
                // a "current" file of the maker's own may be that version already (then a second one would be a duplicate for apexd)
                let own = ours.filter { $0.name.hasPrefix("com.android.vndk.") && $0.name.contains("current") }.contains { f in
                    let apex = tmp.appendingPathComponent("own-vndk.apex")
                    _ = ask("dump /system/apex/\(f.name) \(apex.path)")
                    let manifest = run(URL(fileURLWithPath: "/usr/bin/unzip"), ["-p", apex.path, "apex_manifest.pb"])
                    try? fm.removeItem(at: apex)
                    return manifest.contains(wanted)
                }
                if !own { copies = [(current.name, "\(wanted).apex", current.size)] }
            }
            if !copies.isEmpty {
                let stats = ask("stats")
                let blocks = stats.range(of: "\nFree blocks:").flatMap { Int(stats[$0.upperBound...].drop { $0 == " " }.prefix { $0.isNumber }) } ?? 0
                var room = blocks * 4096 - (8 << 20)                // some left for the rest
                let need = copies.reduce(0) { $0 + up($1.size, 4096) }
                var gone: [String] = []
                for f in ours where room < need && f.name.hasPrefix("com.android.vndk.") && f.name.hasSuffix(".apex") && !f.name.contains("current") && f.name != "\(wanted).apex" {
                    gone.append(f.name); room += up(f.size, 4096)
                }
                if room >= need {
                    let label = labelFile("u:object_r:system_file:s0")
                    commands += gone.map { "rm /system/apex/\($0)" }
                    for c in copies {
                        let file = tmp.appendingPathComponent("apex-\(c.to)")
                        _ = run(tool, ["-R", "dump /system/apex/\(c.from) \(file.path)", theirs])
                        guard fm.fileExists(atPath: file.path) else { continue }
                        commands += ["write \(file.path) /system/apex/\(c.to)", "ea_set -f \(label) /system/apex/\(c.to) security.selinux"]
                    }
                }
            }
        }
        // Android 14 and newer bases: a vndk apex is of no use (their vendor part has no VNDK), and MagicOS 15 ships one built for a
        // preview platform ("Requires development platform VanillaIceCream"): the package manager cannot parse it, and system_server dies
        // at its start. A vndk apex that names a preview platform goes.
        if let api = base?.pathComponents.first(where: { $0.hasPrefix("android-") }).flatMap({ Int($0.dropFirst(8).prefix(while: \.isNumber)) }), api >= 34 {
            let names = ask("ls /system/apex").split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).map(String.init)
                .filter { $0.hasPrefix("com.android.vndk.v") && $0.hasSuffix(".apex") }
            for name in Set(names) {
                let apex = tmp.appendingPathComponent("check-\(name)")
                _ = ask("dump /system/apex/\(name) \(apex.path)")
                let manifest = Data(run(URL(fileURLWithPath: "/usr/bin/unzip"), ["-p", apex.path, "AndroidManifest.xml"]).utf8)
                try? fm.removeItem(at: apex)
                let preview = ["VanillaIceCream", "UpsideDownCake", "Baklava"].contains { word in
                    manifest.range(of: Data(word.utf8)) != nil || manifest.range(of: word.data(using: .utf16LittleEndian)!) != nil
                }
                if preview { commands.append("rm /system/apex/\(name)") }
            }
        }
        // Wi-Fi of a maker's system may never come up here (the supplicant does not start, or the maker's own wifi code asks for
        // parts the base lacks). The emulator also has a plain network card (eth0, which Android's own DHCP handles), and Android
        // manages it once the phone says it has Ethernet: a feature file. Wi-Fi, where it works, is still preferred.
        let ethernet = "/system/etc/permissions/android.hardware.ethernet.xml"
        if !exists(ethernet), exists("/system/etc/permissions") {
            let xml = tmp.appendingPathComponent("android.hardware.ethernet.xml")
            try? "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<permissions>\n    <feature name=\"android.hardware.ethernet\" />\n</permissions>\n".write(to: xml, atomically: true, encoding: .utf8)
            let label = labelFile("u:object_r:system_file:s0")
            commands += ["write \(xml.path) \(ethernet)", "ea_set -f \(label) \(ethernet) security.selinux"]
        }
        // HyperOS 13: surfaceflinger dies with SIGSEGV in MiSurfaceFlingerImpl::addDolbyVisionHdr (Xiaomi's list of HDR kinds; it
        // is called from getHdrCapabilities). The function only adds Dolby Vision to that list, so it now returns at once.
        for path in ["/system/system_ext/lib64/libmisurfaceflinger.so", "/system_ext/lib64/libmisurfaceflinger.so"] where exists(path) {
            let lib = tmp.appendingPathComponent("misf.so"), new = tmp.appendingPathComponent("misf-fixed.so"), label = tmp.appendingPathComponent("label-misf")
            _ = ask("dump \(path) \(lib.path)")
            if let d = fm.contents(atPath: lib.path), let fixed = returnAtOnce(d, symbolContaining: "MiSurfaceFlingerImpl17addDolbyVisionHdr"), (try? fixed.write(to: new)) != nil {
                replace(path, with: new, label: label)
                break
            }
        }
        // OriginOS 16: audioserver dies in MediaTek's FeatureOption::getValues (stoi of an empty text: no MediaTek audio HAL answers here),
        // and system_server then waits for it until the watchdog ends it. The function only reads options, so their defaults stay.
        for path in ["/system/system_ext/lib64/libaudioutilmtk.so", "/system_ext/lib64/libaudioutilmtk.so"] where exists("/init.vivo.rc") && exists(path) {
            let lib = tmp.appendingPathComponent("mtkaudio.so"), new = tmp.appendingPathComponent("mtkaudio-fixed.so"), label = tmp.appendingPathComponent("label-mtkaudio")
            _ = ask("dump \(path) \(lib.path)")
            if let d = fm.contents(atPath: lib.path), let fixed = returnAtOnce(d, symbolContaining: "FeatureOption9getValuesEv"), (try? fixed.write(to: new)) != nil {
                replace(path, with: new, label: label)
                break
            }
        }
        // One UI: keystore2 aborts (SIGABRT, restarts again and again) where Samsung's key service is missing; see keystoreNoAbort.
        if exists("/system/bin/keystore2") {
            let bin = tmp.appendingPathComponent("keystore2"), new = tmp.appendingPathComponent("keystore2-fixed"), label = tmp.appendingPathComponent("label-keystore2")
            _ = ask("dump /system/bin/keystore2 \(bin.path)")
            if let d = fm.contents(atPath: bin.path), let fixed = keystoreNoAbort(d), (try? fixed.write(to: new)) != nil { replace("/system/bin/keystore2", with: new, label: label) }
        }
        // OPlus (realme UI 14) keeps "schedcls" and "cgroupskb" eBPF programs in /system/etc/bpf (oplus-netd.o), types the platform
        // bpfloader permits only for the tethering module; its maps are then missing and liboplus_servers aborts system_server (BpfMap::
        // abortOnKeyOrValueSizeMismatch). In the platform's list of allowed types {KPROBE, PERF_EVENT, SOCKET_FILTER, TRACEPOINT,
        // UNSPEC} the unused KPROBE and PERF_EVENT become SCHED_CLS and CGROUP_SKB (oplus-netd.o has both kinds).
        if exists("/system/bin/bpfloader") {
            let bin = tmp.appendingPathComponent("bpfloader"), new = tmp.appendingPathComponent("bpfloader-fixed"), label = tmp.appendingPathComponent("label-bpfloader")
            _ = ask("dump /system/bin/bpfloader \(bin.path)")
            let list = Data([2, 0, 0, 0, 7, 0, 0, 0, 1, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0])
            if var d = fm.contents(atPath: bin.path), let r = d.range(of: list), d[r.upperBound...].range(of: list) == nil {
                d[r.lowerBound] = 3; d[r.lowerBound + 4] = 8
                if (try? d.write(to: new)) != nil { replace("/system/bin/bpfloader", with: new, label: label) }
            }
        }
        // vivo's own init (Funtouch OS 14) ends the phone in "VMountVerifyPartitionsError: open AvbHandle fail, reboot into fastboot!": a
        // fatal log line, because the emulator's partitions have no AVB data of the kind its code opens. See verifyNoReboot.
        if !googleInit, exists("/system/bin/init") {
            let bin = tmp.appendingPathComponent("init-vivo"), new = tmp.appendingPathComponent("init-vivo-fixed"), label = tmp.appendingPathComponent("label-init-vivo")
            _ = ask("dump /system/bin/init \(bin.path)")
            if let d = fm.contents(atPath: bin.path) {
                let calm = verifyNoReboot(d), plain = noCompressOption(calm ?? d)
                if let fixed = plain ?? calm, (try? fixed.write(to: new)) != nil { replace("/system/bin/init", with: new, label: label) }
            }
            // The same reader of the mount table is also in these two (see noCompressOption).
            for (i, path) in ["/system/lib64/libfs_mgr.so", "/system/bin/vold"].enumerated() where exists(path) {
                let file = tmp.appendingPathComponent("fstab\(i)"), fresh = tmp.appendingPathComponent("fstab\(i)-fixed"), tag = tmp.appendingPathComponent("label-fstab\(i)")
                _ = ask("dump \(path) \(file.path)")
                if let d = fm.contents(atPath: file.path), let fixed = noCompressOption(d), (try? fixed.write(to: fresh)) != nil { replace(path, with: fresh, label: tag) }
            }
        }
        // The platform's bpfloader of Android 16 and newer also loads test programs on a build that is not "user" (fitToEmulator says "eng"
        // there) and ends the phone when their files are missing ("bpfloader-failed": ColorOS 17). The base has these files.
        // Systems whose programs still end in ".o" (HyperOS 16) do not ask for them.
        if let google, let gat = systemOffset(of: google), isExt4(google, at: gat), exists("/system/bin/bpfloader"), exists("/system/etc/bpf/memevents/bpfMemEvents.bpf"),
           ask("cat /system/build.prop").contains("ro.system.build.version.sdk=36\n") {      // the same condition as for "eng"
            let theirs = "\(google.path)?offset=\(gat)", label = labelFile("u:object_r:system_bpf_object_file:s0")
            let own = tmp.appendingPathComponent("label-bpf-own")
            _ = ask("ea_get -f \(own.path) /system/etc/bpf/memevents/bpfMemEvents.bpf security.selinux")
            let tag = (fm.contents(atPath: own.path)?.count ?? 0) > 0 ? own.path : label
            for (i, name) in ["memevents/bpfMemEventsTest.bpf", "bpfRingbufProg.bpf", "kernelWakelockDurationTest.bpf"].enumerated() where !exists("/system/etc/bpf/\(name)") {
                let file = tmp.appendingPathComponent("bpf\(i)")
                _ = run(tool, ["-R", "dump /system/etc/bpf/\(name) \(file.path)", theirs])
                guard (fm.contents(atPath: file.path)?.count ?? 0) > 0 else { continue }
                commands += ["write \(file.path) /system/etc/bpf/\(name)", "set_inode_field /system/etc/bpf/\(name) mode 0100644", "set_inode_field /system/etc/bpf/\(name) uid 0",
                             "set_inode_field /system/etc/bpf/\(name) gid 0", "ea_set -f \(tag) /system/etc/bpf/\(name) security.selinux"]
            }
        }
        // OxygenOS 12 has only init.zygote64_32.rc, and init (told "zygote64" by fitToEmulator) stops at "Unable to read config file
        // '/system/etc/init/hw/init.zygote64.rc'": no zygote. The file is made from the other one without the 32-bit half.
        if !exists("/system/etc/init/hw/init.zygote64.rc"), exists("/system/etc/init/hw/init.zygote64_32.rc") {
            let both = tmp.appendingPathComponent("zygote64_32.rc"), only = tmp.appendingPathComponent("init.zygote64.rc")
            _ = ask("dump /system/etc/init/hw/init.zygote64_32.rc \(both.path)")
            if let d = fm.contents(atPath: both.path) {
                var keep: [Substring] = [], inSecondary = false
                for line in String(decoding: d, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false) {
                    if line.hasPrefix("service zygote_secondary") { inSecondary = true; continue }
                    // the service's own lines: indented ones, comments and blank lines, up to the next section
                    if inSecondary { if let c = line.first, !c.isWhitespace, c != "#" { inSecondary = false } else { continue } }
                    if line.contains("zygote_secondary") { continue }
                    keep.append(line)
                }
                try? keep.joined(separator: "\n").write(to: only, atomically: true, encoding: .utf8)
                let label = labelFile("u:object_r:system_file:s0")
                commands += ["write \(only.path) /system/etc/init/hw/init.zygote64.rc", "ea_set -f \(label) /system/etc/init/hw/init.zygote64.rc security.selinux"]
            }
        }
        // The vendor part has no wifi supplicant library of its own on Android 13 and older: wpa_supplicant takes it from the system's
        // vndk apex. A maker's copy may differ from the one the base's wpa_supplicant was built with (MIUI 13: SIGABRT in
        // ISupplicantStaIface_onTransact, so no Wi-Fi at all). Google's copy is put into the image and mounted over the apex's file
        // as soon as apexd has activated the apexes.
        if let google, let gat = systemOffset(of: google), isExt4(google, at: gat), !exists("/system/etc/multiplatform-supplicant.rc") {
            func vndkSupplicants(_ path: String, _ tag: String) -> (name: String, libs: [String: Data])? {
                let listing = run(tool, ["-R", "ls /system/apex", path]).split(whereSeparator: { " \n\t".contains($0) }).map(String.init)
                guard let file = listing.first(where: { $0.hasPrefix("com.android.vndk.") && $0.hasSuffix(".apex") && $0.contains("current") }) else { return nil }
                let dir = tmp.appendingPathComponent("vndk-\(tag)"); try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let apex = dir.appendingPathComponent("a.apex")
                _ = run(tool, ["-R", "dump /system/apex/\(file) \(apex.path)", path])
                _ = run(URL(fileURLWithPath: "/usr/bin/unzip"), ["-o", "-q", apex.path, "apex_payload.img", "apex_manifest.pb", "-d", dir.path])
                let payload = dir.appendingPathComponent("apex_payload.img")
                guard let manifest = fm.contents(atPath: dir.appendingPathComponent("apex_manifest.pb").path),
                      let m = String(decoding: manifest, as: UTF8.self).range(of: "com.android.vndk.v\\d+", options: .regularExpression) else { return nil }
                let name = String(String(decoding: manifest, as: UTF8.self)[m])
                var libs: [String: Data] = [:]
                for lib in run(tool, ["-R", "ls /lib64", payload.path]).split(whereSeparator: { " \n\t".contains($0) }).map(String.init)
                where lib.hasPrefix("android.hardware.wifi.supplicant-V") && lib.hasSuffix("-ndk.so") {
                    let out = dir.appendingPathComponent(lib)
                    _ = run(tool, ["-R", "dump /lib64/\(lib) \(out.path)", payload.path])
                    if let d = fm.contents(atPath: out.path) { libs[lib] = d }
                }
                return (name, libs)
            }
            if let theirsApex = vndkSupplicants("\(google.path)?offset=\(gat)", "google"), let ours = vndkSupplicants(mine, "maker") {
                let different = ours.libs.filter { theirsApex.libs[$0.key] != nil && theirsApex.libs[$0.key] != $0.value }.keys.sorted()
                if !different.isEmpty {
                    let label = labelFile("u:object_r:system_file:s0")
                    let rc = tmp.appendingPathComponent("multiplatform-supplicant.rc")
                    var text = "on property:apexd.status=ready\n"
                    commands += ["mkdir /system/etc/multiplatform-lib", "ea_set -f \(label) /system/etc/multiplatform-lib security.selinux"]
                    for lib in different {
                        let file = tmp.appendingPathComponent("google-\(lib)"); try? theirsApex.libs[lib]?.write(to: file)
                        commands += ["write \(file.path) /system/etc/multiplatform-lib/\(lib)", "ea_set -f \(label) /system/etc/multiplatform-lib/\(lib) security.selinux"]
                        text += "    mount none /system/etc/multiplatform-lib/\(lib) /apex/\(ours.name)/lib64/\(lib) bind\n"
                    }
                    try? text.write(to: rc, atomically: true, encoding: .utf8)
                    commands += ["write \(rc.path) /system/etc/init/multiplatform-supplicant.rc", "ea_set -f \(label) /system/etc/init/multiplatform-supplicant.rc security.selinux"]
                }
            }
        }
        // Xiaomi's code that the base cannot serve. Each fix is a few bytes in a jar (see patchJar), found by the code around them:
        // - MiuiLightsService reads the "notifications" light from the platform's list, and that list holds only the lights the
        //   base's example lights HAL names, so its constructor fails with a NullPointerException and system_server dies. In
        //   services.jar the check "is the AIDL lights HAL there" (LightsService.populateAvailableLights) becomes a plain jump
        //   to the old path, which makes an object for every kind of light.
        // - Xiaomi's vibrator service waits for ever for their own vibrator HAL ("vibratorfeature"), unless the phone is one of a
        //   few it knows; the watchdog then restarts system_server again and again. The check for those phones always says yes.
        // The compiled copies (oat) of a changed jar are removed, because they would no longer match.
        /// A file in the image replaced by another with the old one's owner, mode and label.
        func replace(_ path: String, with new: URL, label: URL) {
            let old = ask("stat \(path)")
            func field(_ n: String) -> String { old.range(of: n + ":").map { String(old[$0.upperBound...].drop { $0 == " " }.prefix { $0.isNumber }) } ?? "" }
            _ = ask("ea_get -f \(label.path) \(path) security.selinux")
            commands += ["rm \(path)", "write \(new.path) \(path)", "set_inode_field \(path) mode 0100\(field("Mode").suffix(3))",
                         "set_inode_field \(path) uid \(field("User"))", "set_inode_field \(path) gid \(field("Group"))"]
            if (fm.contents(atPath: label.path)?.count ?? 0) > 0 { commands.append("ea_set -f \(label.path) \(path) security.selinux") }
        }
        // MediaTek's audio library: with the parameter library gone (see the texts below), FeatureOption::getValues() gets no text for
        // "MTK_AUDIO_NUMBER_OF_SPEAKER" and passes the null pointer to atoi, which kills audioserver. Where the lookup gives up it
        // now returns a short number text of the library's own.
        let mtk = "/system/lib64/libaudioutilmtk.so"
        if exists(mtk) {
            let lib = tmp.appendingPathComponent("mtk.so"), new = tmp.appendingPathComponent("mtk-fixed.so"), label = tmp.appendingPathComponent("label-mtk")
            _ = ask("dump \(mtk) \(lib.path)")
            if let d = fm.contents(atPath: lib.path), let fixed = optionTextPatch(d), (try? fixed.write(to: new)) != nil { replace(mtk, with: new, label: label) }
        }
        // Transsion's (HiOS, XOS) own list of screens names the real phone's display by its number. The emulator's screen has another
        // one, so no layout matches it and the default display never comes up (system_server: "Timeout waiting for default display
        // to be initialized", HiOS 13). Such a list is replaced by one that names the emulator's screen (the number is the same on
        // every emulator: it comes from the screen's fixed EDID). Only a list that does not already name it.
        let screens = ["/system/product/etc/displayconfig/display_layout_configuration.xml", "/product/etc/displayconfig/display_layout_configuration.xml"].first(where: exists)
        if let screens {
            let old = tmp.appendingPathComponent("layout-old.xml"), new = tmp.appendingPathComponent("layout-new.xml"), label = tmp.appendingPathComponent("label-layout")
            _ = ask("dump \(screens) \(old.path)")
            if let d = fm.contents(atPath: old.path), let text = String(data: d, encoding: .utf8), text.contains("<address>"), !text.contains("4619827259835644672"),
               (try? """
                <?xml version='1.0' encoding='utf-8' standalone='yes' ?>
                <layouts>
                  <layout>
                    <state>-1</state>
                    <display enabled="true" defaultDisplay="true">
                      <address>4619827259835644672</address>
                    </display>
                  </layout>
                </layouts>

                """.write(to: new, atomically: true, encoding: .utf8)) != nil {
                replace(screens, with: new, label: label)
            }
        }
        // Transsion's brightness lists (HiOS 14) give the emulator's screen a backlight curve with repeated points, and system_server
        // dies on it ("The control points must all have strictly increasing X values"). A screen file of its own for the emulator's
        // screen (the same number as above) gives a plain curve, so the lists are not read. Only where the folder exists, the file is
        // missing and the system is Transsion's.
        let transsion = ["/system/system_ext/framework/transsion-services.jar", "/system/framework/transsion-services.jar",
                         "/system/framework/transsion-res.apk"].contains(where: exists)      // HiOS 14 has only the last
        let screenFolder = ["/system/product/etc/displayconfig", "/product/etc/displayconfig"].first(where: exists)
            ?? ["/system/product/etc", "/product/etc"].first(where: exists).map { "\($0)/displayconfig" }      // HiOS 14 has no such folder
        if transsion, let folder = screenFolder, !exists("\(folder)/display_id_4619827259835644672.xml") {
            if !exists(folder) { commands += ["mkdir \(folder)", "ea_set -f \(labelFile("u:object_r:system_file:s0")) \(folder) security.selinux"] }
            let xml = tmp.appendingPathComponent("display-id.xml")
            if (try? """
                <?xml version="1.0" encoding="utf-8"?>
                <displayConfiguration>
                  <screenBrightnessMap>
                    <point><value>0.0</value><nits>2.0</nits></point>
                    <point><value>1.0</value><nits>500.0</nits></point>
                  </screenBrightnessMap>
                </displayConfiguration>

                """.write(to: xml, atomically: true, encoding: .utf8)) != nil {
                let label = labelFile("u:object_r:system_file:s0")
                commands += ["write \(xml.path) \(folder)/display_id_4619827259835644672.xml", "ea_set -f \(label) \(folder)/display_id_4619827259835644672.xml security.selinux"]
            }
        }
        // HiOS 14's virtualization APEX does not match its own signature ("SHA-256 digest of contents did not verify"), so the
        // package manager stops the boot. Without the file zygote misses framework-virtualization (SystemServiceRegistry), so
        // the base's own copy of the same Android version goes in its place.
        let virt = "/system/apex/com.android.virt.apex"
        if transsion, exists(virt), let google, let gat = systemOffset(of: google), isExt4(google, at: gat) {
            let theirs = "\(google.path)?offset=\(gat)", apex = tmp.appendingPathComponent("virt.apex"), label = tmp.appendingPathComponent("label-virt")
            _ = run(tool, ["-R", "dump \(virt) \(apex.path)", theirs])
            _ = run(tool, ["-R", "ea_get -f \(label.path) \(virt) security.selinux", theirs])
            if (fm.contents(atPath: apex.path)?.count ?? 0) > 0, (fm.contents(atPath: label.path)?.count ?? 0) > 0 {
                commands += ["rm \(virt)", "write \(apex.path) \(virt)", "ea_set -f \(label.path) \(virt) security.selinux",
                             "set_inode_field \(virt) mode 0100644", "set_inode_field \(virt) uid 0", "set_inode_field \(virt) gid 0"]
            }
        }
        // MagicOS 15 ships no wifi APEX at all, so framework-wifi is missing from the boot class path and zygote stops in
        // SystemServiceRegistry (NoClassDefFoundError). The base's copy of the same Android version goes in.
        if let google, let gat = systemOffset(of: google), isExt4(google, at: gat), exists("/system/apex"),
           !ask("ls /system/apex").contains("wifi") {
            let theirs = "\(google.path)?offset=\(gat)"
            let name = run(tool, ["-R", "ls /system/apex", theirs]).split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
                .map(String.init).first { $0.contains(".wifi") && ($0.hasSuffix(".apex") || $0.hasSuffix(".capex")) }
            let file = tmp.appendingPathComponent("wifi-apex"), label = tmp.appendingPathComponent("label-wifi")
            if let name {
                _ = run(tool, ["-R", "dump /system/apex/\(name) \(file.path)", theirs])
                _ = run(tool, ["-R", "ea_get -f \(label.path) /system/apex/\(name) security.selinux", theirs])
                if (fm.contents(atPath: file.path)?.count ?? 0) > 0, (fm.contents(atPath: label.path)?.count ?? 0) > 0 {
                    commands += ["write \(file.path) /system/apex/\(name)", "ea_set -f \(label.path) /system/apex/\(name) security.selinux",
                                 "set_inode_field /system/apex/\(name) mode 0100644", "set_inode_field /system/apex/\(name) uid 0", "set_inode_field /system/apex/\(name) gid 0"]
                }
            }
        }
        let xiaomi = ["/system/system_ext/framework/miui-services.jar", "/system/framework/miui-services.jar"].first(where: exists)
        let lightsCode: [UInt8?] = [0x54, nil, nil, nil, 0x38, 0x00, 0x06, 0x00, 0x70, 0x20, nil, nil, nil, 0x00, 0x28, 0x04, 0x70, 0x20, nil, nil, nil, 0x00]
        let vibratorCode: [UInt8?] = [0x38, 0x01, 0x03, 0x00, 0x28, nil, 0x1a, 0x01, nil, nil, 0x71, 0x20, nil, nil, 0x10, 0x00, 0x1a, 0x01, nil, nil, 0x71, 0x10, nil, nil, 0x01, 0x00, 0x0c, 0x01, 0x71, 0x10]
        // - Transsion's (Infinix, Tecno, itel) TranAmsExtImpl.getSkipOobeFlag asks MediaTek's nvram HAL, and without it getService()
        //   throws NoSuchElementException that the code does not catch, so system_server dies in systemReady. The call gives "null"
        //   instead, which the code handles ("nvram = null").
        let nvramCode: [UInt8?] = [0x71, 0x00, nil, nil, 0x00, 0x00, 0x0c, 0x02, 0x07, 0x21, 0x28, 0x05, 0x0d, 0x02, 0x6e, 0x10, nil, nil, 0x02, 0x00, 0x1a, 0x02]
        // - Honor's (MagicOS 14) FilteredPreloadAppManager asks their factory HAL in a pool thread (LoadFilteredPreloadRunnable.run), and
        //   without it getService() throws NoSuchElementException that nothing catches, which kills system_server. run() now does only
        //   what its ending does (counts the latch down, so nobody waits a minute for the data) and returns at once. Its first
        //   line (the log tag in v0) stays: the verifier takes the handler's registers from the code before it.
        let honorCode: [UInt8?] = [0x1a, 0x00, nil, nil, 0x1a, 0x01, nil, nil, 0x71, 0x20, nil, nil, 0x10, 0x00, 0x54, 0x51, 0x45, 0x53, 0x71, 0x10, 0xae, 0x7c, 0x01, 0x00, 0x0a, 0x01, 0x38, 0x01, 0x08, 0x00]
        //   MagicOS 13's run() handles a null service itself ("IHwFactoryInterface init failed!"), so there getService() only gives null:
        //   its invoke + move-result become "const/4 v1, 0" and no-ops. MagicOS 15 has the same code three times (FilteredPreloadAppManager
        //   and ActualPreloadAppManager, each handles null), so every place is patched.
        let honor13Code: [UInt8?] = [0x1b, 0x01, nil, nil, nil, nil, 0x71, 0x10, nil, nil, 0x01, 0x00, 0x0c, 0x01, 0x39, 0x01, 0x08, 0x00,
                                     0x1a, 0x02, nil, nil, 0x71, 0x20, nil, nil, 0x20, 0x00, 0x0e, 0x00]
        // - vivo's (OriginOS, Funtouch OS) LogicalDisplayMapper$1.run and DisplayManagerService$4.run set "sys.foldphone.status" and
        //   restart their "roundphone" service, which a system without it cannot do: SystemProperties.set throws a RuntimeException
        //   that nothing catches, and system_server dies (the thread "android.fg"). Both now return at once (they only serve round phones).
        let roundCode: [UInt8?] = [0x52, 0x20, nil, nil, 0x71, 0x10, nil, nil, 0x00, 0x00, 0x0c, 0x00, 0x1b, 0x01, nil, nil, nil, nil, 0x71, 0x20, nil, nil, 0x01, 0x00,
                                   0x1a, 0x00, nil, nil, 0x1b, 0x01, nil, nil, nil, nil, 0x71, 0x20, nil, nil, 0x10, 0x00, 0x1a, 0x00, nil, nil, 0x71, 0x20, nil, nil, 0x10, 0x00, 0x0e, 0x00]
        //   Funtouch OS 14 has the same two methods with other registers: there the ctl.stop/ctl.start calls become no-ops
        //   (the sys.foldphone.status line before them stays).
        let round14Code: [UInt8?] = [0x1b, nil, nil, nil, nil, nil, 0x71, 0x20, nil, nil, nil, 0x00, 0x1a, nil, nil, nil, 0x1b, nil, nil, nil, nil, nil,
                                     0x71, 0x20, nil, nil, nil, 0x00, 0x1a, nil, nil, nil, 0x71, 0x20, nil, nil, nil, 0x00, 0x0e, 0x00]
        // - OPlus' Telecom (realme UI 14) picks its Qualcomm or MediaTek code by ro.boot.hardware ("qcom…"/"mt…"); the emulator's
        //   "ranchu" is neither, so SocDecouplingCenter.requireSocProduce gives null and system_server dies in CallAudioManager.<init>.
        //   Its <clinit> now takes "Qualcomm" as true (the first bool getter + move-result become const/4 v0, 1 and no-ops). A system
        //   app's APK is read without checking its signature, so the changed classes.dex is accepted.
        let socCode: [UInt8?] = [0x22, 0x00, nil, nil, 0x70, 0x10, nil, nil, 0x00, 0x00, 0x69, 0x00, nil, nil, 0x71, 0x00, nil, nil, 0x00, 0x00, 0x0a, 0x00,
                                 0x6a, 0x00, nil, nil, 0x71, 0x00, nil, nil, 0x00, 0x00, 0x0a, 0x00, 0x6a, 0x00, nil, nil, 0x1c, 0x00]
        // - OPlus' Wi-Fi service (realme UI 14): OplusGtxController.validateExecutor() logs "cmd executor is null" and still returns
        //   true, so enableVerboseLogging calls a null mGtxCmd at boot (OplusWifiService.onBootPhase, system_server dies). It now
        //   returns false there.
        let gtxCode: [UInt8?] = [0x54, 0x11, nil, nil, 0x39, 0x01, 0x09, 0x00, 0x1a, 0x01, nil, nil, 0x1a, 0x00, nil, nil, 0x71, 0x20, nil, nil, 0x01, 0x00, 0x12, 0x11, 0x0f, 0x01]
        // - One UI 14: HealthRegCallbackAidl.registerCallback(ISehHealth, …) calls Samsung's own health HAL, which the emulator lacks
        //   (null), and the NPE kills BatteryService at boot. Its Slog.d call becomes "if-eqz v2 → return-void" (the log
        //   tag in v1 stays: the catch blocks use it).
        let sehHealthCode: [UInt8?] = [0x22, 0x00, nil, nil, 0x70, 0x10, nil, nil, 0x00, 0x00, 0x1b, 0x01, nil, nil, nil, nil, 0x6e, 0x20, nil, nil, 0x10, 0x00,
                                       0x6e, 0x20, nil, nil, 0x20, 0x00, 0x6e, 0x10, nil, nil, 0x00, 0x00, 0x0c, 0x00, 0x1a, 0x01, nil, nil, 0x71, 0x20, nil, nil, 0x01, 0x00,
                                       0x72, 0x20, nil, nil, 0x32, 0x00, 0x72, 0x10, nil, nil, 0x02, 0x00]
        // - Qualcomm's QPerformance.jar (realme UI 14): when an app starts, Performance$SendGameLaunchBroadcast calls the native
        //   perf_get_feedback_extn, which the GSI's library does not have (UnsatisfiedLinkError kills system_server). The call and
        //   its move-result become no-ops, so it gives 0 ("no feedback").
        let qperfCode: [UInt8?] = [0x63, 0x01, nil, nil, 0x12, 0xf2, 0x38, 0x01, 0x0b, 0x00, 0x63, 0x01, nil, nil, 0x39, 0x01, 0x07, 0x00, 0x70, 0x5d, nil, nil, nil, nil, 0x0a, 0x00, 0x28, 0x1b]
        // - One UI 14: with no Samsung health HAL, BatteryService never gets battery data (it comes only through ISehHealth's
        //   callback) and waits for it on the main thread forever, so the watchdog kills system_server. registerHealthCallback's
        //   wait loop becomes: give update() a fixed SehHealthInfo (battery 100 %, charging on AC, good, 25 °C, 4 V), then go on.
        //   The emulator has no real battery anyway. Every byte of the pattern is this build's own, so no other file changes.
        let batteryWait: [UInt8?] = [
            0x54, 0x82, 0xb7, 0x20, 0x1d, 0x02, 0x54, 0x83, 0x81, 0x20, 0x39, 0x03, 0x3b, 0x00, 0x62, 0x03, 0x51, 0x20, 0x22, 0x04, 0x61, 0x26, 0x70, 0x10,
            0x91, 0xf9, 0x04, 0x00, 0x1a, 0x05, 0x61, 0xf6, 0x6e, 0x20, 0x9c, 0xf9, 0x54, 0x00, 0x71, 0x00, 0xc8, 0x2f, 0x00, 0x00, 0x0b, 0x05, 0xbc, 0x05,
            0x6e, 0x30, 0x98, 0xf9, 0x54, 0x06, 0x1b, 0x05, 0x04, 0x2e, 0x01, 0x00, 0x6e, 0x20, 0x9c, 0xf9, 0x54, 0x00, 0x16, 0x05, 0xe8, 0x03, 0x6e, 0x30,
            0x98, 0xf9, 0x54, 0x06, 0x1a, 0x07, 0x08, 0x0e, 0x6e, 0x20, 0x9c, 0xf9, 0x74, 0x00, 0x6e, 0x10, 0xa5, 0xf9, 0x04, 0x00, 0x0c, 0x04, 0x71, 0x20,
            0xdb, 0xf1, 0x43, 0x00, 0x54, 0x83, 0xb7, 0x20, 0x6e, 0x30, 0x26, 0xf9, 0x53, 0x06, 0x28, 0xcc]
        let batteryFix: [UInt8] = [
            0x22, 0x03, 0xdb, 0x03, 0x70, 0x10, 0x5d, 0x13, 0x03, 0x00, 0x13, 0x04, 0x64, 0x00, 0x59, 0x34, 0x01, 0x03, 0x13, 0x04, 0xfa, 0x00, 0x59, 0x34,
            0x05, 0x03, 0x13, 0x04, 0xa0, 0x0f, 0x59, 0x34, 0x06, 0x03, 0x12, 0x24, 0x59, 0x34, 0x03, 0x03, 0x59, 0x34, 0xff, 0x02, 0x12, 0x14, 0x5c, 0x34,
            0x02, 0x03, 0x5c, 0x34, 0x07, 0x03, 0x22, 0x04, 0x91, 0x27, 0x70, 0x10, 0x61, 0xfe, 0x04, 0x00, 0x5b, 0x43, 0x25, 0x72, 0x6e, 0x20, 0xb6, 0x44,
            0x48, 0x00, 0x28, 0x14, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00]
        // - One UI 14: Samsung's Wi-Fi service calls its own Wi-Fi HAL (ISehWifi), which the emulator lacks, and the NPE kills
        //   system_server ("SemWifiHandlerThread"). The 8 methods that use it catch only ServiceSpecificException; their catch type
        //   becomes RuntimeException (the handlers only log the exception), so they give their "failed" value. Exact bytes of this
        //   build: the end of each method, its try and its handler list.
        let sehWifiCatches: [([UInt8], [UInt8])] = [
            ([0x11, 0x02, 0x0d, 0x04, 0x71, 0x30, 0xbe, 0x11, 0x40, 0x01, 0x11, 0x02, 0x05, 0x00, 0x00, 0x00, 0x06, 0x00, 0x01, 0x00, 0x01, 0x02, 0xa0, 0x02, 0x1d, 0xa4, 0x02, 0x0c],
             [0x11, 0x02, 0x0d, 0x04, 0x71, 0x30, 0xbe, 0x11, 0x40, 0x01, 0x11, 0x02, 0x05, 0x00, 0x00, 0x00, 0x06, 0x00, 0x01, 0x00, 0x01, 0x02, 0xa0, 0x02, 0x1d, 0xe3, 0x23, 0x0c]),
            ([0x11, 0x02, 0x0d, 0x03, 0x71, 0x30, 0xbe, 0x11, 0x30, 0x01, 0x11, 0x02, 0x00, 0x00, 0x05, 0x00, 0x00, 0x00, 0x07, 0x00, 0x01, 0x00, 0x01, 0x02, 0xa0, 0x02, 0x1e, 0xa4, 0x02, 0x0d],
             [0x11, 0x02, 0x0d, 0x03, 0x71, 0x30, 0xbe, 0x11, 0x30, 0x01, 0x11, 0x02, 0x00, 0x00, 0x05, 0x00, 0x00, 0x00, 0x07, 0x00, 0x01, 0x00, 0x01, 0x02, 0xa0, 0x02, 0x1e, 0xe3, 0x23, 0x0d]),
            ([0x11, 0x03, 0x0d, 0x05, 0x71, 0x30, 0xbe, 0x11, 0x50, 0x01, 0x11, 0x03, 0x07, 0x00, 0x00, 0x00, 0x16, 0x00, 0x01, 0x00, 0x01, 0x02, 0xa0, 0x02, 0x2f, 0xa4, 0x02, 0x1e],
             [0x11, 0x03, 0x0d, 0x05, 0x71, 0x30, 0xbe, 0x11, 0x50, 0x01, 0x11, 0x03, 0x07, 0x00, 0x00, 0x00, 0x16, 0x00, 0x01, 0x00, 0x01, 0x02, 0xa0, 0x02, 0x2f, 0xe3, 0x23, 0x1e]),
            ([0x0f, 0x02, 0x0d, 0x03, 0x71, 0x30, 0xbe, 0x11, 0x30, 0x01, 0x0f, 0x02, 0x00, 0x00, 0x05, 0x00, 0x00, 0x00, 0x06, 0x00, 0x01, 0x00, 0x01, 0x02, 0xa0, 0x02, 0x1e, 0xa4, 0x02, 0x0d],
             [0x0f, 0x02, 0x0d, 0x03, 0x71, 0x30, 0xbe, 0x11, 0x30, 0x01, 0x0f, 0x02, 0x00, 0x00, 0x05, 0x00, 0x00, 0x00, 0x06, 0x00, 0x01, 0x00, 0x01, 0x02, 0xa0, 0x02, 0x1e, 0xe3, 0x23, 0x0d]),
            ([0x0f, 0x02, 0x0d, 0x04, 0x71, 0x30, 0xbe, 0x11, 0x40, 0x01, 0x0f, 0x02, 0x05, 0x00, 0x00, 0x00, 0x05, 0x00, 0x01, 0x00, 0x01, 0x02, 0xa0, 0x02, 0x1d, 0xa4, 0x02, 0x0c],
             [0x0f, 0x02, 0x0d, 0x04, 0x71, 0x30, 0xbe, 0x11, 0x40, 0x01, 0x0f, 0x02, 0x05, 0x00, 0x00, 0x00, 0x05, 0x00, 0x01, 0x00, 0x01, 0x02, 0xa0, 0x02, 0x1d, 0xe3, 0x23, 0x0c]),
        ]
        // - Nothing OS 12: LightsService.getILightsExtension() asks for the lights HAL and, when there is none (null), still casts
        //   it to BinderProxy and calls getExtension() on it: the NPE kills system_server 2 s into the boot. "if-eqz (not a Binder)"
        //   becomes "if-nez (there is a service)", so no service gives null, as a local Binder already did.
        let lightsExtCode: [UInt8?] = [0x71, 0x10, nil, nil, 0x00, 0x00, 0x0c, 0x00, 0x20, 0x01, nil, nil, 0x12, 0x02, 0x38, 0x01, 0x0b, 0x00, 0x1a, 0x01, nil, nil,
                                       0x1a, 0x03, nil, nil, 0x71, 0x20, nil, nil, 0x31, 0x00, 0x1e, 0x06, 0x11, 0x02, 0x07, 0x01, 0x1f, 0x01]
        // - vivo's Android 15 (OriginOS 15) takes the old (HIDL) fingerprint path, and without such a HAL HidlToAidlSessionAdapter's
        //   setActiveGroup, enumerateEnrollments, getAuthenticatorIdForUpdateClient and generateChallenge call a null service: the NPE in
        //   "FingerprintHandler" kills system_server. The calls become no-ops (the two that give a number give 0).
        func supplierCall(_ invoke: [UInt8?], _ after: [UInt8?]) -> [UInt8?] { [0x54, nil, nil, nil, 0x72, 0x10, nil, nil, 0x00, 0x00, 0x0c, 0x00, 0x1f, 0x00, nil, nil] + invoke + after }
        let fingerGroup = supplierCall([0x72, 0x30, nil, nil, 0x20, 0x03], [0x0e, 0x00])
        let fingerList = supplierCall([0x72, 0x10, nil, nil, 0x00, 0x00], [0x0e, 0x00]), fingerNumber = supplierCall([0x72, 0x10, nil, nil, 0x00, 0x00], [0x0b, 0x00])
        // - The same on vivo's Android 16: "set the active user" ends as failed without the HAL and is started again at once, without end (the
        //   log flood and the queue slow the whole phone until the watchdog ends it). "if-nez (there is a HAL), go and tell it" becomes
        //   "if-eqz (there is none), go past telling it": the user counts as set.
        let fingerUser: [UInt8?] = [0x39, 0x04, 0x0f, 0x00, 0x1a, 0x04, nil, nil, 0x71, 0x20, nil, nil, 0x40, 0x00, 0x54, 0x84, nil, nil, 0x72, 0x30, nil, nil, 0x84, 0x01, 0x0e, 0x00, 0x0d, 0x02, 0x28, nil,
                                    0x54, 0x84, nil, nil, 0x6e, 0x10, nil, nil, 0x04, 0x00, 0x0c, 0x04, 0x6e, 0x30, nil, nil, 0x23, 0x04, 0x54, 0x84]
        // - vivo reports each question about a permission to its own service (vivo_behavior_service), which is not here: every call looks for it
        //   again, and the thousands of them at the start hold the "ActivityManager" thread until the watchdog ends system_server
        //   (OriginOS 16). The report (a call in a try of its own that only swallows errors) is left out.
        let behavior: [UInt8?] = [0x71, 0x00, nil, nil, 0x00, 0x00, 0x0c, 0x00, 0x6e, 0x10, nil, nil, 0x00, 0x00, 0x0c, 0x00, 0x71, 0x00, nil, nil, 0x00, 0x00, 0x0a, 0x01, 0x13, 0x02, nil, nil,
                                  0x6e, 0x30, nil, nil, 0x10, 0x02, 0x28, 0x03, 0x0d, 0x00, 0x28, 0xfe]
        let vivo = exists("/init.vivo.rc") ? "/system/framework/services.jar" : ""
        var patchedJars = [String: URL]()      // a jar can take more than one patch: the next one starts from the last result
        for (jarPath, code, at, bytes, needs) in [("/system/framework/services.jar", lightsCode, 4, [0x28, 0x06, 0, 0] as [UInt8], "MiuiLightsService"),
                                                 (xiaomi ?? "", vibratorCode, 0, [0, 0, 0, 0] as [UInt8], "vibratorfeature"),
                                                 ("/system/framework/transsion-services.jar", nvramCode, 0, [0x12, 0x02, 0, 0, 0, 0, 0, 0] as [UInt8], "nvram"),
                                                 ("/system/framework/services-magic.jar", honorCode, 4,
                                                  [0x54, 0x51, 0x45, 0x53, 0x71, 0x10, 0xad, 0x7c, 0x01, 0x00, 0x0c, 0x01, 0x6e, 0x10, 0x68, 0xfd, 0x01, 0x00, 0x0e, 0x00, 0, 0] as [UInt8], "honor"),
                                                 ("/system/framework/services-magic.jar", honor13Code, 6, [0x12, 0x01, 0, 0, 0, 0, 0, 0] as [UInt8], "honor13"),
                                                 ("/system/framework/services.jar", roundCode, 0, [0x0e, 0, 0, 0] as [UInt8], "round"),
                                                 ("/system/framework/services.jar", round14Code, 22, [UInt8](repeating: 0, count: 16), "round"),
                                                 ("/system/system_ext/priv-app/Telecom/Telecom.apk", socCode, 14, [0x12, 0x10, 0, 0, 0, 0, 0, 0] as [UInt8], "soc"),
                                                 ("/system/system_ext/framework/oplus-wifi-service.jar", gtxCode, 8, [0x12, 0x01, 0x0f, 0x01] + [UInt8](repeating: 0, count: 10), "gtx"),
                                                 ("/system/framework/services.jar", sehHealthCode, 40, [0x38, 0x02, 0x10, 0x00, 0x00, 0x00] as [UInt8], "sehhealth"),
                                                 ("/system/framework/services.jar", batteryWait, 14, batteryFix, "battery"),
                                                 ("/system/framework/services.jar", lightsExtCode, 14, [0x39, 0x00, 0x0b, 0x00] as [UInt8], "lightsext"),
                                                 ("/system/framework/semwifi-service.jar", sehWifiCatches[0].0.map { $0 }, 0, sehWifiCatches[0].1, "sehwifi"),
                                                 ("/system/framework/semwifi-service.jar", sehWifiCatches[1].0.map { $0 }, 0, sehWifiCatches[1].1, "sehwifi"),
                                                 ("/system/framework/semwifi-service.jar", sehWifiCatches[2].0.map { $0 }, 0, sehWifiCatches[2].1, "sehwifi"),
                                                 ("/system/framework/semwifi-service.jar", sehWifiCatches[3].0.map { $0 }, 0, sehWifiCatches[3].1, "sehwifi"),
                                                 ("/system/framework/semwifi-service.jar", sehWifiCatches[4].0.map { $0 }, 0, sehWifiCatches[4].1, "sehwifi"),
                                                 (vivo, fingerGroup, 16, [UInt8](repeating: 0, count: 6), "finger"),
                                                 (vivo, fingerList, 16, [UInt8](repeating: 0, count: 6), "finger"),
                                                 (vivo, fingerNumber, 16, [0x16, 0x00, 0, 0, 0, 0, 0, 0] as [UInt8], "finger"),
                                                 (vivo, fingerUser, 0, [0x38, 0x04, 0x18, 0x00] as [UInt8], "finger16"),
                                                 (vivo, behavior, 28, [UInt8](repeating: 0, count: 6), "behavior"),
                                                 ("/system/framework/QPerformance.jar", qperfCode, 18, [UInt8](repeating: 0, count: 8), "qperf")] where !jarPath.isEmpty && exists(jarPath) {
            let jar = tmp.appendingPathComponent("jar-\(labels)"), label = tmp.appendingPathComponent("label-jar-\(labels)"), new = tmp.appendingPathComponent("fixed-\(labels)")
            labels += 1
            if let last = patchedJars[jarPath] { try? fm.removeItem(at: jar); try? fm.copyItem(at: last, to: jar) } else { _ = ask("dump \(jarPath) \(jar.path)") }
            if needs == "MiuiLightsService" {       // only where Xiaomi's lights code is
                guard let known = xiaomi else { continue }
                let miui = tmp.appendingPathComponent("miui-\(labels).jar")
                _ = ask("dump \(known) \(miui.path)")
                guard let m = fm.contents(atPath: miui.path), m.range(of: Data("com/android/server/lights/MiuiLightsService".utf8)) != nil else { continue }
            }
            guard let j = fm.contents(atPath: jar.path), let fixed = patchJar(j, code, at: at, with: bytes, all: needs == "round" || needs == "finger" || needs == "behavior" || needs == "sehwifi" || needs == "honor13"), (try? fixed.write(to: new)) != nil else { continue }
            replace(jarPath, with: new, label: label)
            patchedJars[jarPath] = new
            let base = String(jarPath.dropLast(4)), name = (base as NSString).lastPathComponent, folder = (base as NSString).deletingLastPathComponent
            for dir in ["\(folder)/oat/arm64", "\(folder)/arm64"] {
                for ext in ["odex", "vdex", "art"] where exists("\(dir)/\(name).\(ext)") { commands.append("rm \(dir)/\(name).\(ext)") }
            }
        }
        // Xiaomi's and vivo's systems stop adbd a little after the boot is done (init.svc.adbd=stopped about 2 s after sys.boot_completed), and the
        // app talks to the device only through adb. A start file of our own starts it again whenever it has stopped after the boot.
        if !exists("/system/etc/init/multiplatform-adb.rc") {
            let rc = tmp.appendingPathComponent("multiplatform-adb.rc")
            try? "on property:init.svc.adbd=stopped && property:sys.boot_completed=1\n    start adbd\n".write(to: rc, atomically: true, encoding: .utf8)
            let label = labelFile("u:object_r:system_file:s0")
            commands += ["write \(rc.path) /system/etc/init/multiplatform-adb.rc", "ea_set -f \(label) /system/etc/init/multiplatform-adb.rc security.selinux"]
        }
        // OxygenOS 12 / Nothing OS 12: their libmedia builds a Qualcomm media profile path from the board's name and opens it
        // without looking whether it is there (CHECK(fopen) aborts zygote and mediaserver in a loop). The property that Android
        // reads first now names the emulator's own file.
        let libmedia = tmp.appendingPathComponent("libmedia.so")
        _ = ask("dump /system/lib64/libmedia.so \(libmedia.path)")
        var mediaLines: [String] = []
        if let m = fm.contents(atPath: libmedia.path), m.count > 0,
           ["media_profiles_khaje", "media_profiles_vendor.xml", "media_profiles_scuba"].contains(where: { m.range(of: Data($0.utf8)) != nil })
            || m.range(of: Data("media_profiles_V1_0.xml".utf8)) == nil {
            mediaLines.append("setprop media.settings.xml /vendor/etc/media_profiles_V1_0.xml")
        }
        // OPlus' mediaserverwrapper starts the 32-bit mediaserver (Exec format error here, exit 255 in a loop) unless this is set.
        if exists("/system/bin/mediaserverwrapper"), exists("/system/bin/mediaserver64") { mediaLines.append("setprop ro.mediaserver.64b.enable true") }
        if !mediaLines.isEmpty {
            let rc = tmp.appendingPathComponent("multiplatform-media.rc")
            try? ("on early-init\n" + mediaLines.map { "    \($0)\n" }.joined()).write(to: rc, atomically: true, encoding: .utf8)
            let label = labelFile("u:object_r:system_file:s0")
            commands += ["write \(rc.path) /system/etc/init/multiplatform-media.rc", "ea_set -f \(label) /system/etc/init/multiplatform-media.rc security.selinux"]
        }
        // Testing (MULTIPLATFORM_CRASHLOG): the crash log goes to the kernel log as well, for systems that die before adb is up.
        if ProcessInfo.processInfo.environment["MULTIPLATFORM_CRASHLOG"] != nil {
            let rc = tmp.appendingPathComponent("multiplatform-crashlog.rc")
            try? "on early-init\n    write /proc/sys/kernel/printk_devkmsg on\n\nservice mp_crashlog /system/bin/sh -c \"/system/bin/logcat -b crash -b system -b main *:E > /dev/kmsg\"\n    class core\n    user root\n    group root log\n    seclabel u:r:shell:s0\n".write(to: rc, atomically: true, encoding: .utf8)
            let label = labelFile("u:object_r:system_file:s0")
            commands += ["write \(rc.path) /system/etc/init/multiplatform-crashlog.rc", "ea_set -f \(label) /system/etc/init/multiplatform-crashlog.rc security.selinux"]
        }
        guard !commands.isEmpty else { return }
        let script = tmp.appendingPathComponent("script")
        try? (commands.joined(separator: "\n") + "\n").write(to: script, atomically: true, encoding: .utf8)
        _ = run(tool, ["-w", "-f", script.path, mine])
    }

    /// Settings that keep a system from starting here, each replaced in place by text of the
    /// same length:
    /// - Google's open-source base for Android 12 and 13 also starts the 32-bit half of Android.
    ///   Apple Silicon cannot run it, and its crash takes the whole system down again and again.
    ///   A system without a start file for "64-bit only" keeps the base's setting, and only its
    ///   32-bit half is pointed at a program that does not exist.
    /// - Generic systems restart the phone when the base names no VNDK version. Bases from
    ///   Android 15 on have none, so the phone would restart forever.
    /// Makers' systems only:
    /// - They restart the phone when a folder of /data cannot be encrypted. The emulator puts
    ///   files of its own into /data/misc first, so that always fails; "Attempt" goes on.
    /// - Infinix and Tecno refuse files of their own, because the list of allowed places spells
    ///   the path differently (/system_ext is a link here). Places nobody uses give way to it.
    /// - Their policy does not know the emulator's parts, and a release build of theirs ignores
    ///   the emulator's "permissive" setting, so the policy itself has to say it (letDomainsPass).
    /// - A release build does not start adb or asks for a key on its screen (Samsung also sets USB to "mtp" only). This app talks to
    ///   its devices through adb only, and Google's base has it open too.
    /// - A property may carry a label that only the phone's own vendor part defines. Android
    ///   then restarts at once; such a property gets the general label.
    /// - init is made permissive with MysticGSI's byte patch (their images have it already; others get it).
    /// - boringssl's self-check restarts the phone when its program is missing; its "reboot_on_failure" line becomes a comment.
    /// - A start file may still name the 32-bit half of Android, which Apple Silicon cannot run (Exec format error
    ///   kills the 64-bit half too); a service whose program is missing is only switched off by init, so the name gets a letter wrong.
    ///   The same holds for the old DRM daemon and the 32-bit media daemon. The abilist properties stay as they are: HyperOS 14's
    ///   PackageAbiHelperImpl.derivePackageAbi indexes the list with a system app that has only armeabi libs (length=0 crash in
    ///   system_server), so such apps keep a 32-bit ABI and just do not run here.
    /// - MediaTek's audio parameter library crashes audioserver, and OPlus' netd extension (Android 16 only) crashes netd:
    ///   the name of the library gets a letter wrong, so the caller's dlopen fails (not tried on a real image: no file to look at).
    /// - Xiaomi's lights code breaks when only the base's AIDL lights part is declared (see fitVendor).
    private static func fitToEmulator(_ f: FileHandle, system at0: Int, maker: Bool) throws {
        var texts = [("is not defined\n    exec - root -- /system/bin/reboot bootloader", "is not defined\n    #xec - root -- /system/bin/reboot bootloader")]
        if try contains("init.zygote64.rc", f, from: at0) || !contains("service zygote_secondary /system/bin/app_process32", f, from: at0) {
            texts.append(("ro.zygote=zygote64_32\n", "ro.zygote=zygote64\n##\n"))
        } else {
            texts.append(("service zygote_secondary /system/bin/app_process32", "service zygote_secondary /system/bin/app_process--"))
        }
        var bytes: [(Data, Data)] = []
        if maker {
            texts.append((" encryption=Require", " encryption=Attempt"))
            texts.append(("/system/vendor/overlay-subdir/", "/system/system_ext/framework/u"))
            texts.append(("\0/system/vendor/overlay/\0", "\0/system/system_ext/fram\0"))     // .apk files
            let room = "    # Create an unused USB gadget to allow sysfs testing"
            texts.append((room, "    start adbd".padding(toLength: room.count, withPad: " ", startingAt: 0)))
            texts.append(("\nro.adb.secure=1\n", "\nro.adb.secure=0\n"))
            texts.append(("\npersist.sys.usb.config=mtp\n", "\npersist.sys.usb.confix=mtp\n"))      // Samsung: would turn the base's "adb,mtp" into "mtp"
            if ProcessInfo.processInfo.environment["MULTIPLATFORM_DEBUGGABLE"] != nil { texts.append(("\nro.debuggable=0\n", "\nro.debuggable=1\n")) }
            for label in try unknownPropertyLabels(f) where label.count >= "default_prop".count {
                let old = "u:object_r:\(label):s0"
                texts.append((old, "u:object_r:default_prop:s0".padding(toLength: old.count, withPad: " ", startingAt: 0)))
            }
            try letDomainsPass(f, from: at0)
            // Their start script silences the kernel log, which the self-test needs.
            if ProcessInfo.processInfo.environment["MULTIPLATFORM_KERNEL"] != nil { texts.append(("\ndmesg -n 1\n", "\ndmesg -n 8\n")) }
            // init: security_setenforce(1) becomes (0), the same patch MysticGSI makes (Android 17's init has the second form).
            bytes.append((hexData("1F0400710001005420008052"), hexData("1F0400710001005400008052")))
            bytes.append((hexData("BF060071E8079F1A0801164A08010037E003162A"), hexData("BF060071E8079F1A0801164A1F2003D500008052")))
            texts += boringsslTexts
            // Some start files keep the 32-bit half even with "zygote64" set.
            if !texts.contains(where: { $0.0.hasPrefix("service zygote_secondary") }) {
                texts.append(("service zygote_secondary /system/bin/app_process32", "service zygote_secondary /system/bin/app_process--"))
            }
            // vivo (OriginOS 15) runs 32-bit apps through a translator; its zygote stops with SIGILL again and again here.
            texts.append(("service zygote_tango /system/bin/app_process32", "service zygote_tango /system/bin/app_process--"))
            texts.append(("service drm /system/bin/drmserver\n", "service drm /system/bin/drmserve-\n"))             // 32-bit only in some systems
            texts.append(("/system/bin/mediaserver32\n", "/system/bin/mediaserver3-\n"))
            texts.append(("\0libaudio_param_parser-sys@8.1.so\0", "\0libaudio_param_parser-sys@8.1.sx\0"))
            texts.append(("/libaudio_param_parser-sys@8.1.so\0", "/libaudio_param_parser-sys@8.1.sx\0"))
            if try contains("ro.system.build.version.sdk=36\n", f, from: at0) {
                // HyperOS 16's "internal problem" dialog comes from Build.isBuildConsistent(), which is true at once
                // for an "eng" build (the fingerprints of system and vendor never match with Google's base vendor part).
                texts.append(("\nro.build.type=user\n", "\nro.build.type=eng\n\n"))
                // ColorOS 17, realme UI 17: with this on, surfaceflinger waits without end for Qualcomm's GPU file (/sys/class/kgsl/...).
                texts.append(("\npersist.sys.renderengine.retry=1\n", "\npersist.sys.renderengine.retry=0\n"))
                texts.append(("\0liboplusNetd.so\0", "\0liboplusNetX.so\0"))
                texts.append(("/liboplusNetd.so\0", "/liboplusNetX.so\0"))
            }
        }
        let swaps = texts.map { (Data($0.0.utf8), Data($0.1.utf8)) } + bytes
        try scan(f, from: 0) { d, at in
            for (old, new) in swaps {
                var from = d.startIndex
                while let r = d.range(of: old, in: from..<d.endIndex) {
                    try f.seek(toOffset: at + UInt64(r.lowerBound - d.startIndex)); try f.write(contentsOf: new)
                    from = r.upperBound
                }
            }
            if maker, let (o, new) = platformName(d) { try f.seek(toOffset: at + UInt64(o)); try f.write(contentsOf: new) }
            // A permission may give its apps a group of the maker's vendor part (OxygenOS 12: vendor_launcher), which the base's
            // vendor part does not have: the group's id is -1, and zygote stops each such app ("setgroups failed"). Such lines
            // become comments of the same length.
            if maker {
                let open = Data("<group gid=\"vendor_".utf8), close = Data("/>".utf8)
                var from = d.startIndex
                while let r = d.range(of: open, in: from..<d.endIndex) {
                    from = r.upperBound
                    guard let c = d.range(of: close, in: r.upperBound..<min(d.endIndex, r.upperBound + 80)) else { continue }
                    let n = c.upperBound - r.lowerBound
                    try f.seek(toOffset: at + UInt64(r.lowerBound - d.startIndex))
                    try f.write(contentsOf: Data(("<!--" + String(repeating: " ", count: n - 7) + "-->").utf8))
                }
            }
            return true
        }
    }

    private static func hexData(_ s: String) -> Data {
        Data(stride(from: 0, to: s.count, by: 2).map { i in
            let a = s.index(s.startIndex, offsetBy: i); return UInt8(s[a..<s.index(a, offsetBy: 2)], radix: 16)!
        })
    }

    /// boringssl's self-check restarts the phone when the program is missing, which it is in the base's vendor part and some systems.
    private static let boringsslTexts = [("reboot_on_failure reboot,boringssl-self-check-failed", "#eboot_on_failure reboot,boringssl-self-check-failed")]

    /// The base's vendor part (a copy for this system) in makers' systems. Xiaomi's lights code (MiuiLightsService) fails when
    /// the lights HAL is declared as AIDL, because only the lights that HAL names get an object; with no AIDL declaration
    /// the platform takes the old path that makes one for every kind of light. The declaration gets a letter wrong
    /// and the example HAL's service is kept from starting (it could not register without it). Same-length swaps, as above.
    /// MIUI's own list of sensors (config_biometric_sensors) already registers a fingerprint sensor 0 with BiometricService, and
    /// the emulator's AIDL fingerprint HAL would register a second one (system_server: "Cannot register duplicate authenticator"),
    /// so for MIUI the fingerprint HAL is hidden the same way (`miui`).
    /// The emulator of Android 13 and newer mounts /vendor from the "vendor" partition inside the super partition of system.img (the
    /// separate vendor.img is then only attached, never mounted), so the same swaps are made there (`inSuper`, a range of system.img).
    /// Xiaomi's PackageAbiHelperImpl (HyperOS 14) finds the ABI of an app with 32-bit libs among its own list of "fake 32-bit"
    /// ABIs (Build.MI_FAKE_32BIT_SUPPORTED_32_BIT_ABIS, from the system's abilist32), but then indexes the platform's list
    /// (Build.SUPPORTED_32_BIT_ABIS) unless ro.vendor.mi_fake_32bit_support is true: that one is empty here (init gives a 64-bit
    /// zygote no 32-bit list, whatever the vendor says), so system_server dies with ArrayIndexOutOfBounds (length=0) in the scan.
    /// `fake32` adds the property to the vendor part (the app then has a 32-bit ABI and just does not run). MediaTek's code (vivo's
    /// Funtouch OS 14) does the same with its own list (Build.MTK_HBT_SUPPORTED_32_BIT_ABIS) unless ro.vendor.mtk.hbt_binfmt_misc_support
    /// is true, so that property is added too; every maker's system on Android 14 gets both (elsewhere they are simply not read). The three empty
    /// "..._for_attestation" lines in front give their room to the new line.
    /// Honor's and vivo's sensor service (and MIUI 14's) reads the emulator's sensor events with its own idea of their kinds and
    /// aborts system_server ("bad access: a wrong tag" in convertToSensorEvent), so for those the emulator's sensors HAL is
    /// hidden the same way (`sensors`): the phone then simply has no sensors, which app and permission tests do not need.
    /// One UI 12 keeps its APEX parts as folders ("flattened"). apexd reads such folders only when the vendor part says
    /// ro.apex.updatable is false; the base's says true, so nothing is mounted and linkerconfig finds no VNDK.
    static func flattenedApex(_ image: URL) -> Bool {
        guard let tool = debugfs, isExt4(image, at: 0) else { return false }
        let list = run(tool, ["-R", "ls -l /system/apex", image.path])
        return list.contains(" com.android.runtime\n") && !list.contains("com.android.runtime.apex") && !list.contains("com.android.runtime.capex")
    }

        static func fitVendor(_ url: URL, miui: Bool = false, fake32: Bool = false, sensors: Bool = false, flat: Bool = false, inSuper: (at: Int, size: Int)? = nil) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let f = try FileHandle(forUpdating: url); defer { try? f.close() }
        var texts = boringsslTexts + [
            ("<name>android.hardware.light</name>", "<name>android.hardware.ligh_</name>"),
            ("android.hardware.lights-service.example\n    class hal", "android.hardware.lights-service.example\n    class hax"),
        ]
        do {       // every maker: MagicOS 14 has the same duplicate-authenticator crash as MIUI
            texts.append(("<name>android.hardware.biometrics.fingerprint</name>", "<name>android.hardware.biometrics.fingerprin_</name>"))
            texts.append(("android.hardware.biometrics.fingerprint.IFingerprint/default\n    class hal", "android.hardware.biometrics.fingerprint.IFingerprint/default\n    class hax"))
        }
        if sensors {
            texts.append(("<name>android.hardware.sensors</name>", "<name>android.hardware.sensor_</name>"))
            for svc in ["vendor.sensors-hal-multihal /vendor/bin/hw/android.hardware.sensors-service.multihal",
                        "vendor.sensors-hal-2-1-multihal /vendor/bin/hw/android.hardware.sensors@2.1-service.multihal"] {
                texts.append(("service \(svc)\n    class hal", "service \(svc)\n    class hax"))
            }
        }
        if flat { texts.append(("\nro.apex.updatable=true\n", "\nro.apex.updatable=0\n##\n")) }
        if fake32 {
            let attestation = "ro.product.model_for_attestation=\nro.product.brand_for_attestation=\nro.product.name_for_attestation=\n"
            let line = "ro.vendor.mi_fake_32bit_support=true\nro.vendor.mtk.hbt_binfmt_misc_support=true\n"
            texts.append((attestation, line + "#" + String(repeating: " ", count: attestation.utf8.count - line.utf8.count - 2) + "\n"))
        }
        let swaps = texts.map { (Data($0.0.utf8), Data($0.1.utf8)) }
        let end = inSuper.map { UInt64($0.at + $0.size) } ?? UInt64.max
        try scan(f, from: UInt64(inSuper?.at ?? 0)) { d, at in
            guard at < end else { return false }
            let d = end - at < UInt64(d.count) ? d.prefix(Int(end - at)) : d
            for (old, new) in swaps {
                var from = d.startIndex
                while let r = d.range(of: old, in: from..<d.endIndex) {
                    try f.seek(toOffset: at + UInt64(r.lowerBound - d.startIndex)); try f.write(contentsOf: new)
                    from = r.upperBound
                }
            }
            return true
        }
        try f.synchronize()
    }

    /// A shared library whose function (the first exported symbol with `part` in its name) now returns at once: its first
    /// instruction becomes "ret" (arm64). Nil when the library is not a 64-bit arm ELF or has no such function.
    static func returnAtOnce(_ lib: Data, symbolContaining part: String) -> Data? {
        var b = [UInt8](lib)
        func u16(_ o: Int) -> Int { o + 2 <= b.count ? Int(b[o]) | Int(b[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        func u64(_ o: Int) -> Int { u32(o) | u32(o + 4) << 32 }
        guard b.count > 64, Array(b[0..<4]) == [0x7f, 0x45, 0x4c, 0x46], b[4] == 2, u16(18) == 183 else { return nil }
        let phoff = u64(32), shoff = u64(40), phentsize = u16(54), phnum = u16(56), shentsize = u16(58), shnum = u16(60)
        guard shoff > 0, shnum > 0 else { return nil }
        for i in 0..<shnum where u32(shoff + i * shentsize + 4) == 11 {         // SHT_DYNSYM
            let h = shoff + i * shentsize, symOff = u64(h + 24), symSize = u64(h + 32), link = u32(h + 40)
            let strOff = u64(shoff + link * shentsize + 24)
            for k in 0..<(symSize / 24) {
                let e = symOff + k * 24, nameAt = strOff + u32(e), value = u64(e + 8)
                guard value != 0, u16(e + 6) != 0, nameAt < b.count, let end = b[nameAt...].firstIndex(of: 0) else { continue }
                guard String(decoding: b[nameAt..<end], as: UTF8.self).contains(part) else { continue }
                // the virtual address to the place in the file, by the loadable segments
                for j in 0..<phnum {
                    let ph = phoff + j * phentsize
                    guard u32(ph) == 1, value >= u64(ph + 16), value < u64(ph + 16) + u64(ph + 32) else { continue }
                    let at = value - u64(ph + 16) + u64(ph + 8)
                    guard at + 4 <= b.count else { return nil }
                    b.replaceSubrange(at..<(at + 4), with: [0xC0, 0x03, 0x5F, 0xD6])
                    return Data(b)
                }
            }
        }
        return nil
    }

    /// Samsung's keystore2 (One UI) aborts in `get_rot_value` ("SehKeyMintExtension must be present") because the emulator has no such
    /// Samsung service: the code calls `expect` on the missing connection. The place that builds the panic message becomes the
    /// function's own error return instead (the error the connection attempt gave is handed back as `Err`, then the function's
    /// ordinary exit), so only that one request fails, and keystore2 lives. Found by the message's text, not by an address;
    /// nil when the file is not such a keystore2 (arm64) or the code around it is not of the known shape.
    static func keystoreNoAbort(_ bin: Data) -> Data? {
        var b = [UInt8](bin)
        func u16(_ o: Int) -> Int { o + 2 <= b.count ? Int(b[o]) | Int(b[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        func u64(_ o: Int) -> Int { u32(o) | u32(o + 4) << 32 }
        func word(_ o: Int) -> UInt32 { UInt32(truncatingIfNeeded: u32(o)) }
        guard b.count > 64, Array(b[0..<4]) == [0x7f, 0x45, 0x4c, 0x46], b[4] == 2, u16(18) == 183 else { return nil }
        let phoff = u64(32), phentsize = u16(54), phnum = u16(56)
        let message = Array("In get_rot_value::SehKeyMintExtension must be present.".utf8)
        guard let at = b.firstRange(of: message)?.lowerBound else { return nil }
        var found: Int?
        for j in 0..<phnum {
            let ph = phoff + j * phentsize
            guard u32(ph) == 1, u32(ph + 4) & 1 != 0 else { continue }                 // loadable, executable
            let off = u64(ph + 8), vaddr = u64(ph + 16), size = u64(ph + 32)
            // the message's address (it lies in a read-only segment of its own)
            var msgV: Int?
            for k in 0..<phnum {
                let q = phoff + k * phentsize
                if u32(q) == 1, at >= u64(q + 8), at < u64(q + 8) + u64(q + 32) { msgV = at - u64(q + 8) + u64(q + 16) }
            }
            guard let target = msgV else { return nil }
            var i = off + 8
            while i + 8 <= off + size {
                let w = word(i)
                // "adrp xN" and, at most three instructions later, "add xN, xN, #lo" (other loads may sit between them)
                if w & 0x9F00_0000 == 0x9000_0000, let n = (1...4).lazy.map({ word(i + 4 * $0) }).first(where: { $0 & 0xFFC0_0000 == 0x9100_0000 && Int($0 >> 5 & 31) == Int(w & 31) }),
                   Int(n & 31) == Int(w & 31) {
                    var imm = Int((w >> 5) & 0x7FFFF) << 2 | Int((w >> 29) & 3)
                    if imm & (1 << 20) != 0 { imm -= 1 << 21 }
                    let pc = vaddr + (i - off)
                    if (pc & ~0xFFF) + (imm << 12) + Int(n >> 10 & 0xFFF) == target { found = i; break }
                }
                i += 4
            }
            if found != nil { break }
        }
        guard let i = found, i >= 12 else { return nil }
        func put(_ v: UInt32, _ o: Int) { for k in 0..<4 { b[o + k] = UInt8(v >> UInt32(8 * k) & 255) } }
        // before it: "ldr x8, [sp, #n]" (the error of the failed connection), as the compiler lays out a panic block
        guard word(i - 4) & 0xFFC0_03FF == 0xF940_03E8 else { return nil }
        if word(i - 8) >> 26 != 5 {
            // Another build (One UI 12, 13, 15): the block follows the function's own return. The function hands an error back as
            // "mov w9, #1" then "stp x9, <error>, [x19]"; the same is done with the connection's error, then the way out is
            // the nearest "ldp x20, x19, [sp, #n]" before the block that a "ret" follows.
            guard let epi = (2...80).lazy.map({ i - 4 * $0 }).first(where: { o in o >= 0 && word(o) & 0xFFC0_7FFF == 0xA940_4FF4 && (1...8).contains { word(o + 4 * $0) == 0xD65F_03C0 } }),
                  (2...400).contains(where: { k in let o = i - 4 * k; return o >= 0 && word(o) == 0x5280_0029 && (1...3).contains { word(o + 4 * $0) & 0xFFFF_83FF == 0xA900_0269 } }) else { return nil }
            put(0x5280_0029, i)                                                          // mov w9, #1
            put(0xA900_2269, i + 4)                                                      // stp x9, x8, [x19]  (Err: the error)
            put(0x1400_0000 | UInt32(truncatingIfNeeded: ((epi - (i + 8)) / 4) & 0x3FF_FFFF), i + 8)       // b <the way out>
            return Data(b)
        }
        var rel = Int(word(i - 8) & 0x3FF_FFFF); if rel & (1 << 25) != 0 { rel -= 1 << 26 }
        let exit = i - 8 + rel * 4
        guard exit > 0, exit < i, (0..<16).contains(where: { word(exit + 4 * $0) == 0xD65F_03C0 }),
              (1...24).contains(where: { exit - 4 * $0 >= 0 && word(exit - 4 * $0) & 0xFFC0_03E0 == 0xA900_0260 }) else { return nil }     // an exit that returns, and stores a result through x19
        put(0xA900_7E68, i)                                                          // stp x8, xzr, [x19]  (Err: the error, then 0)
        put(0x1400_0000 | UInt32(truncatingIfNeeded: ((exit - (i + 4)) / 4) & 0x3FF_FFFF), i + 4)       // b exit
        return Data(b)
    }

    /// vivo's init (Funtouch OS 14): VMountVerifyPartitionsError logs "..., reboot into fastboot!" as FATAL (severity 6), which makes init
    /// abort and restart the phone into the bootloader when the partitions' AVB data cannot be opened. The severity of that one log call
    /// becomes ERROR (4): the message stays, init goes on. Found by the message's text and the "mov w3, #6" before the code that loads it;
    /// nil when the file is not such an init (arm64).
    static func verifyNoReboot(_ bin: Data) -> Data? {
        var b = [UInt8](bin)
        func u16(_ o: Int) -> Int { o + 2 <= b.count ? Int(b[o]) | Int(b[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        func u64(_ o: Int) -> Int { u32(o) | u32(o + 4) << 32 }
        func word(_ o: Int) -> UInt32 { UInt32(truncatingIfNeeded: u32(o)) }
        guard b.count > 64, Array(b[0..<4]) == [0x7f, 0x45, 0x4c, 0x46], b[4] == 2, u16(18) == 183 else { return nil }
        let phoff = u64(32), phentsize = u16(54), phnum = u16(56)
        guard let at = b.firstRange(of: Array(", reboot into fastboot!\0".utf8))?.lowerBound else { return nil }
        var target: Int?
        for k in 0..<phnum {
            let q = phoff + k * phentsize
            if u32(q) == 1, at >= u64(q + 8), at < u64(q + 8) + u64(q + 32) { target = at - u64(q + 8) + u64(q + 16) }
        }
        guard let want = target else { return nil }
        for j in 0..<phnum {
            let ph = phoff + j * phentsize
            guard u32(ph) == 1, u32(ph + 4) & 1 != 0 else { continue }                 // loadable, executable
            let off = u64(ph + 8), vaddr = u64(ph + 16), size = u64(ph + 32)
            var i = off
            while i + 8 <= off + size {
                let w = word(i), n = word(i + 4)
                if w & 0x9F00_0000 == 0x9000_0000, n & 0xFFC0_0000 == 0x9100_0000, Int(n >> 5 & 31) == Int(w & 31), Int(n & 31) == Int(w & 31) {      // x1, or (OriginOS 16) a saved register
                    var imm = Int((w >> 5) & 0x7FFFF) << 2 | Int((w >> 29) & 3)
                    if imm & (1 << 20) != 0 { imm -= 1 << 21 }
                    let pc = vaddr + (i - off)
                    if (pc & ~0xFFF) + (imm << 12) + Int(n >> 10 & 0xFFF) == want {
                        // the log call's severity: "mov w3, #6" a little before (the same call sets up the file and line)
                        guard let m = (1...24).first(where: { i - 4 * $0 >= off && word(i - 4 * $0) == 0x5280_00C3 }) else { return nil }
                        let o = i - 4 * m, v: UInt32 = 0x5280_0083                  // mov w3, #4
                        for k in 0..<4 { b[o + k] = UInt8(v >> UInt32(8 * k) & 255) }
                        return Data(b)
                    }
                }
                i += 4
            }
        }
        return nil
    }

    /// vivo's reader of the mount table (OriginOS 16: in init, libfs_mgr.so and vold) adds ",compress_algorithm=..." to the options of /data
    /// on every kernel from 6.1 on. The emulator's kernel does not know the option, so /data is never mounted and nothing starts. The
    /// block is left out: the check "is this /data?" in front of it (bl memcmp; cbnz w0, past the block) always jumps. Nil when the
    /// file (arm64) has no such place.
    static func noCompressOption(_ bin: Data) -> Data? {
        var b = [UInt8](bin)
        func u16(_ o: Int) -> Int { o + 2 <= b.count ? Int(b[o]) | Int(b[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        func u64(_ o: Int) -> Int { u32(o) | u32(o + 4) << 32 }
        func word(_ o: Int) -> UInt32 { UInt32(truncatingIfNeeded: u32(o)) }
        guard b.count > 64, Array(b[0..<4]) == [0x7f, 0x45, 0x4c, 0x46], b[4] == 2, u16(18) == 183,
              let at = b.firstRange(of: Array("\0,compress_algorithm=\0".utf8)).map({ $0.lowerBound + 1 }) else { return nil }
        let parts = (0..<u16(56)).map { u64(32) + $0 * u16(54) }.filter { u32($0) == 1 }.map { (run: u32($0 + 4) & 1 != 0, off: u64($0 + 8), vaddr: u64($0 + 16), size: u64($0 + 32)) }
        guard let home = parts.first(where: { at >= $0.off && at < $0.off + $0.size }) else { return nil }
        let want = at - home.off + home.vaddr
        for p in parts where p.run {
            for i in stride(from: p.off, to: p.off + p.size - 8, by: 4) {
                let w = word(i), n = word(i + 4)
                guard w & 0x9F00_0000 == 0x9000_0000, n & 0xFFC0_0000 == 0x9100_0000, n >> 5 & 31 == w & 31 else { continue }       // adrp, add
                var imm = Int((w >> 5) & 0x7FFFF) << 2 | Int((w >> 29) & 3)
                if imm & (1 << 20) != 0 { imm -= 1 << 21 }
                guard ((p.vaddr + i - p.off) & ~0xFFF) + (imm << 12) + Int(n >> 10 & 0xFFF) == want else { continue }
                for o in stride(from: i, to: max(p.off + 4, i - 0x300), by: -4) where word(o) & 0xFF80_001F == 0x3500_0000 && word(o - 4) >> 26 == 0x25 {
                    let words = word(o) >> 5 & 0x7FFFF                  // a jump forward (bit 23 clear), in instructions
                    guard o + Int(words) * 4 > i else { continue }
                    let v = 0x1400_0000 | words                         // b <the same place>
                    for k in 0..<4 { b[o + k] = UInt8(v >> UInt32(8 * k) & 255) }
                    return Data(b)
                }
            }
        }
        return nil
    }

    /// A jar with a few bytes of its code changed: `code` (nil = any byte) must be found exactly once among its dex files (`all`: at
    /// every place it is found, at least once), and `bytes` are written at `at` from where it starts. Nil when it is not found so.
    /// The dex files in a jar are stored, not compressed, so they are changed where they lie; the dex checksum and signature,
    /// and the jar's own checksum of the file, are written again.
    static func patchJar(_ jar: Data, _ code: [UInt8?], at: Int, with bytes: [UInt8], all: Bool = false) -> Data? {
        var b = [UInt8](jar)
        func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        func put32(_ v: Int, _ o: Int) { for i in 0..<4 { b[o + i] = UInt8(v >> (8 * i) & 255) } }
        guard b.count > 22, let first = code.first, let lead = first else { return nil }
        var eocd = b.count - 22
        while eocd >= 0, u32(eocd) != 0x06054b50 { eocd -= 1 }
        guard eocd >= 0 else { return nil }
        var entry = u32(eocd + 16), hits: [(start: Int, size: Int, local: Int, entry: Int, hit: Int)] = []
        for _ in 0..<u16(eocd + 10) {
            guard entry + 46 <= b.count, u32(entry) == 0x02014b50 else { return nil }
            let name = String(decoding: b[(entry + 46)..<(entry + 46 + u16(entry + 28))], as: UTF8.self)
            let local = u32(entry + 42), size = u32(entry + 24)
            if name.hasPrefix("classes"), name.hasSuffix(".dex"), u16(entry + 10) == 0, u32(entry + 20) == size {
                let start = local + 30 + u16(local + 26) + u16(local + 28)
                var i = start
                while i + code.count <= start + size {
                    if b[i] == lead, (0..<code.count).allSatisfy({ code[$0] == nil || code[$0] == b[i + $0] }) { hits.append((start, size, local, entry, i)) }
                    i += 1
                }
            }
            entry += 46 + u16(entry + 28) + u16(entry + 30) + u16(entry + 32)
        }
        guard hits.count == 1 || (all && !hits.isEmpty) else { return nil }
        for h in hits { for (k, v) in bytes.enumerated() { b[h.hit + at + k] = v } }
        for h in hits.filter({ x in hits.first(where: { $0.start == x.start })?.hit == x.hit }) {       // once for each dex file
            let sha = Array(Insecure.SHA1.hash(data: Data(b[(h.start + 32)..<(h.start + h.size)])))
            b.replaceSubrange((h.start + 12)..<(h.start + 32), with: sha)
            var x: UInt32 = 1, y: UInt32 = 0
            for v in b[(h.start + 12)..<(h.start + h.size)] { x = (x + UInt32(v)) % 65521; y = (y + x) % 65521 }
            put32(Int(y << 16 | x), h.start + 8)
            let crc = crc32(Data(b[h.start..<(h.start + h.size)]))
            put32(crc, h.local + 14); put32(crc, h.entry + 16)
        }
        return Data(b)
    }

    /// MediaTek's libaudioutilmtk.so with the "give up" return of its feature-text lookup (a null pointer) made a pointer to a
    /// standalone digit text ("1", else "2" or "0") in the library itself; nil when that code (or such a text) is not found exactly once.
    static func optionTextPatch(_ lib: Data) -> Data? {
        var b = [UInt8](lib)
        func word(_ o: Int) -> UInt32 { UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24 }
        // ldp x20, x19, [sp, #0x20]; mov x0, xzr; ldr x21, [sp, #0x10]; ldp x29, x30, [sp], #0x30; ret
        let tail: [UInt32] = [0xa9424ff4, 0xaa1f03e0, 0xf9400bf5, 0xa8c37bfd, 0xd65f03c0]
        guard b.count > 0x1000 else { return nil }
        var sites: [Int] = []
        var o = 0
        while o + 20 <= b.count { if word(o) == tail[0], (1..<5).allSatisfy({ word(o + 4 * $0) == tail[$0] }) { sites.append(o + 4) }; o += 4 }
        guard sites.count == 1, let site = sites.first else { return nil }
        // the file's first segment holds the texts and is mapped where it lies (offset = address)
        let limit = min(b.count - 1, 0x5000)
        guard let text = [0x31, 0x32, 0x30].lazy.compactMap({ digit in (1..<limit).first(where: { b[$0] == digit && b[$0 + 1] == 0 && b[$0 - 1] == 0 }) }).first,
              abs(text - site) < 0x80000 else { return nil }
        let diff = (text - site) & 0x1fffff
        let adr = UInt32(diff & 3) << 29 | 0x10000000 | UInt32(diff >> 2) << 5
        for i in 0..<4 { b[site + i] = UInt8(adr >> (8 * UInt32(i)) & 255) }
        return Data(b)
    }

    /// Property labels that no policy file of the whole image defines.
    private static func unknownPropertyLabels(_ f: FileHandle) throws -> [String] {
        func name(_ b: UInt8) -> Bool { (97...122).contains(b) || (48...57).contains(b) || b == 95 }
        let type = Data("(type ".utf8), label = Data("u:object_r:".utf8), end = Data(":s0".utf8)
        var known = Set<String>(), used = Set<String>()
        try scan(f, from: 0) { d, _ in
            for (mark, isType) in [(type, true), (label, false)] {
                var from = d.startIndex
                while let r = d.range(of: mark, in: from..<d.endIndex) {
                    var i = r.upperBound
                    while i < d.endIndex, i - r.upperBound < 100, name(d[i]) { i += 1 }
                    let word = String(decoding: d[r.upperBound..<i], as: UTF8.self)
                    if isType { if i < d.endIndex, d[i] == 41 { known.insert(word) } }
                    else if word.hasSuffix("_prop"), d[i...].starts(with: end) { used.insert(word) }
                    from = r.upperBound
                }
            }
            return true
        }
        return known.isEmpty ? [] : used.subtracting(known).sorted()
    }

    /// Makes every domain of the system's policy permissive. The lines take the place of
    /// "neverallow" rules, which are checked when a policy is made and not on the device.
    /// They stay in the file that defines the domains, so no unknown name can get in.
    private static func letDomainsPass(_ f: FileHandle, from at0: Int) throws {
        let mark = Data("(typeattributeset domain (".utf8), rule = Data("\n(neverallow".utf8)
        var places = Set<UInt64>()
        try scan(f, from: UInt64(at0)) { d, at in
            var from = d.startIndex
            while let r = d.range(of: mark, in: from..<d.endIndex) { places.insert(at + UInt64(r.lowerBound - d.startIndex)); from = r.upperBound }
            return true
        }
        for place in places {
            try f.seek(toOffset: place)
            guard var d = try f.read(upToCount: 1 << 23) else { continue }
            d = Data(d.prefix { $0 != 0 })      // to the end of this file
            guard let close = d.firstIndex(of: 41) else { continue }
            let names = String(decoding: d[mark.count..<close], as: UTF8.self).split(separator: " ")
            // Names with a version (adbd_34_0) are groups and cannot be permissive.
            guard !names.contains(where: { $0.contains("(") || $0.range(of: "_[0-9]+_[0-9]+$", options: .regularExpression) != nil }) else { continue }
            var left = names.map { Data("(typepermissive \($0))".utf8) }[...], from = close
            while !left.isEmpty, let r = d.range(of: rule, in: from..<d.endIndex) {
                let start = r.lowerBound + 1
                guard let stop = d[start...].firstIndex(of: 10) else { break }
                from = stop
                guard d[stop - 1] == 41 else { continue }
                var line = Data()
                while let next = left.first, line.count + next.count <= stop - start { line += next; left.removeFirst() }
                guard !line.isEmpty else { continue }
                line += Data(repeating: 32, count: stop - start - line.count)
                try f.seek(toOffset: place + UInt64(start)); try f.write(contentsOf: line)
            }
        }
    }

    /// Makers' code asks for the name of the phone's platform and breaks when it is empty, as
    /// it is in Google's base. The name takes its room from the next comment line of the file.
    private static func platformName(_ d: Data) -> (Int, Data)? {
        guard let key = d.range(of: Data("\nro.board.platform=\n".utf8)) else { return nil }
        let start = key.upperBound - 1, near = start..<min(start + 1024, d.endIndex), name = Data("ranchu".utf8)
        guard let line = d.range(of: Data("\n####################".utf8), in: near) else { return nil }
        return (start - d.startIndex, name + d[start...line.lowerBound] + d[(line.lowerBound + 1 + name.count)..<line.upperBound])
    }

    private static func contains(_ text: String, _ f: FileHandle, from: Int) throws -> Bool {
        let t = Data(text.utf8); var found = false
        try scan(f, from: UInt64(from)) { d, _ in found = d.range(of: t) != nil; return !found }
        return found
    }

    /// Hands the file over piece by piece, each a little longer than the step so that nothing
    /// is cut in two. `work` returns false to stop.
    private static func scan(_ f: FileHandle, from: UInt64, _ work: (Data, UInt64) throws -> Bool) throws {
        let end = try f.seekToEnd(), step: UInt64 = 1 << 23
        var at = from, go = true
        while go, at < end {
            try autoreleasepool {
                try f.seek(toOffset: at)
                guard let d = try f.read(upToCount: Int(step) + 2048) else { go = false; return }
                go = try work(d, at)
            }
            at += step
        }
    }

    private static func unpackedSize(_ url: URL) throws -> Int {
        let f = try FileHandle(forReadingFrom: url); defer { try? f.close() }
        if format(url) == .sparse, let h = try f.read(upToCount: 28) { return h.u32(12) * h.u32(16) }
        return Int(try f.seekToEnd())
    }

    /// Writes the partition, expanding Android's sparse format on the way.
    private static func copy(_ url: URL, into out: FileHandle, at start: Int) throws {
        let f = try FileHandle(forReadingFrom: url); defer { try? f.close() }
        func pour(_ n: Int) throws {
            var left = n
            while left > 0 {
                let got = try autoreleasepool { () -> Int in
                    guard let d = try f.read(upToCount: min(left, 1 << 23)), !d.isEmpty else { return 0 }
                    try out.write(contentsOf: d); return d.count
                }
                if got == 0 { throw SetupError(L("eIncomplete")) }
                left -= got
            }
        }
        guard format(url) == .sparse, let h = try f.read(upToCount: 28) else {
            let n = Int(try f.seekToEnd()); try f.seek(toOffset: 0); try out.seek(toOffset: UInt64(start)); try pour(n); return
        }
        let block = h.u32(12), chunkHead = h.u16(10)
        try f.seek(toOffset: UInt64(h.u16(8)))
        var at = start
        for _ in 0..<h.u32(20) {
            guard let c = try f.read(upToCount: chunkHead), c.count == chunkHead else { throw SetupError(L("eIncomplete")) }
            let bytes = c.u32(4) * block
            try out.seek(toOffset: UInt64(at))
            switch c.u16(0) {
            case 0xCAC1: try pour(bytes); at += bytes
            case 0xCAC2:
                let v = try f.read(upToCount: 4) ?? Data()
                // New space already reads as zeros.
                if v != Data(count: 4) {
                    let piece = Data((0..<(1 << 20) / 4).flatMap { _ in v }); var left = bytes
                    while left > 0 { try out.write(contentsOf: piece.prefix(left)); left -= min(left, piece.count) }
                }
                at += bytes
            case 0xCAC3: at += bytes
            case 0xCAC4: _ = try f.read(upToCount: 4)
            default: throw SetupError("Unknown part in the system file.")
            }
        }
    }

    /// The .img inside a .gz, .xz, .zip or .7z download, or the file itself.
    static func unpack(_ file: URL, into dir: URL) async throws -> URL {
        let out = dir.appendingPathComponent("system-part.img")
        let sh = URL(fileURLWithPath: "/bin/sh")
        let r: ToolResult
        switch file.pathExtension.lowercased() {
        case "img": return file
        case "gz": r = await runTool(sh, ["-c", "/usr/bin/gunzip -c \"$1\" > \"$2\"", "sh", file.path, out.path])
        case "xz": r = await runTool(URL(fileURLWithPath: "/usr/bin/compression_tool"), ["-decode", "-a", "lzma", "-i", file.path, "-o", out.path])
        case "zip", "7z":
            // Only the system image is taken out, under a name of our own choosing.
            let list = await runTool(URL(fileURLWithPath: "/usr/bin/bsdtar"), ["-tf", file.path]).output.split(whereSeparator: \.isNewline).map(String.init)
            let images = list.filter { $0.lowercased().hasSuffix(".img") }
            guard let pick = images.first(where: { $0.lowercased().contains("system") && !$0.lowercased().contains("system_ext") }) ?? (images.count == 1 ? images[0] : nil) else {
                throw SetupError(L("eNoImage"))
            }
            r = await runTool(sh, ["-c", "/usr/bin/bsdtar -xOf \"$1\" \"$2\" > \"$3\"", "sh", file.path, pick, out.path])
        default: throw SetupError(L("ePickType"))
        }
        guard r.status == 0 else { throw SetupError(L("eUnpack", String(r.output.suffix(200)))) }
        return out
    }

    /// Google's image for the base + a system file → a folder the emulator can start from.
    static func build(_ sys: InstalledSystem, base: URL, file: URL) async throws {
        let fm = FileManager.default
        let work = systemsURL.appendingPathComponent(".making-\(sys.id)")
        try? fm.removeItem(at: work); try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let part = try await unpack(file, into: work)
        guard format(part) != .unknown else { throw SetupError(L("eNotAndroid")) }
        let made = work.appendingPathComponent("image")
        // An APFS clone: only the new system takes space.
        let r = await runTool(URL(fileURLWithPath: "/bin/cp"), ["-c", "-R", base.path, made.path])
        guard r.status == 0 else { throw SetupError("Could not copy the base. \(r.output.suffix(200))") }
        for extra in ["ramdisk-magisk.img", "ramdisk.img.backup", "ramdisk.img.orig-backup", "package.xml"] { try? fm.removeItem(at: made.appendingPathComponent(extra)) }
        let maker = sys.family != "LineageOS"
        try await Task.detached { try replaceSystem(in: made.appendingPathComponent("system.img"), with: part, maker: maker, base: base) }.value
        if maker {
            let miui = sys.family == "MIUI", fake32 = sys.api == 34, inSystem = partitionRange(of: made.appendingPathComponent("system.img"), named: "vendor")
            let sensors = ["MagicOS", "OriginOS", "Funtouch OS"].contains(sys.family) || sys.name == "MIUI 14"
            let flat = flattenedApex(part)
            try await Task.detached {
                try fitVendor(made.appendingPathComponent("vendor.img"), miui: miui, fake32: fake32, sensors: sensors, flat: flat)
                if let inSystem { try fitVendor(made.appendingPathComponent("system.img"), miui: miui, fake32: fake32, sensors: sensors, flat: flat, inSuper: inSystem) }
            }.value
        }
        try sys.save(in: made)
        try? fm.removeItem(at: sys.dir)
        try fm.moveItem(at: made, to: sys.dir)
    }
}
