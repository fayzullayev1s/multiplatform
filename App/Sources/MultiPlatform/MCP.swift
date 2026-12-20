import AppKit
import SwiftUI

// An AI (Claude, Codex, Antigravity, a local model in any MCP host) can run the app.
//
//   AI host ⇄ stdin/stdout ⇄ `MultiPlatform mcp` ⇄ ai.sock ⇄ the open window
//
// The `mcp` process only passes calls on. The window does the work with the same code as
// its own buttons, so everything the AI does is seen there. If the app is closed, the first
// call opens it. Nothing here erases: a device can only go to the Trash.

private let socketPath = supportURL.appendingPathComponent("ai.sock").path

// MARK: - Tools

private typealias Arg = (name: String, type: String, text: String, must: Bool)
private struct Tool { let name: String, text: String, reads: Bool, args: [Arg] }

private let deviceArg: Arg = ("device", "string", "Name or id of the device, as list_devices gives it", true)
private let screens = ["phone_full_hd", "phone_hd", "phone_quad_hd", "tablet_small", "tablet_large", "widescreen"]     // the order of `resolutions`
private let kinds: [(String, Kind)] = [("play_store", .playStore), ("play_store_root", .playStoreRoot), ("root", .root)]

private let tools: [Tool] = [
    Tool(name: "list_devices", text: "Lists the Android devices of this Mac with their state, system, screen, memory and cores, and the devices in the Trash. Call this first.", reads: true, args: []),
    Tool(name: "list_systems", text: "Lists what create_device can make: Google's Android versions and phone makers' systems (One UI, HyperOS, ColorOS and others), each with its download size or \"downloaded\".", reads: true, args: []),
    Tool(name: "create_device", text: "Creates a device. A system that is not on this Mac yet is downloaded first (1.5 to 7 GB), so this can take long: follow it with check_progress.", reads: false, args: [
        ("system", "string", "\"Android\" for Google's own (default), or a system from list_systems such as \"One UI\"", false),
        ("android", "string", "Android version, for example \"14\". Default: 12 for Google's Android, the newest one for other systems", false),
        ("type", "string", "Only for Google's Android: play_store (default), play_store_root or root", false),
        ("name", "string", "Name of the new device", false),
        ("count", "integer", "How many, 1 to 8. Default 1", false),
        ("screen", "string", "One of: \(screens.joined(separator: ", ")). Default phone_full_hd", false),
        ("memory_mb", "integer", "One of: \(ramOptions.map(String.init).joined(separator: ", ")). Default 4096", false),
        ("cores", "integer", "One of: \(coreOptions.map(String.init).joined(separator: ", ")). Default 4", false)]),
    Tool(name: "start_device", text: "Starts a device and waits until Android is ready.", reads: false, args: [deviceArg, ("cold", "boolean", "true starts without the saved state, for a device that is stuck", false)]),
    Tool(name: "stop_device", text: "Stops a running device. Its state is saved.", reads: false, args: [deviceArg]),
    Tool(name: "clone_device", text: "Makes independent copies of a stopped device, with its apps and accounts.", reads: false, args: [deviceArg, ("count", "integer", "How many copies, 1 to 8. Default 1", false)]),
    Tool(name: "change_device", text: "Renames a stopped device or changes its screen, memory or cores. Give only what should change.", reads: false, args: [deviceArg,
        ("name", "string", "New name", false), ("screen", "string", "One of: \(screens.joined(separator: ", "))", false),
        ("memory_mb", "integer", "One of: \(ramOptions.map(String.init).joined(separator: ", "))", false), ("cores", "integer", "One of: \(coreOptions.map(String.init).joined(separator: ", "))", false)]),
    Tool(name: "install_app", text: "Installs an .apk file of this Mac on a device. Starts the device if it is off.", reads: false, args: [deviceArg, ("path", "string", "Full path of the .apk file", true)]),
    Tool(name: "take_screenshot", text: "Returns a picture of the screen of a running device.", reads: true, args: [deviceArg]),
    Tool(name: "move_to_trash", text: "Moves a stopped device to the app's Trash. It can be brought back with restore_device.", reads: false, args: [deviceArg]),
    Tool(name: "restore_device", text: "Brings a device back from the Trash.", reads: false, args: [("device", "string", "Its name, as list_devices gives it under trash", true)]),
    Tool(name: "check_progress", text: "Says what is still being done and how the last actions ended. Call it after an answer that says \"still working\".", reads: true, args: [("wait_seconds", "integer", "Wait up to this long for the work to end, 0 to 45. Default 0", false)]),
]

