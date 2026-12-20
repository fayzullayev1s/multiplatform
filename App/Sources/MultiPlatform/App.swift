import SwiftUI

@main
struct MultiPlatformApp: App {
    @StateObject private var store = InstanceStore()
    @StateObject private var updater = Updater()
    @StateObject private var setup = SetupModel()
    @StateObject private var prefs = Prefs.shared

    init() {
        // What an AI host starts: no window, only JSON on stdin and stdout.
        if CommandLine.arguments.dropFirst().first == "mcp" { MCPBridge.run() }
        OldName.bring()
        // --draw-icon S24 out.png: the Dock icon as a file, for looking at it.
        if let i = CommandLine.arguments.firstIndex(of: "--draw-icon"), i + 2 < CommandLine.arguments.count {
            try? drawDeviceIcon(CommandLine.arguments[i + 1])?.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 2]))
            exit(0)
        }
        // --make-system <id> <api> <base image folder> <file>: builds a system without the window.
        if let i = CommandLine.arguments.firstIndex(of: "--make-system"), i + 4 < CommandLine.arguments.count {
            let a = CommandLine.arguments
            Task {
                do {
                    try await SystemImage.build(InstalledSystem(id: a[i + 1], name: a[i + 1], api: Int(a[i + 2]) ?? 0, short: "T", family: "Test"),
                                                base: URL(fileURLWithPath: a[i + 3]), file: URL(fileURLWithPath: a[i + 4]))
                    print("made \(a[i + 1])"); fflush(stdout); exit(0)
                } catch { print("FAILED \(error.localizedDescription)"); fflush(stdout); exit(1) }
            }
        }
        if CommandLine.arguments.contains("--selftest-update") {
            Task { @MainActor in
                let u = Updater()
                await u.check()
                print("current \(appVersion), available \(u.available?.version ?? "none")")
                if u.available == nil { fflush(stdout); exit(1) }
                await u.install()   // quits on success
                print(u.status); fflush(stdout); exit(1)
            }
        }
        if CommandLine.arguments.contains("--selftest-setup") {
            Task { @MainActor in
                let m = SetupModel()
                print("before: \(m.state)")
                await m.install()
                m.lines.forEach { print($0) }
                print("after: \(sdkState()) java=\(findJavaHome() ?? "none")")
                fflush(stdout); exit(sdkState() == .ready ? 0 : 1)
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--selftest-root"), i + 1 < CommandLine.arguments.count,
           let api = Int(CommandLine.arguments[i + 1]) {
            Task { @MainActor in
                let code = await runRootSelfTest(api: api)
                fflush(stdout); exit(code)
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--selftest-newroot"), i + 1 < CommandLine.arguments.count,
           let api = Int(CommandLine.arguments[i + 1]) {
            Task { @MainActor in
                let code = await runNewRootSelfTest(api: api)
                fflush(stdout); exit(code)
            }
        }
        // --selftest-system <build id>: downloads, builds and starts one system of the list.
        if let id = launchArg("--selftest-system") {
            Task { @MainActor in
                let code = await runSystemSelfTest(id: id)
                fflush(stdout); exit(code)
            }
        }
        // --selftest-maker <maker's system> <api> <file>: the same for a file the person chose.
        if let i = CommandLine.arguments.firstIndex(of: "--selftest-maker"), i + 3 < CommandLine.arguments.count {
            let a = CommandLine.arguments
            Task { @MainActor in
                guard let m = makerSystems.first(where: { $0.name == a[i + 1] }), let api = Int(a[i + 2]) else { print("have \(makerSystems.map(\.name))"); exit(2) }
                let code = await runSystemSelfTest(id: "\(m.name) \(api)", file: .file(URL(fileURLWithPath: a[i + 3]), m, api: api))
                fflush(stdout); exit(code)
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--selftest-tools"), i + 3 < CommandLine.arguments.count {
            let a = CommandLine.arguments
            Task { @MainActor in
                let code = await runToolsSelfTest(source: a[i + 1], apk: a[i + 2], package: a[i + 3])
                fflush(stdout); exit(code)
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--selftest-settings"), i + 1 < CommandLine.arguments.count {
            let source = CommandLine.arguments[i + 1]
            Task { @MainActor in
                let code = await runSettingsSelfTest(source: source)
                fflush(stdout); exit(code)
            }
        }
        if let i = CommandLine.arguments.firstIndex(of: "--selftest"), i + 1 < CommandLine.arguments.count {
            let source = CommandLine.arguments[i + 1]
            Task { @MainActor in
                let code = await runSelfTest(source: source)
                fflush(stdout); exit(code)
            }
        }
    }
    var body: some Scene {
        Window("MultiPlatform", id: "main") {
            RootView()
                .environmentObject(store)
                .environmentObject(updater)
                .environmentObject(setup)
                .environmentObject(prefs)
                .task { await updater.check() }
                .task { AIControl.shared.start(store) }
                .task { if let c = launchArg("--clicks") { await playClicks(c) } }
                .onAppear { prefs.applyLook() }
                .scrollIndicators(.never)       // no scroll bar anywhere: the trackpad or the mouse wheel scrolls
                .frame(minWidth: 900, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1120, height: 720)
    }
}
