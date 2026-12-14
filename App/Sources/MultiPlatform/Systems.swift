import Foundation
import CryptoKit

// Android systems other than Google's: LineageOS, and the makers' own (One UI, HyperOS…).
//
// They come as a GSI, a generic system partition that runs on any standard Android base.
// Google's emulator image is such a base: it keeps its kernel and drivers, and only the
// "system" partition inside its "super" partition is replaced. MultiPlatform does that on a
// copy, so Google's own image is never changed.

/// A system the app downloads by itself, from the people who build it. Each one was
/// started in the emulator first. The list is systems.json, shipped inside the app; a newer copy from
/// the project's repository replaces it, so a moved file needs no new release of the app.
struct SystemBuild: Identifiable, Hashable, Codable {
    let id: String          // folder name
    let name: String        // "LineageOS 22.2"
    let api: Int            // the Google base it runs on
    let gb: Double          // download size
    let play: Bool          // Google Play is inside
    let sha256: String      // the file is refused when it differs, whatever mirror it came from
    let urls: [URL]         // tried in order
}

/// By the repository's number: it stays the same when the repository or its owner is renamed.
private let remoteList = URL(string: "https://api.github.com/repositories/1348913020/contents/systems.json")!
func bundledBuilds() -> [SystemBuild] {
    Bundle.main.url(forResource: "systems", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        .flatMap { try? JSONDecoder().decode([SystemBuild].self, from: $0) } ?? []
}
func latestBuilds() async -> [SystemBuild] {
    var q = URLRequest(url: remoteList, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
    q.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
    guard let (d, r) = try? await URLSession.shared.data(for: q), (r as? HTTPURLResponse)?.statusCode == 200,
          let list = try? JSONDecoder().decode([SystemBuild].self, from: d), !list.isEmpty,
          // The id becomes a folder name and the files are system images: nothing odd, nothing unencrypted.
          list.allSatisfy({ sanitizedID($0.id) == $0.id && !$0.id.hasPrefix(".") && $0.urls.allSatisfy { $0.scheme == "https" } }) else { return bundledBuilds() }
    return list
}

/// A maker's system. These are unofficial ports made by others, so the app opens their
/// page and takes the file the person chose; it neither hosts nor fetches them.
struct MakerSystem: Identifiable, Hashable {
    let name: String, makers: String, versions: String, short: String
    let folder: String
    var real: URL?          // the maker's real phones over the internet
    var id: String { name }
    var page: URL { URL(string: "https://sourceforge.net/projects/mystic-gsi-updates/files/\(folder)/")! }
}

private let streaming = URL(string: "https://developer.android.com/studio/run/android-device-streaming")!
let makerSystems: [MakerSystem] = [
    .init(name: "One UI", makers: "Samsung", versions: "14–16", short: "S", folder: "OneUI", real: URL(string: "https://developer.samsung.com/remote-test-lab")!),
    .init(name: "HyperOS", makers: "Xiaomi, Redmi, Poco", versions: "14–16", short: "H", folder: "HyperOS", real: streaming),
    .init(name: "MIUI", makers: "Xiaomi, Redmi, Poco", versions: "12–13", short: "M", folder: "MIUI", real: streaming),
    .init(name: "OriginOS", makers: "Vivo, iQOO", versions: "13–15", short: "V", folder: "OriginOS", real: streaming),
    .init(name: "Funtouch OS", makers: "Vivo, iQOO", versions: "13–14", short: "F", folder: "FuntouchOS", real: streaming),
    .init(name: "HiOS", makers: "Tecno", versions: "13–15", short: "T", folder: "Tecno", real: streaming),
    .init(name: "XOS", makers: "Infinix", versions: "12–13", short: "I", folder: "XOS", real: streaming),
    .init(name: "MagicOS", makers: "Honor", versions: "14–16", short: "HN", folder: "Honor"),
    .init(name: "ColorOS", makers: "Oppo", versions: "14–16", short: "C", folder: "ColorOS", real: streaming),
    .init(name: "OxygenOS", makers: "OnePlus", versions: "14–16", short: "O", folder: "Oxygen", real: streaming),
    .init(name: "realme UI", makers: "Realme", versions: "13–15", short: "R", folder: "RealmeUI"),
    .init(name: "Nothing OS", makers: "Nothing", versions: "15–16", short: "N", folder: "Nothing"),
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
    static func replaceSystem(in image: URL, with gsi: URL) throws {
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
        try fitToEmulator(f)
        try f.synchronize()
    }

    /// Two settings that keep a system from starting here, each replaced in place by text of
    /// the same length:
    /// - Google's open-source base for Android 12 and 13 also starts the 32-bit half of Android.
    ///   Apple Silicon cannot run it, and its crash takes the whole system down again and again.
    /// - Generic systems restart the phone when the base names no VNDK version. Bases from
    ///   Android 15 on have none, so the phone would restart forever.
    private static func fitToEmulator(_ f: FileHandle) throws {
        let swaps = [("ro.zygote=zygote64_32\n", "ro.zygote=zygote64\n##\n"),
                     ("is not defined\n    exec - root -- /system/bin/reboot bootloader", "is not defined\n    #xec - root -- /system/bin/reboot bootloader")]
            .map { (Data($0.0.utf8), Data($0.1.utf8)) }
        let end = try f.seekToEnd(), step: UInt64 = 1 << 23
        var at: UInt64 = 0
        while at < end {
            try autoreleasepool {
                try f.seek(toOffset: at)
                guard let d = try f.read(upToCount: Int(step) + 128) else { return }
                for (old, new) in swaps {
                    var from = d.startIndex
                    while let r = d.range(of: old, in: from..<d.endIndex) {
                        try f.seek(toOffset: at + UInt64(r.lowerBound - d.startIndex)); try f.write(contentsOf: new)
                        from = r.upperBound
                    }
                }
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
                if got == 0 { throw SetupError("The system file is incomplete.") }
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
            guard let c = try f.read(upToCount: chunkHead), c.count == chunkHead else { throw SetupError("The system file is incomplete.") }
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
                throw SetupError("There is no system image in this file.")
            }
            r = await runTool(sh, ["-c", "/usr/bin/bsdtar -xOf \"$1\" \"$2\" > \"$3\"", "sh", file.path, pick, out.path])
        default: throw SetupError("Choose an .img, .gz, .xz, .zip or .7z file.")
        }
        guard r.status == 0 else { throw SetupError("Could not unpack the file. \(r.output.suffix(200))") }
        return out
    }

    /// Google's image for the base + a system file → a folder the emulator can start from.
    static func build(_ sys: InstalledSystem, base: URL, file: URL) async throws {
        let fm = FileManager.default
        let work = systemsURL.appendingPathComponent(".making-\(sys.id)")
        try? fm.removeItem(at: work); try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let part = try await unpack(file, into: work)
        guard format(part) != .unknown else { throw SetupError("This file is not an Android system image.") }
        let made = work.appendingPathComponent("image")
        // An APFS clone: only the new system takes space.
        let r = await runTool(URL(fileURLWithPath: "/bin/cp"), ["-c", "-R", base.path, made.path])
        guard r.status == 0 else { throw SetupError("Could not copy the base. \(r.output.suffix(200))") }
        for extra in ["ramdisk-magisk.img", "ramdisk.img.backup", "ramdisk.img.orig-backup", "package.xml"] { try? fm.removeItem(at: made.appendingPathComponent(extra)) }
        try await Task.detached { try replaceSystem(in: made.appendingPathComponent("system.img"), with: part) }.value
        try sys.save(in: made)
        try? fm.removeItem(at: sys.dir)
        try fm.moveItem(at: made, to: sys.dir)
    }
}