// MARK: - The `mcp` process: JSON-RPC on stdin and stdout

enum MCPBridge {
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    private static let out = NSLock(), opening = NSLock()
    nonisolated(unsafe) private static var client = "AI"

    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let calls = DispatchGroup()
        while let line = readLine() {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            guard let m = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { send(id: NSNull(), error: -32700, "This is not a JSON-RPC message."); continue }
            guard let method = m["method"] as? String else { continue }      // an answer to something never asked
            guard let id = m["id"], !(id is NSNull) else { continue }        // a notification
            let p = m["params"] as? [String: Any] ?? [:]
            switch method {
            case "initialize":
                let info = p["clientInfo"] as? [String: Any]
                client = nice(info?["title"] as? String ?? info?["name"] as? String ?? "AI")
                let asked = p["protocolVersion"] as? String ?? ""
                send(id: id, result: ["protocolVersion": versions.contains(asked) ? asked : versions[0], "capabilities": ["tools": [String: Any]()],
                                      "serverInfo": ["name": "multiplatform", "title": "MultiPlatform", "version": appVersion],
                                      "instructions": "Runs Android devices on this Mac through the MultiPlatform app. The person sees every action in its window. Start with list_devices. Long work goes on after the answer: follow it with check_progress."])
            case "ping": send(id: id, result: [:])
            case "tools/list": send(id: id, result: ["tools": tools.map(describe)])
            case "tools/call":
                guard let name = p["name"] as? String, tools.contains(where: { $0.name == name }) else {
                    send(id: id, error: -32602, "There is no tool \"\(p["name"] as? String ?? "")\". There are: \(tools.map(\.name).joined(separator: ", "))."); continue
                }
                let args = p["arguments"] as? [String: Any] ?? [:], who = client
                // Each call has its own thread: a long one does not hold up the others.
                calls.enter()
                Thread.detachNewThread { send(id: id, result: call(name, args, who)); calls.leave() }
            default: send(id: id, error: -32601, "Unknown method \(method).")
            }
        }
        _ = calls.wait(timeout: .now() + 60)     // the host closed the pipe; let the last answers out
        exit(0)
    }

    private static func nice(_ s: String) -> String {
        let l = s.lowercased()
        for (part, name) in [("claude-code", "Claude Code"), ("claude code", "Claude Code"), ("claude", "Claude"), ("codex", "Codex"), ("antigravity", "Antigravity"), ("gemini", "Gemini")] where l.contains(part) { return name }
        return String(s.filter { !$0.isNewline }.prefix(30))
    }

    private static func describe(_ t: Tool) -> [String: Any] {
        ["name": t.name, "description": t.text, "annotations": ["readOnlyHint": t.reads, "destructiveHint": false, "openWorldHint": false],
         "inputSchema": ["type": "object", "properties": Dictionary(uniqueKeysWithValues: t.args.map { ($0.name, ["type": $0.type, "description": $0.text]) }),
                         "required": t.args.filter(\.must).map(\.name), "additionalProperties": false] as [String: Any]]
    }

    private static func send(id: Any, result: [String: Any]) { write(["jsonrpc": "2.0", "id": id, "result": result]) }
    private static func send(id: Any, error: Int, _ text: String) { write(["jsonrpc": "2.0", "id": id, "error": ["code": error, "message": text] as [String: Any]]) }
    private static func write(_ o: [String: Any]) {
        guard var d = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]) else { return }
        d.append(10); out.lock(); defer { out.unlock() }
        try? FileHandle.standardOutput.write(contentsOf: d)
    }

    private static func fail(_ s: String) -> [String: Any] { ["content": [["type": "text", "text": s]], "isError": true] }

    private static func call(_ name: String, _ args: [String: Any], _ who: String, again: Bool = true) -> [String: Any] {
        guard let fd = window() else {
            return fail("The MultiPlatform window did not answer. If an older MultiPlatform is open, ask the person to quit it and open it again; then repeat the call.")
        }
        defer { close(fd) }
        guard let d = try? JSONSerialization.data(withJSONObject: ["client": who, "tool": name, "args": args]), Wire.write(fd, d),
              let back = Wire.read(fd, limit: 64 << 20), let r = (try? JSONSerialization.jsonObject(with: back)) as? [String: Any] else {
            // Looking twice does no harm; an action is never repeated unasked.
            if again, tools.first(where: { $0.name == name })?.reads == true { return call(name, args, who, again: false) }
            return fail("MultiPlatform was closed before it finished. Call list_devices to see how things stand.")
        }
        return r
    }

    /// A line to the open window. Opens the app when there is none.
    private static func window() -> Int32? {
        opening.lock(); defer { opening.unlock() }
        if let fd = Wire.connect(socketPath) { return fd }
        let p = Process()
        if ProcessInfo.processInfo.environment["MULTIPLATFORM_SUPPORT"] != nil || !Bundle.main.bundlePath.hasSuffix(".app") {
            p.executableURL = Bundle.main.executableURL      // tests keep their own folder
        } else {
            p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = [Bundle.main.bundlePath]
        }
        p.standardInput = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        for _ in 0..<100 { if let fd = Wire.connect(socketPath) { return fd }; usleep(200_000) }
        return nil
    }
}

/// One JSON line each way over a Unix socket.
private enum Wire {
    static func address(_ path: String) -> sockaddr_un? {
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        let b = Array(path.utf8)
        guard b.count < MemoryLayout.size(ofValue: a.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: b) }
        return a
    }
    static func with(_ path: String, _ go: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Bool {
        guard var a = address(path) else { return false }
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { go($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } } == 0
    }
    static func connect(_ path: String) -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        guard with(path, { Darwin.connect(fd, $0, $1) }) else { close(fd); return nil }
        quiet(fd); return fd
    }
    /// Writing to a side that has gone gives an error, not a signal that ends the app.
    static func quiet(_ fd: Int32) { var on: Int32 = 1; setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) }
    static func write(_ fd: Int32, _ d: Data) -> Bool {
        (d + [10]).withUnsafeBytes { b in
            var at = 0
            while at < b.count { let n = Darwin.write(fd, b.baseAddress! + at, b.count - at); if n < 0 && errno == EINTR { continue }; guard n > 0 else { return false }; at += n }
            return true
        }
    }
    static func read(_ fd: Int32, limit: Int) -> Data? {
        var d = Data(), buf = [UInt8](repeating: 0, count: 1 << 16)
        while d.count < limit {
            let n = Darwin.read(fd, &buf, buf.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return nil }
            d.append(contentsOf: buf[0..<n])
            if buf[n - 1] == 10 { return d }
        }
        return nil
    }
}

// MARK: - The window's side

/// What the AI did wrong, said so that a small model can repair its call.
private struct Wrong: Error { let text: String; init(_ t: String) { text = t } }

@MainActor
final class AIControl: ObservableObject {
    static let shared = AIControl()
    enum State { case working, done, failed }
    struct Act: Identifiable { let id = UUID(), who: String; var shown: String, plain: String, state = State.working }
    /// What the person sees: the newest action. It stays a few seconds after its end.
    @Published private(set) var act: Act?
    /// The page the window should show for it.
    @Published var page: Page?
    private var acts: [Act] = []          // the last ones, for check_progress
    private var locked = false
    private weak var store: InstanceStore?
    private var listening = false

    func start(_ s: InstanceStore) {
        store = s
        guard !listening else { return }
        try? FileManager.default.createDirectory(at: supportURL, withIntermediateDirectories: true)
        // Another open MultiPlatform already answers here.
        if let fd = Wire.connect(socketPath) { close(fd); return }
        unlink(socketPath)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, Wire.with(socketPath, { bind(fd, $0, $1) }), chmod(socketPath, 0o600) == 0, listen(fd, 16) == 0 else { close(fd); return }
        listening = true
        Thread.detachNewThread {
            while true {
                let c = accept(fd, nil, nil)
                guard c >= 0 else { if errno == EINTR || errno == ECONNABORTED { continue }; return }
                Thread.detachNewThread { Self.serve(c) }
            }
        }
    }

    nonisolated private static func serve(_ c: Int32) {
        Wire.quiet(c)
        var uid = uid_t(), gid = gid_t()
        guard getpeereid(c, &uid, &gid) == 0, uid == getuid(), let d = Wire.read(c, limit: 1 << 20),
              let m = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], let tool = m["tool"] as? String else { close(c); return }
        nonisolated(unsafe) let args = m["args"] as? [String: Any] ?? [:]
        let who = m["client"] as? String ?? "AI"
        Task { @MainActor in
            let answer = await shared.answer(tool, args, who)
            Thread.detachNewThread { _ = Wire.write(c, answer); close(c) }
        }
    }

    private func answer(_ tool: String, _ args: [String: Any], _ who: String) async -> Data {
        var content: [[String: Any]] = [], bad = false
        do {
            guard let store else { throw Wrong("The window is still opening. Repeat the call.") }
            for part in try await run(tool, try check(tool, args), who, store) {
                switch part {
                case .text(let s): content.append(["type": "text", "text": s])
                case .image(let d): content.append(["type": "image", "data": d.base64EncodedString(), "mimeType": "image/jpeg"])
                }
            }
        } catch let w as Wrong { bad = true; content = [["type": "text", "text": w.text]] } catch { bad = true; content = [["type": "text", "text": error.localizedDescription]] }
        return (try? JSONSerialization.data(withJSONObject: ["content": content, "isError": bad] as [String: Any], options: [.withoutEscapingSlashes])) ?? Data()
    }

    // MARK: Arguments

    private struct Args {
        let d: [String: Any]
        func text(_ k: String) -> String? {
            let s = (d[k] as? String ?? (d[k] as? NSNumber)?.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return s?.isEmpty == false ? s : nil
        }
        func int(_ k: String, of range: ClosedRange<Int>) throws -> Int? {
            guard let t = text(k) else { return nil }
            guard let n = Double(t), n == n.rounded(), range.contains(Int(n)) else { throw Wrong("\(k) must be a whole number from \(range.lowerBound) to \(range.upperBound), not \"\(t)\".") }
            return Int(n)
        }
        func one(_ k: String, of list: [Int]) throws -> Int? {
            guard let t = text(k) else { return nil }
            guard let n = Int(t), list.contains(n) else { throw Wrong("\(k) must be one of \(list.map(String.init).joined(separator: ", ")), not \"\(t)\".") }
            return n
        }
        func yes(_ k: String) -> Bool { (d[k] as? Bool) ?? (text(k)?.lowercased() == "true") }
        func screen() throws -> Resolution? {
            guard let t = text("screen") else { return nil }
            guard let i = screens.firstIndex(of: t.lowercased()) else { throw Wrong("There is no screen \"\(t)\". There are: \(screens.joined(separator: ", ")).") }
            return resolutions[i]
        }
    }

    private func check(_ tool: String, _ args: [String: Any]) throws -> Args {
        guard let t = tools.first(where: { $0.name == tool }) else { throw Wrong("There is no tool \"\(tool)\".") }
        let a = Args(d: args.filter { !($0.value is NSNull) })
        if let odd = a.d.keys.first(where: { k in !t.args.contains { $0.name == k } }) {
            throw Wrong("\(tool) has no argument \"\(odd)\". " + (t.args.isEmpty ? "It takes none." : "It takes: \(t.args.map(\.name).joined(separator: ", "))."))
        }
        if let gone = t.args.first(where: { $0.must && a.text($0.name) == nil }) { throw Wrong("\(tool) needs \"\(gone.name)\": \(gone.text).") }
        return a
    }

    /// By id, by name, or by a part of the name that fits only one.
    private func find<T>(_ asked: String, in list: [T], _ names: (T) -> [String], what: String) throws -> T {
        let q = asked.lowercased()
        let have = "There are: \(list.map { "\"\(names($0)[0])\"" }.joined(separator: ", "))."
        for rule: (String) -> Bool in [{ $0 == asked }, { $0.lowercased() == q }, { $0.lowercased().contains(q) }] {
            let hit = list.filter { names($0).contains(where: rule) }
            if hit.count == 1 { return hit[0] }
            if hit.count > 1 { throw Wrong("\"\(asked)\" fits more than one \(what): \(hit.map { "\"\(names($0)[0])\" (id \(names($0)[1]))" }.joined(separator: ", ")). Use the id.") }
        }
        throw Wrong("There is no \(what) \"\(asked)\". " + (list.isEmpty ? "There are none." : have))
    }
    private func device(_ a: Args, _ store: InstanceStore) throws -> Instance {
        try find(a.text("device")!, in: store.instances, { [$0.displayName, $0.id] }, what: "device")
    }

    // MARK: Actions

    private enum Part { case text(String), image(Data) }

    /// Shows the action, does it, and answers when it ends, or after 45 s with "still working":
    /// many hosts give a call only a minute. `go` returns the sentence for the AI.
    private func perform(_ who: String, _ shown: String, _ plain: String, on page: Page?, alone: Bool = true, _ go: @escaping @MainActor () async throws -> (ai: String, person: String)) async throws -> [Part] {
        // One after another: two clones at once would take the same name.
        if alone { while locked { try await Task.sleep(for: .milliseconds(100)) }; locked = true }
        let a = Act(who: who, shown: shown, plain: plain)
        acts.append(a); if acts.count > 30 { acts.removeFirst(10) }
        act = a
        if let page { self.page = page }
        let work = Task { @MainActor () -> Result<String, Wrong> in
            defer { if alone { locked = false } }
            do { let r = try await go(); end(a.id, .done, r.person, r.ai); return .success(r.ai) }
            catch { let w = error as? Wrong ?? Wrong(error.localizedDescription); end(a.id, .failed, shown.replacingOccurrences(of: "…", with: "") + " · " + L("failed"), w.text); return .failure(w) }
        }
        return [.text(try await settle(a.id, 45) ? try await work.value.get() : "Still working: \(plain). Call check_progress to see when it ends.")]
    }
    private func settle(_ id: UUID, _ seconds: Double) async throws -> Bool {
        let stop = Date().addingTimeInterval(seconds)
        while acts.first(where: { $0.id == id })?.state == .working { if Date() > stop { return false }; try await Task.sleep(for: .milliseconds(100)) }
        return true
    }
    private func end(_ id: UUID, _ s: State, _ shown: String, _ plain: String) {
        guard let i = acts.firstIndex(where: { $0.id == id }) else { return }
        acts[i].state = s; acts[i].shown = shown; acts[i].plain = plain
        if act?.id == id || act?.state != .working { act = acts[i] }
        fade(id)
    }
    /// Then the next one that still works, or nothing.
    private func fade(_ id: UUID) {
        Task { try? await Task.sleep(for: .seconds(6)); if act?.id == id { act = acts.last { $0.state == .working } } }
    }
    /// Only looking: seen for a moment, and never in place of real work.
    private func look(_ who: String, _ shown: String) {
        guard act?.state != .working else { return }
        let a = Act(who: who, shown: shown, plain: "", state: .done); act = a; fade(a.id)
    }

    private func run(_ tool: String, _ a: Args, _ who: String, _ store: InstanceStore) async throws -> [Part] {
        switch tool {
        case "list_devices":
            look(who, L("aiLook")); store.reload()
            return [.text(json(["devices": store.instances.map { row($0, store) }, "trash": store.trash.map { ["name": $0.name, "id": $0.id, "android": versionName($0.api)] }]))]

        case "list_systems":
            look(who, L("aiLook"))
            let google = androidVersions.map { v in ["system": "Android", "android": v.name, "types": Dictionary(uniqueKeysWithValues: kinds.map { ($0.0, imageInstalled(api: v.api, kind: $0.1) ? "downloaded" : "1.5-2 GB download") })] as [String: Any] }
            let others = store.builds.map { b in ["system": b.family ?? "LineageOS", "android": versionName(b.api), "google_play": b.play, "download": store.systems.contains { $0.id == b.id } ? "downloaded" : String(format: "%.1f GB download", b.gb)] as [String: Any] }
            return [.text(json(["google": google, "others": others]))]

        case "check_progress":
            let stop = Date().addingTimeInterval(Double(try a.int("wait_seconds", of: 0...45) ?? 0))
            while acts.contains(where: { $0.state == .working }) && Date() < stop { try await Task.sleep(for: .milliseconds(200)) }
            var o: [String: Any] = ["working": acts.filter { $0.state == .working }.map(\.plain),
                                    "ended": acts.filter { $0.state != .working }.suffix(5).map { ["result": $0.state == .done ? "done" : "failed", "text": $0.plain] }]
            if store.jobRunning { o["job"] = ["title": store.jobTitle, "percent": store.percent.map { Int($0) } as Any? ?? NSNull(), "step": store.progress.last ?? ""] as [String: Any] }
            return [.text(json(o))]

        case "create_device": return try await create(a, who, store)

        case "start_device":
            let i = try device(a, store), cold = a.yes("cold")
            if i.running { return [.text("\"\(i.displayName)\" is already running.")] }
            return try await perform(who, L("mStarting", i.displayName), "starting \"\(i.displayName)\"", on: .detail(i.id), alone: false) {
                guard store.launch(i, extra: cold ? ["-no-snapshot-load"] : []) else { throw Wrong("\"\(i.displayName)\" could not be started: \(store.notice)") }
                guard await store.ready(i.id) else { throw Wrong("\"\(i.displayName)\" did not finish starting. Its log: ~/Library/Logs/MultiPlatform-\(i.id).log. Try start_device with cold=true.") }
                return ("\"\(i.displayName)\" is running and ready.", L("aiReady", i.displayName))
            }

        case "stop_device":
            let i = try device(a, store)
            guard i.running else { return [.text("\"\(i.displayName)\" is already off.")] }
            return try await perform(who, L("mStopping", i.displayName), "stopping \"\(i.displayName)\"", on: .detail(i.id), alone: false) {
                // Right after a start the window does not know the emulator's process yet.
                for _ in 0..<50 where store.instances.first(where: { $0.id == i.id })?.pid == nil { store.refreshRunning(); try await Task.sleep(for: .milliseconds(200)) }
                store.stop(store.instances.first { $0.id == i.id } ?? i)
                guard await store.off(i.id) else { throw Wrong("\"\(i.displayName)\" did not stop.") }
                return ("\"\(i.displayName)\" is off.", L("aiOff", i.displayName))
            }

        case "clone_device":
            let i = try device(a, store), n = try a.int("count", of: 1...8) ?? 1
            try still(i, store)
            return try await perform(who, L("aiClone", i.displayName), "cloning \"\(i.displayName)\"", on: .home) {
                let before = Set(store.instances.map(\.id))
                await store.clone(i, count: n)
                let new = store.instances.filter { !before.contains($0.id) }
                guard new.count == n else { throw Wrong("Made \(new.count) of \(n) copies: \(store.notice)") }
                return ("Made: \(new.map { "\"\($0.displayName)\"" }.joined(separator: ", ")).", L("mCloned", n))
            }

        case "change_device":
            let i = try device(a, store); try still(i, store)
            let name = a.text("name"), ram = try a.one("memory_mb", of: ramOptions), cores = try a.one("cores", of: coreOptions), screen = try a.screen()
            guard name != nil || ram != nil || cores != nil || screen != nil else { throw Wrong("Say what to change: name, screen, memory_mb or cores.") }
            return try await perform(who, L("aiChange", i.displayName), "changing \"\(i.displayName)\"", on: .detail(i.id)) {
                let new = oneLine(name) ?? i.displayName
                store.apply(i, name: new, ram: ram ?? i.ramMB, cores: cores ?? i.cores, resolution: screen ?? Resolution(label: "customScreen", width: i.width, height: i.height, density: i.density))
                guard !store.noticeBad, let now = store.instances.first(where: { $0.id == i.id }) else { throw Wrong("The settings were not saved: \(store.notice)") }
                return ("Saved: " + self.json(self.row(now, store)), L("mSaved"))
            }

        case "install_app":
            let i = try device(a, store), path = NSString(string: a.text("path")!).expandingTildeInPath, file = URL(fileURLWithPath: path)
            guard path.hasPrefix("/") else { throw Wrong("path must be a full path that starts with /, not \"\(path)\".") }
            guard file.pathExtension.lowercased() == "apk" else { throw Wrong("Only .apk files can be installed, not \"\(file.lastPathComponent)\".") }
            guard FileManager.default.isReadableFile(atPath: path) else { throw Wrong("There is no file \(path).") }
            guard !store.busy.contains(i.id) else { throw Wrong("\"\(i.displayName)\" is busy with another installation or screenshot. Call check_progress, then repeat.") }
            return try await perform(who, L("mInstalling", file.lastPathComponent), "installing \(file.lastPathComponent) on \"\(i.displayName)\"", on: .detail(i.id), alone: false) {
                guard await store.installAPKs(i, [file]) else { throw Wrong("\(file.lastPathComponent) was not installed on \"\(i.displayName)\": \(store.notice)") }
                return ("\(file.lastPathComponent) is installed on \"\(i.displayName)\".", L("mInstalled", file.deletingPathExtension().lastPathComponent))
            }

        case "take_screenshot":
            let i = try device(a, store)
            guard i.running else { throw Wrong("\"\(i.displayName)\" is off. Call start_device first.") }
            guard !store.busy.contains(i.id) else { throw Wrong("\"\(i.displayName)\" is busy with another installation or screenshot. Call check_progress, then repeat.") }
            var picture: Data?
            let said = try await perform(who, L("aiShot", i.displayName), "taking a screenshot of \"\(i.displayName)\"", on: .detail(i.id), alone: false) {
                guard let u = await store.screenshot(i, to: FileManager.default.temporaryDirectory) else { throw Wrong("No screenshot: \"\(i.displayName)\" is not ready yet.") }
                defer { try? FileManager.default.removeItem(at: u) }
                picture = small(u)
                guard picture != nil else { throw Wrong("The screenshot could not be read.") }
                return ("The screen of \"\(i.displayName)\", \(i.width) x \(i.height).", L("aiShotDone", i.displayName))
            }
            return said + (picture.map { [.image($0)] } ?? [])

        case "move_to_trash":
            let i = try device(a, store); try still(i, store)
            return try await perform(who, L("aiTrash", i.displayName), "moving \"\(i.displayName)\" to the Trash", on: .home) {
                store.moveToTrash(i)
                guard !store.instances.contains(where: { $0.id == i.id }) else { throw Wrong("\"\(i.displayName)\" was not moved: \(store.notice)") }
                return ("\"\(i.displayName)\" is in the Trash. restore_device brings it back.", L("mTrashed", i.displayName))
            }

        case "restore_device":
            let t = try find(a.text("device")!, in: store.trash, { [$0.name, $0.id] }, what: "device in the Trash")
            return try await perform(who, L("aiRestore", t.name), "restoring \"\(t.name)\"", on: .home) {
                store.restore(t)
                guard !store.trash.contains(where: { $0.id == t.id }) else { throw Wrong("\"\(t.name)\" was not restored: \(store.notice)") }
                return ("\"\(t.name)\" is back.", L("mRestored", t.name))
            }
        default: throw Wrong("There is no tool \"\(tool)\".")
        }
    }

    private func create(_ a: Args, _ who: String, _ store: InstanceStore) async throws -> [Part] {
        guard sdkState() == .ready else { throw Wrong("The Android emulator is not set up on this Mac yet. Ask the person to finish the setup in the MultiPlatform window: it needs their consent to Google's licence.") }
        guard !store.jobRunning else { throw Wrong("\"\(store.jobTitle)\" is still being made. Call check_progress and wait for it, then repeat.") }
        let n = try a.int("count", of: 1...8) ?? 1, screen = try a.screen() ?? resolutions[0]
        let ram = try a.one("memory_mb", of: ramOptions) ?? 4096, cores = try a.one("cores", of: coreOptions) ?? 4, name = oneLine(a.text("name")) ?? ""
        let asked = a.text("system") ?? "Android"
        let want = a.text("android").map { $0.lowercased().replacingOccurrences(of: "android", with: "").trimmingCharacters(in: .whitespaces).uppercased() }

        let title: String, go: @MainActor () async -> Void
        if ["android", "google"].contains(asked.lowercased()) {
            let t = a.text("type") ?? kinds[0].0
            guard let kind = kinds.first(where: { $0.0 == t.lowercased() })?.1 else { throw Wrong("There is no type \"\(t)\". There are: \(kinds.map(\.0).joined(separator: ", ")).") }
            guard let v = androidVersions.first(where: { $0.name == want ?? "12" }) else { throw Wrong("Google's Android \(want ?? "") is not offered. There are: \(androidVersions.map(\.name).joined(separator: ", ")).") }
            if kind == .playStoreRoot, rootVerified[v.api] == false { throw Wrong("Root with the Play Store does not work on Android \(v.name). Use type root, or android 12.") }
            title = "\(v.title) · \(kind.rawValue)"
            go = { await store.create(version: v, kind: kind, name: name, ram: ram, cores: cores, resolution: screen, count: n) }
        } else {
            let families = store.builds.reduce(into: [String]()) { l, b in let f = b.family ?? "LineageOS"; if !l.contains(f) { l.append(f) } }
            let f = try find(asked, in: families, { [$0, $0] }, what: "system")
            let list = store.builds.filter { ($0.family ?? "LineageOS") == f }.sorted { $0.api > $1.api }
            guard a.text("type") == nil else { throw Wrong("\"type\" is only for Google's Android. Leave it out for \(f).") }
            guard let b = want == nil ? list.first : list.first(where: { versionName($0.api) == want }) else { throw Wrong("\(f) is not offered for Android \(want ?? ""). There are: \(list.map { versionName($0.api) }.joined(separator: ", ")).") }
            title = b.name
            go = { await store.create(system: .build(b), name: name, ram: ram, cores: cores, resolution: screen, count: n) }
        }
        return try await perform(who, L("aiCreate", title), "creating \(title)", on: .home, alone: false) {
            let before = Set(store.instances.map(\.id))
            await go(); store.reload()
            let new = store.instances.filter { !before.contains($0.id) }
            guard !store.jobFailed, !new.isEmpty else { throw Wrong("\(title) was not created: \(store.progress.suffix(3).joined(separator: " "))") }
            return ("Created: \(new.map { "\"\($0.displayName)\"" }.joined(separator: ", ")). Call start_device to open it.", L("aiCreated", new[0].displayName))
        }
    }

    // MARK: Small things

    private func still(_ i: Instance, _ store: InstanceStore) throws {
        if i.running { throw Wrong("\"\(i.displayName)\" is running. Call stop_device first.") }
        if store.busy.contains(i.id) { throw Wrong("\"\(i.displayName)\" is busy. Call check_progress, then repeat.") }
    }
    private func row(_ i: Instance, _ store: InstanceStore) -> [String: Any] {
        ["name": i.displayName, "id": i.id, "state": i.running ? (acts.contains { $0.state == .working && $0.plain == "starting \"\(i.displayName)\"" } ? "starting" : "running") : "off",
         "android": versionName(i.api), "type": i.typeLabel, "screen": "\(i.width)x\(i.height)", "memory_mb": i.ramMB, "cores": i.cores]
    }
    private func json(_ o: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}

/// A name is one line of config.ini.
private func oneLine(_ s: String?) -> String? {
    let t = s.map { String($0.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(60)) }
    return t?.isEmpty == false ? t : nil
}

/// At most 1200 points high, as JPEG: a full PNG is several megabytes of text for the model.
private func small(_ u: URL) -> Data? {
    guard let src = CGImageSourceCreateWithURL(u as CFURL, nil),
          let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1200] as CFDictionary) else { return nil }
    return NSBitmapImageRep(cgImage: img).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
}

// MARK: - In the window

/// Who is doing what right now: at the foot of the window, in place of the app's own notice.
struct AIBadge: View {
    let a: AIControl.Act
    @EnvironmentObject var store: InstanceStore
    var body: some View {
        HStack(spacing: 8) {
            Group {
                switch a.state {
                case .working: ProgressView().controlSize(.small).scaleEffect(0.8)
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(C.ok)
                case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(C.danger)
                }
            }.frame(width: 16, height: 16)
            Text(a.who).fontWeight(.bold)
            Text(a.shown).foregroundStyle(C.muted).contentTransition(.opacity).truncationMode(.middle)
            if a.state == .working, store.jobRunning, let p = store.percent { Text("\(Int(p))%").monospacedDigit().foregroundStyle(C.muted) }
        }
        .lineLimit(1).padding(.leading, 8).padding(.trailing, 11).frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 10).fill(C.panel3)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(C.line))
        .accessibilityElement(children: .combine)
    }
}

/// Copies what each AI needs to find the app.
struct AIConnect: View {
    @State private var copied = false
    private var app: String { Bundle.main.executablePath ?? "/Applications/MultiPlatform.app/Contents/MacOS/MultiPlatform" }
    private func copy(_ s: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        withAnimation(ease) { copied = true }
        Task { try? await Task.sleep(for: .seconds(2)); withAnimation(ease) { copied = false } }
    }
    var body: some View {
        DropButton(style: Bare(), items: {
            [DropItem(label: "Claude Code") { copy("claude mcp add --scope user multiplatform -- \"\(app)\" mcp") },
             DropItem(label: "Codex") { copy("codex mcp add multiplatform -- \"\(app)\" mcp") },
             DropItem(label: L("aiOther")) { copy("{\n  \"mcpServers\": {\n    \"multiplatform\": {\n      \"command\": \"\(app)\",\n      \"args\": [\"mcp\"]\n    }\n  }\n}") }]
        }) { open in
            HStack(spacing: 6) {
                Text(L(copied ? "aiCopied" : "aiCopy")).lineLimit(1).contentTransition(.opacity)
                Spacer(minLength: 0)
                Image(systemName: copied ? "checkmark" : "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(C.muted).rotationEffect(.degrees(open ? 180 : 0))
            }
            .font(.system(size: 13)).foregroundStyle(C.text).padding(.horizontal, 11).frame(height: H).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10).fill(C.panel3)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(C.line)).contentShape(Rectangle())
        }.frame(width: 180, height: H)
    }
}
