import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum Page: Equatable { case home, detail(String), new, versions, trash }

/// A question that covers the window: what will happen, Cancel, and the button that does it.
struct Ask { let title: String, body: String, button: String; var danger = true; let go: () -> Void }

// MARK: - Window

struct RootView: View {
    @EnvironmentObject var store: InstanceStore
    @EnvironmentObject var updater: Updater
    @EnvironmentObject var setup: SetupModel
    @EnvironmentObject var prefs: Prefs
    @ObservedObject private var ai = AIControl.shared
    @State private var page: Page = .home
    @State private var query = ""
    @State private var filter = "all"
    @State private var checked = Set<String>()
    @State private var ask: Ask?
    @State private var showSettings = false
    @State private var showJob = false
    @State private var showSetup = false
    @State private var area = CGRect.zero     // the pages, in the window
    @State private var shown = calm
    @FocusState private var searching: Bool

    private var modal: Bool { ask != nil || showSettings || showJob || showSetup }

    var body: some View {
        HStack(spacing: 0) {
            rail
            VStack(spacing: 0) {
                bar
                ZStack(alignment: .top) { content.transition(.travel) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).clipped()
                    .background(GeometryReader { g in Color.clear.onAppear { area = g.frame(in: .global) }.onChange(of: g.size) { area = g.frame(in: .global) } })
                RowLine()
                footer
            }
            .background(C.panel)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(C.line))
            .padding(.trailing, 10).padding(.bottom, 10)
        }
        .disabled(modal)
        .opacity(shown ? 1 : 0).scaleEffect(shown ? 1 : 0.985)
        .background(LinearGradient(colors: [C.bg2, C.bg], startPoint: .top, endPoint: .init(x: 0.5, y: 0.6)).ignoresSafeArea())
        .overlay { overlay }
        .overlay { DropLayer() }
        .font(.system(size: 13)).foregroundStyle(C.text)
        .environment(\.layoutDirection, prefs.lang.rtl ? .rightToLeft : .leftToRight)   // Arabic reads from the right
        .id(prefs.lang)
        .onReceive(AIControl.shared.$page) { if let p = $0 { follow(p) } }
        .onAppear { launchState(); if !shown { Motion.way = .swap; withAnimation(glide) { shown = true } } }
        // macOS gives the first text field the focus; the window should open quiet.
        .task { try? await Task.sleep(for: .milliseconds(50)); searching = false }
    }

    /// Launch flags that open a page directly, so each can be checked without clicking.
    private func launchState() {
        if setup.state == .missing || CommandLine.arguments.contains("--open-setup") { showSetup = true }
        if CommandLine.arguments.contains("--open-settings") { showSettings = true }
        switch launchArg("--page") {
        case "new": page = .new
        case "versions": page = .versions
        case "trash": page = .trash
        case "detail": page = store.instances.first.map { .detail($0.id) } ?? .home
        default: break
        }
    }

    /// The rail: its pages lie one under another. Everything else goes deeper or back.
    private func place(_ p: Page) {
        func at(_ x: Page) -> Int { x == .versions ? 1 : x == .trash ? 2 : 0 }
        let d = at(p) - at(page)
        if p != page { go(p, d == 0 ? .back : .rail(d > 0 ? 1 : -1)) }
    }
    private func go(_ p: Page, _ way: Motion.Way) { Motion.way = way; withAnimation(ease) { page = p } }
    /// Shows where the AI works, unless the person is in the middle of something.
    private func follow(_ p: Page) {
        AIControl.shared.page = nil
        guard !modal, page != .new, page != p else { return }
        Motion.tile = nil; go(p, p == .home ? .back : .deeper)
    }
    private func openDevice(_ i: Instance) {
        Motion.tile = Motion.pointer(in: area)
        go(.detail(i.id), Motion.tile.map { .grow($0) } ?? .deeper)
    }
    private func back() {
        if isDetail, let t = Motion.tile { go(.home, .shrink(t)) } else { go(.home, .back) }
    }
    private func new() { if setup.state == .ready { go(.new, .deeper) } else { withAnimation(ease) { showSetup = true } } }

    // MARK: Rail

    private var rail: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 40, height: 40).padding(.bottom, 12)
            railButton("square.grid.2x2", "devices", on: page == .home || isDetail || page == .new) { place(.home) }.stop(0)
            railButton("square.and.arrow.down.on.square", "versions", on: page == .versions) { place(.versions) }.stop(1)
            railButton("trash", "trash", on: page == .trash) { place(.trash) }.stop(2)
                .overlay(alignment: .topTrailing) {
                    if !store.trash.isEmpty {
                        Text("\(store.trash.count)").contentTransition(.numericText(value: Double(store.trash.count))).font(.system(size: 10, weight: .bold)).monospacedDigit()
                            .foregroundStyle(C.onAccent).padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
                            .background(Capsule().fill(C.accent)).offset(x: -1, y: 2).allowsHitTesting(false).transition(.item)
                    }
                }
                .animation(ease, value: store.trash.count)
            Spacer()
            railButton("slider.horizontal.3", "settings", on: false) { withAnimation(ease) { showSettings = true } }
                .keyboardShortcut(",", modifiers: .command)
        }
        .glider(page == .versions ? 1 : page == .trash ? 2 : 0) { RoundedRectangle(cornerRadius: 12).fill(C.panel3) }
        .padding(.top, 8).padding(.bottom, 14).frame(width: 64)
    }
    private var isDetail: Bool { if case .detail = page { return true }; return false }
    private func railButton(_ icon: String, _ key: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: icon) }.buttonStyle(IconBtn(size: 40, active: on, bare: true))
            .help(L(key)).accessibilityLabel(L(key))
    }

    // MARK: Top bar: equal sides keep the search in the true middle

    private var bar: some View {
        HStack(spacing: 14) {
            Text("MultiPlatform").font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(C.muted)
                TextField("", text: $query, prompt: Text(L("search")).foregroundStyle(C.muted)).textFieldStyle(.plain).focused($searching)
                    .onChange(of: query) { _, q in if !q.isEmpty && page != .home { place(.home) } }
                if query.isEmpty {
                    Text("⌘K").font(.system(size: 11, weight: .semibold)).foregroundStyle(C.muted)
                        .padding(.horizontal, 6).frame(height: 20).background(RoundedRectangle(cornerRadius: 6).fill(C.panel3))
                } else {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(C.muted) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 11).frame(height: H).frame(maxWidth: 360)
            .background(RoundedRectangle(cornerRadius: 11).fill(C.panel2))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(searching ? C.muted : C.line))
            .animation(ease, value: searching).animation(ease, value: query.isEmpty)
            .background { Button("") { searching = true }.keyboardShortcut("k", modifiers: .command).opacity(0) }
            HStack(spacing: 10) {
                if page == .home {
                    Seg(items: [(true, "square.grid.2x2"), (false, "list.bullet")], value: Binding(get: { prefs.grid }, set: { Motion.way = .swap; prefs.grid = $0 }), icons: true)
                        .help("\(L("viewGrid")) / \(L("viewList"))").transition(.item)
                }
                // One place for the page's own button. A device is created from the list of devices, so only that page offers it.
                if page == .home {
                    Button(action: new) { barLabel("newDevice") }.buttonStyle(Btn(kind: .primary)).keyboardShortcut("n", modifiers: .command).transition(.item)
                } else if page == .trash && !store.trash.isEmpty {
                    Button(action: askEmpty) { barLabel("emptyTrash") }.buttonStyle(Btn(kind: .danger)).transition(.item)
                }
            }
            .fixedSize().frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(EDGE).animation(ease, value: store.trash.isEmpty)
    }
    /// The bar's buttons are equally wide in every language: each has room for the longer of the two.
    private func barLabel(_ key: String) -> some View {
        ZStack { Text(L("newDevice")).hidden(); Text(L("emptyTrash")).hidden(); Text(L(key)) }.accessibilityElement(children: .ignore).accessibilityLabel(L(key))
    }
    private func askEmpty() {
        withAnimation(ease) {
            ask = Ask(title: L("emptyAsk", store.trash.count), body: L("emptyAskBody"), button: L("emptyTrash")) { withAnimation(ease) { store.emptyTrash() } }
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .home:
            HomePage(query: query, filter: $filter, checked: $checked, open: openDevice, trash: askTrash, new: new)
        case .detail(let id):
            if let i = store.instances.first(where: { $0.id == id }) {
                DetailPage(inst: i, back: back, trash: { askTrash([i]) }).id(id)
            } else { Color.clear.onAppear(perform: back) }
        case .new:
            NewPage(back: back) { go(.home, .back); withAnimation(ease) { showJob = true } }
        case .versions:
            VersionsPage(back: back, ask: { a in withAnimation(ease) { ask = a } }) { withAnimation(ease) { showJob = true } }
        case .trash:
            TrashPage(back: back)
        }
    }

    private func askTrash(_ list: [Instance]) {
        guard !list.isEmpty else { return }
        withAnimation(ease) {
            ask = Ask(title: list.count == 1 ? L("deleteTitle", list[0].displayName) : L("deleteMany", list.count),
                      body: L("deleteBody"), button: L("toTrash")) {
                withAnimation(ease) { list.forEach(store.moveToTrash); checked.subtract(list.map(\.id)) }
                if isDetail { back() }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        let on = store.instances.filter(\.running)
        let gb = on.reduce(0) { $0 + $1.ramMB } / 1024, mac = Int(ProcessInfo.processInfo.physicalMemory >> 30)
        let tight = gb * 4 > mac * 3
        return ZStack {
            if !checked.isEmpty && page == .home {
                let sel = store.instances.filter { checked.contains($0.id) }
                HStack(spacing: 10) {
                Text(L("selectedN", sel.count)).contentTransition(.numericText(value: Double(sel.count))).fontWeight(.semibold).foregroundStyle(C.text)
                Button(L("start")) { sel.filter { !$0.running }.forEach(store.start) }.disabled(sel.allSatisfy(\.running))
                Button(L("stop")) { sel.filter(\.running).forEach(store.stop) }.disabled(!sel.contains(where: \.running))
                Button(L("toTrash")) { askTrash(sel) }.disabled(sel.contains(where: \.running))
                Button(L("clear")) { withAnimation(ease) { checked = [] } }.buttonStyle(Btn(kind: .ghost, height: 26))
                Spacer()
                }.transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                HStack(spacing: 10) {
                if let a = ai.act { AIBadge(a: a).layoutPriority(1).transition(.item) } else { Text(store.notice).contentTransition(.opacity).foregroundStyle(store.noticeBad ? C.danger : C.muted).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                Spacer(minLength: 12)
                if store.jobRunning && !showJob {
                    Button { withAnimation(ease) { showJob = true } } label: {
                        Text(store.percent.map { "\(store.jobTitle) · \(Int($0))%" } ?? store.jobTitle)
                    }
                }
                if !on.isEmpty {
                    Text(L("memUse", on.count, gb, mac)).monospacedDigit().foregroundStyle(tight ? C.warn : C.muted).lineLimit(1)
                        .help(tight ? L("memWarn") : "")
                }
                if let rel = updater.available {
                    Button(updater.status.isEmpty ? L("updateTo", rel.version) : updater.status) { Task { await updater.install() } }
                        .buttonStyle(Btn(kind: .primary, height: 26)).disabled(updater.busy).help(rel.body ?? "").transition(.item)
                }
                }.transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .font(.system(size: 12)).buttonStyle(Btn(height: 26))
        .padding(.leading, EDGE).padding(.trailing, 10).frame(height: 46).clipped()   // 10 around its buttons
        .animation(ease, value: store.notice).animation(ease, value: ai.act?.id).animation(ease, value: ai.act?.state).animation(ease, value: on.count).animation(ease, value: store.jobRunning).animation(ease, value: updater.available?.version)
    }

    // MARK: What opens on top

    private var overlay: some View {
        ZStack {
            if modal {
                Color.black.opacity(0.5).ignoresSafeArea()
                    .onTapGesture { withAnimation(ease) { ask = nil; showSettings = false; if !store.jobRunning { showJob = false } } }
                    .transition(.opacity)
            }
            if showSetup { card { SetupView(setup: setup) { withAnimation(ease) { showSetup = false }; store.reload() } } }
            else if let a = ask {
                card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(a.title).font(.system(size: 17, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                        Text(a.body).foregroundStyle(C.muted).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Spacer()
                            Button(L("cancel")) { withAnimation(ease) { ask = nil } }.buttonStyle(Btn()).keyboardShortcut(.cancelAction)
                            Button(a.button) { withAnimation(ease) { ask = nil }; a.go() }.buttonStyle(Btn(kind: a.danger ? .danger : .primary))
                        }.padding(.top, 10)
                    }.padding(20).frame(width: 420)
                }
            }
            else if showJob { card { JobView { withAnimation(ease) { showJob = false } } } }
            else if showSettings { card { SettingsView { withAnimation(ease) { showSettings = false } } } }
        }
    }
    private func card<V: View>(@ViewBuilder _ inside: () -> V) -> some View {
        inside()
            .font(.system(size: 13)).foregroundStyle(C.text)
            .background(RoundedRectangle(cornerRadius: 20).fill(C.panel))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(C.line))
            .compositingGroup()   // one shadow for the card, none for what is inside
            .shadow(color: .black.opacity(0.45), radius: 30, y: 20)
            .transition(.card)
    }
}

// MARK: - Devices

struct HomePage: View {
    @EnvironmentObject var store: InstanceStore
    @EnvironmentObject var prefs: Prefs
    let query: String
    @Binding var filter: String
    @Binding var checked: Set<String>
    let open: (Instance) -> Void, trash: ([Instance]) -> Void, new: () -> Void

    private let filters = ["all", "running", "off", "rooted"]
    @State private var turns = 0.0
    private func pick(_ f: String) {
        guard f != filter else { return }
        Motion.way = .side(filters.firstIndex(of: f)! > filters.firstIndex(of: filter)! ? 1 : -1)
        withAnimation(ease) { filter = f }
    }
    private func pass(_ i: Instance, _ f: String) -> Bool { f == "all" || (f == "running" ? i.running : f == "off" ? !i.running : i.kind.isRooted) }
    private var shown: [Instance] {
        store.instances.filter { pass($0, filter) && (query.isEmpty || "\($0.displayName) \($0.androidLabel) \($0.typeLabel)".localizedCaseInsensitiveContains(query)) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                HStack(spacing: 6) { ForEach(filters, id: \.self) { f in
                    Chip(t: L(f), n: store.instances.filter { pass($0, f) }.count, on: filter == f) { pick(f) }.stop(f)
                } }.glider(filter) { Capsule().fill(C.accent) }
                Spacer()
                Button { store.reload(); withAnimation(calm ? nil : .easeInOut(duration: 0.6)) { turns += 360 } } label: { Image(systemName: "arrow.clockwise").rotationEffect(.degrees(turns)) }.buttonStyle(IconBtn()).help(L("refresh")).keyboardShortcut("r", modifiers: .command)
            }.padding(.horizontal, 14).padding(.bottom, 8)

            ZStack(alignment: .top) { list.id("\(filter) \(prefs.grid)").transition(.travel) }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var list: some View {
        let shown = shown
        return ZStack(alignment: .top) {
            if shown.isEmpty {
                let none = store.instances.isEmpty
                Empty(icon: none ? "iphone.gen3" : "magnifyingglass", title: L(none ? "emptyTitle" : "noMatch"), text: L(none ? "emptyBody" : "noMatchBody")) {
                    if none { Button(L("newDevice"), action: new).buttonStyle(Btn(kind: .primary)) }
                }.rise(0).transition(.opacity)
            } else {
                ScrollView {
                    if prefs.grid {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 230), spacing: 8)], spacing: 8) {
                            ForEach(Array(shown.enumerated()), id: \.element.id) { n, i in
                                Tile(i: i, on: mark(i), anyOn: !checked.isEmpty, open: { open(i) }, trash: { trash([i]) }).rise(n).transition(.item)
                            }
                        }.padding(.horizontal, EDGE).padding(.bottom, 24).padding(.top, 2)
                    } else {
                        Card {
                            ForEach(Array(shown.enumerated()), id: \.element.id) { n, i in
                                VStack(spacing: 0) {
                                    if n > 0 { RowLine() }
                                    Line(i: i, on: mark(i), open: { open(i) }, trash: { trash([i]) })
                                }.rise(n).transition(.opacity)
                            }
                        }.padding(.horizontal, EDGE).padding(.bottom, 24).padding(.top, 2)
                    }
                }.transition(.opacity)
            }
        }
        .animation(ease, value: shown.map(\.id))
    }
    private func mark(_ i: Instance) -> Binding<Bool> {
        Binding(get: { checked.contains(i.id) }, set: { if $0 { checked.insert(i.id) } else { checked.remove(i.id) } })
    }
}

struct Empty<V: View>: View {
    let icon: String, title: String, text: String
    @ViewBuilder var action: V
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 38, weight: .light)).foregroundStyle(C.muted.opacity(0.6)).padding(.bottom, 8)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(text).foregroundStyle(C.muted).multilineTextAlignment(.center)
            action.padding(.top, 10)
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PowerButton: View {
    @EnvironmentObject var store: InstanceStore
    let i: Instance
    var width: CGFloat? = 112
    var fill = false
    var primary = false
    var body: some View {
        if i.running { Button(L("stop")) { store.stop(i) }.buttonStyle(Btn(width: width, fill: fill)) }
        else { Button(L("start")) { store.start(i) }.buttonStyle(Btn(kind: primary ? .primary : .normal, width: width, fill: fill)) }
    }
}

struct Check: View {
    @Binding var on: Bool
    var body: some View {
        Button { withAnimation(ease) { on.toggle() } } label: {
            Image(systemName: on ? "checkmark.circle.fill" : "circle").contentTransition(.symbolEffect(.replace)).font(.system(size: 17)).foregroundStyle(on ? C.text : C.muted)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).help(L("select")).accessibilityLabel(L("select"))
    }
}

struct MoreMenu: View {
    @EnvironmentObject var store: InstanceStore
    let i: Instance
    var size: CGFloat = 28
    let trash: () -> Void
    var body: some View {
        DropButton(style: IconBtn(size: size), right: true, items: {
            [i.running ? nil : DropItem(label: L("coldStart"), icon: "bolt") { store.coldStart(i) },
             DropItem(label: L("clone"), icon: "plus.square.on.square", off: i.running) { Task { await store.clone(i, count: 1) } },
             DropItem(line: true),
             DropItem(label: L("openFolder"), icon: "folder") { NSWorkspace.shared.activateFileViewerSelecting([i.dir]) },
             DropItem(label: L("openLog"), icon: "doc.text") { NSWorkspace.shared.open(logsURL.appendingPathComponent("MultiPlatform-\(i.id).log")) },
             DropItem(line: true),
             DropItem(label: L("toTrash"), icon: "trash", danger: true, off: i.running, run: trash)].compactMap { $0 }
        }) { _ in Image(systemName: "ellipsis") }
        .frame(width: size, height: size)
        .help(L("more")).accessibilityLabel(L("more"))
    }
}

struct Tile: View {
    let i: Instance
    @Binding var on: Bool
    let anyOn: Bool
    let open: () -> Void, trash: () -> Void
    @State private var hover = false
    var body: some View {
        VStack(spacing: 12) {
            Button(action: open) {
                VStack(spacing: 12) {
                    PhoneGlyph(version: versionName(i.api), w: i.width, h: i.height, running: i.running)
                    VStack(spacing: 2) {
                        Text(i.displayName).fontWeight(.semibold).lineLimit(1)
                        HStack(spacing: 6) { Dot(on: i.running); Text(i.typeLabel).lineLimit(1) }.font(.system(size: 12)).foregroundStyle(C.muted)
                    }
                }.frame(maxWidth: .infinity).padding(.top, 20).contentShape(Rectangle())
            }.buttonStyle(.plain)
            PowerButton(i: i, width: nil, fill: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(hover || on ? C.panel2 : .clear))
        .overlay(alignment: .topLeading) { Check(on: $on).padding(6).opacity(hover || on || anyOn ? 1 : 0) }
        .overlay(alignment: .topTrailing) { MoreMenu(i: i, trash: trash).padding(6).opacity(hover ? 1 : 0) }
        .onHover { hover = $0 }.animation(ease, value: hover).animation(ease, value: i.running)
        .modifier(DropAPK(i: i))
    }
}

struct Line: View {
    let i: Instance
    @Binding var on: Bool
    let open: () -> Void, trash: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Check(on: $on)
            Button(action: open) {
                HStack(spacing: 14) {
                    PhoneGlyph(version: versionName(i.api), w: i.width, h: i.height, height: 40, width: 32, running: i.running).frame(width: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(i.displayName).fontWeight(.semibold).lineLimit(1)
                        HStack(spacing: 6) { Dot(on: i.running); Text(summary(i)).lineLimit(1) }.font(.system(size: 12)).foregroundStyle(C.muted)
                    }
                    Spacer(minLength: 8)
                }.frame(maxHeight: .infinity).contentShape(Rectangle())
            }.buttonStyle(.plain)
            MoreMenu(i: i, size: H, trash: trash)
            PowerButton(i: i)
        }
        .padding(.leading, 10).padding(.trailing, 12).frame(height: 62).animation(ease, value: i.running)
        .modifier(DropAPK(i: i))
    }
}

func summary(_ i: Instance) -> String {
    [i.androidLabel, i.typeLabel, i.resolutionLabel, i.diskBytes.map(bytes)].compactMap { $0 }.joined(separator: " · ")
}

/// An .apk dropped on a device is installed on it.
struct DropAPK: ViewModifier {
    @EnvironmentObject var store: InstanceStore
    let i: Instance
    @State private var over = false
    func body(content: Content) -> some View {
        content
            .overlay { if over { RoundedRectangle(cornerRadius: 14).strokeBorder(C.text, lineWidth: 2).transition(.item) } }.animation(ease, value: over)
            .dropDestination(for: URL.self) { urls, _ in
                guard urls.contains(where: { $0.pathExtension.lowercased() == "apk" }) else { return false }
                Task { await store.installAPKs(i, urls) }
                return true
            } isTargeted: { over = $0 }
    }
}

// MARK: - One device

struct PageHead<V: View>: View {
    let title: String, back: () -> Void
    @ViewBuilder var right: V
    var body: some View {
        HStack(spacing: 10) {
            BackButton(go: back)
            Text(title).font(.system(size: 20, weight: .bold)).lineLimit(1)
            Spacer(); right
        }.padding(.horizontal, EDGE).frame(height: 44)
    }
}
struct BackButton: View {
    let go: () -> Void
    var body: some View {
        Button(action: go) { Image(systemName: "chevron.backward") }.buttonStyle(IconBtn(filled: true)).help(L("back")).accessibilityLabel(L("back"))
            .keyboardShortcut(.cancelAction)
    }
}

struct DetailPage: View {
    @EnvironmentObject var store: InstanceStore
    let inst: Instance
    let back: () -> Void, trash: () -> Void
    @State private var name = ""
    @State private var ram = 4096
    @State private var cores = 4
    @State private var screen = resolutions[0]
    @State private var copies = 1

    private var current: Resolution {
        resolutions.first { $0.width == inst.width && $0.height == inst.height && $0.density == inst.density }
            ?? Resolution(label: "customScreen", width: inst.width, height: inst.height, density: inst.density)
    }
    private var dirty: Bool { name != inst.displayName || ram != inst.ramMB || cores != inst.cores || screen != current }
    private func load() { name = inst.displayName; ram = inst.ramMB; cores = inst.cores; screen = current }
    private var working: Bool { store.busy.contains(inst.id) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                BackButton(go: back)
                PhoneGlyph(version: versionName(inst.api), w: inst.width, h: inst.height, height: 72, running: inst.running)
                VStack(alignment: .leading, spacing: 5) {
                    Text(inst.displayName).font(.system(size: 24, weight: .bold)).lineLimit(1)
                    HStack(spacing: 6) {
                        Dot(on: inst.running)
                        Text((currentLang.rtl ? "\u{202B}" : "") + "\(L(inst.running ? "stRunning" : "stOff")) · \(inst.androidLabel) · \(inst.typeLabel)\(inst.diskBytes.map { " · \(bytes($0)) \(L("disk"))" } ?? "")")
                    }.foregroundStyle(C.muted).lineLimit(1)
                }
                Spacer()
                MoreMenu(i: inst, size: H, trash: trash)
                PowerButton(i: inst, primary: true)
            }.padding(.horizontal, EDGE).padding(.top, 8).padding(.bottom, 16)

            HStack(alignment: .top, spacing: 14) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Card {
                            row("installApk", L("installApkSub")) {
                                Button(L("chooseApk"), action: choose).buttonStyle(Btn(width: 112)).disabled(working)
                            }
                            RowLine()
                            row("screenshot", L(inst.running ? "screenshotSub" : "mShotOff")) {
                                Button(L("takeShot")) { Task { if let u = await store.screenshot(inst) { NSWorkspace.shared.activateFileViewerSelecting([u]) } } }
                                    .buttonStyle(Btn(width: 112)).disabled(!inst.running || working)
                            }
                            RowLine()
                            row("clone", inst.running ? L("needOff") : L("cloneSub")) {
                                Stepper2(value: $copies, range: 1...8)
                                Button(L("clone")) { Task { await store.clone(inst, count: copies) } }.buttonStyle(Btn(width: 112)).disabled(inst.running)
                            }
                            RowLine()
                            row("coldStart", L(inst.running ? "needOff" : "coldSub")) {
                                Button(L("start")) { store.coldStart(inst) }.buttonStyle(Btn(width: 112)).disabled(inst.running)
                            }
                        }
                    }.padding(.leading, EDGE).padding(.bottom, 20)
                }
                form.frame(width: 300).padding(.trailing, EDGE).padding(.bottom, 14)
            }
        }
        .modifier(DropAPK(i: inst))
        .animation(ease, value: inst.running).animation(ease, value: working).animation(ease, value: dirty)
        .onAppear(perform: load)
        .onChange(of: inst.displayName) { load() }
        .onChange(of: inst.ramMB) { load() }.onChange(of: inst.cores) { load() }
    }

    private func row<V: View>(_ key: String, _ sub: String, @ViewBuilder _ right: () -> V) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L(key)).font(.system(size: 14, weight: .semibold))
                Text(sub).font(.system(size: 12)).foregroundStyle(C.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            right()
        }.padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 10).frame(minHeight: 60)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView { VStack(alignment: .leading, spacing: 6) {
            Text(L("config")).font(.system(size: 14, weight: .semibold)).padding(.bottom, 4)
            Group {
                FieldLabel(L("name")); TextField("", text: $name).modifier(Field()).padding(.bottom, 8)
                FieldLabel(L("screen"))
                Pick(items: ((resolutions.contains(current) ? [] : [current]) + resolutions).map { ($0, "\(L($0.label)) · \($0.size)") }, value: $screen).padding(.bottom, 8)
                PowerFields(ram: $ram, cores: $cores)
            }.disabled(inst.running).opacity(inst.running ? 0.5 : 1)
            Text(L(inst.running ? "lockedRunning" : "applyNext")).font(.system(size: 12)).foregroundStyle(C.muted).padding(.top, 6)
            } }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
            Button(L("save")) { store.apply(inst, name: name.isEmpty ? inst.displayName : name, ram: ram, cores: cores, resolution: screen) }
                .buttonStyle(Btn(kind: .primary, fill: true)).disabled(!dirty || inst.running).keyboardShortcut("s", modifiers: .command)
        }
        .padding(18).frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 14).fill(C.panel2))
    }

    private func choose() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true
        p.allowedContentTypes = [UTType(filenameExtension: "apk") ?? .data]
        if p.runModal() == .OK { Task { await store.installAPKs(inst, p.urls) } }
    }
}

/// Three ready settings, and the two numbers behind them.
struct PowerFields: View {
    @Binding var ram: Int
    @Binding var cores: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(L("power"))
            Seg(items: Power.allCases.map { ($0 as Power?, $0.title) },
                value: Binding(get: { Power.allCases.first { $0.ram == ram && $0.cores == cores } }, set: { if let p = $0 { ram = p.ram; cores = p.cores } }), bg: C.panel)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 6) { FieldLabel(L("memory")); Pick(items: Array(Set(ramOptions + [ram])).sorted().map { ($0, ramLabel($0)) }, value: $ram) }
                VStack(alignment: .leading, spacing: 6) { FieldLabel(L("cores")); Pick(items: Array(Set(coreOptions + [cores])).sorted().map { ($0, "\($0)") }, value: $cores) }
            }.padding(.top, 8)
        }
    }
}

// MARK: - New device

struct NewPage: View {
    @EnvironmentObject var store: InstanceStore
    let back: () -> Void, started: () -> Void
    @State private var family = launchArg("--new-system") ?? "Android"      // "Android", "LineageOS" or a maker's system
    @State private var version = androidVersions.first { $0.api == Int(launchArg("--new-api") ?? "31") } ?? androidVersions[3]
    @State private var kind: Kind = ["root+play": .playStoreRoot, "root": .root][launchArg("--new-kind") ?? ""] ?? .playStore
    @State private var build: SystemBuild?
    @State private var ready: InstalledSystem?
    @State private var file: URL?
    @State private var fileAPI = 35
    @State private var screen = resolutions[min(Int(launchArg("--new-screen") ?? "") ?? 0, resolutions.count - 1)]     // --new-screen <n>: for looking at it
    @State private var name = ""
    @State private var ram = 4096
    @State private var cores = 4
    @State private var count = 1
    private let four = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    private var maker: MakerSystem? { makerSystems.first { $0.name == family } }
    private var offers: [SystemBuild] { store.builds.filter { ($0.family ?? "LineageOS") == family }.sorted { $0.api < $1.api } }     // old to new, left to right
    /// Systems of this family made from a file of one's own: one per Android version, and none where the list has that version
    /// (the list's file is the tested one). A device made from such a system keeps it.
    private var mine: [InstalledSystem] {
        let own = store.systems.filter { s in s.family == family && !offers.contains { $0.id == s.id || $0.api == s.api } }
        return Dictionary(grouping: own, by: \.api).values.compactMap(\.last).sorted { $0.api < $1.api }
    }
    private var offer: SystemBuild? { build ?? offers.last }

    var body: some View {
        VStack(spacing: 0) {
            PageHead(title: L("newDevice"), back: back) {}
            HStack(alignment: .top, spacing: 14) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        FieldLabel(L("stepSystem"))
                        LazyVGrid(columns: four, spacing: 8) {
                            systemTile("Android", "Google")
                            systemTile("LineageOS", L("openSource"))
                            ForEach(makerSystems) { m in systemTile(m.name, m.makers) }
                        }
                        .glider(family, over: true) { outline }
                        ZStack(alignment: .topLeading) {
                            VStack(alignment: .leading, spacing: 10) {
                                if family == "Android" { google } else if let maker { port(maker) } else { lineageOS }
                            }.id(family).transition(.travel)
                        }.frame(maxWidth: .infinity, alignment: .topLeading).padding(.top, 10)
                        FieldLabel(L("stepScreen")).padding(.top, 10)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                            ForEach(resolutions) { r in
                                PickTile(on: screen == r, go: { screen = r }) {
                                    Text(L(r.label)).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8)
                                    Text(r.size).font(.system(size: 11)).monospacedDigit().foregroundStyle(C.muted)
                                }.stop(r)
                            }
                        }.glider(screen, over: true) { outline }
                    }.padding(.leading, EDGE).padding(.top, 8).padding(.bottom, 20)
                }
                form.frame(width: 300).padding(.trailing, EDGE).padding(.vertical, 8).padding(.bottom, 6)
            }
        }
    }

    private var outline: some View { RoundedRectangle(cornerRadius: 12).strokeBorder(C.text, lineWidth: 1.5) }
    private func choose(system n: String) {
        guard n != family else { return }
        let all = ["Android", "LineageOS"] + makerSystems.map(\.name)
        Motion.way = .side(all.firstIndex(of: n)! > all.firstIndex(of: family) ?? 0 ? 1 : -1)
        family = n; file = nil; build = nil; ready = offers.isEmpty ? mine.first : nil
    }
    private func systemTile(_ n: String, _ sub: String) -> some View {
        PickTile(on: family == n, go: { choose(system: n) }) {
            Text(n).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            Text(sub).font(.system(size: 11)).foregroundStyle(C.muted).lineLimit(1).minimumScaleFactor(0.8)
        }.stop(n)
    }
    private func versionTile(_ n: String, _ sub: String, on: Bool, go: @escaping () -> Void) -> some View {
        PickTile(on: on, go: go) {
            Text(n).font(.system(size: 20, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(sub).font(.system(size: 11)).foregroundStyle(C.muted).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    @ViewBuilder private var google: some View {
        FieldLabel(L("stepVersion"))
        LazyVGrid(columns: four, spacing: 8) {
            ForEach(androidVersions) { v in
                versionTile(v.name, L(imageInstalled(api: v.api, kind: kind) ? "installed" : "needDl"), on: version == v) { version = v }.stop(v.api)
            }
        }.glider(version.api, over: true) { outline }
        FieldLabel(L("stepType")).padding(.top, 10)
        Seg(items: Kind.allCases.map { ($0, $0.rawValue) }, value: $kind)
        Text(kind.blurb).foregroundStyle(C.muted).font(.system(size: 12))
        if kind == .playStoreRoot {
            let r = rootVerified[version.api]
            Text(L(r == true ? "rootOk" : r == false ? "rootBad" : "rootUnk", version.name))
                .font(.system(size: 12)).foregroundStyle(r == true ? C.ok : r == false ? C.danger : C.warn)
        }
    }

    @ViewBuilder private var lineageOS: some View {
        FieldLabel(L("stepVersion"))
        if offers.isEmpty { Text(L("losNone")).foregroundStyle(C.warn) }
        LazyVGrid(columns: four, spacing: 8) { offerTiles }.glider(offer?.id ?? "", over: true) { outline }
        Text(L("losNote")).foregroundStyle(C.muted).font(.system(size: 12))
    }

    /// Systems of the list, ready to be downloaded with one press.
    private var offerTiles: some View {
        ForEach(offers) { b in
            versionTile(versionName(b.api), store.systems.contains { $0.id == b.id } ? L("installed") : L("gbDl", String(format: "%.1f", b.gb)),
                        on: file == nil && ready == nil && offer == b) { build = b; ready = nil; file = nil }.stop(b.id)
        }
    }

    @ViewBuilder private func port(_ m: MakerSystem) -> some View {
        if !offers.isEmpty || !mine.isEmpty {
            FieldLabel(L("stepVersion"))
            LazyVGrid(columns: four, spacing: 8) {
                offerTiles
                ForEach(mine) { s in
                    versionTile(versionName(s.api), L(s.starts == nil ? "notTried" : s.starts! ? "installed" : "startsNo"), on: file == nil && ready == s) { ready = s; file = nil }.stop(s.id)
                }
            }.glider(file == nil ? ready?.id ?? offer?.id ?? "" : "", over: true) { outline }
            if !offers.isEmpty { Text(L("mkGet")).foregroundStyle(C.muted).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).padding(.bottom, 6) }
        }
        Card {
            if offers.isEmpty {
                step("mk1", L("mk1sub", m.name, m.versions)) { Button(L("openPage")) { NSWorkspace.shared.open(m.page) }.buttonStyle(Btn(width: 130)) }
                RowLine()
            }
            step(offers.isEmpty ? "mk2" : "mkOwn", file?.lastPathComponent ?? (offers.isEmpty ? L("mk2sub") : L("mkOwnSub", m.name))) { Button(L("chooseApk"), action: choose).buttonStyle(Btn(width: 130)) }
            if file != nil {
                RowLine()
                step("fileVersion", "") { Pick(items: systemAPIs.map { ($0, "Android \(versionName($0))") }, value: $fileAPI, bg: C.panel3).frame(width: 130) }
            }
            if let real = m.real {
                RowLine()
                step("mkReal", L("mkRealSub")) { Button(L("openPage")) { NSWorkspace.shared.open(real) }.buttonStyle(Btn(width: 130)) }
            }
        }
        Text(L("mkNote")).foregroundStyle(C.muted).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
    }
    private func step<V: View>(_ key: String, _ sub: String, @ViewBuilder _ right: () -> V) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L(key)).fontWeight(.semibold)
                if !sub.isEmpty { Text(sub).font(.system(size: 12)).foregroundStyle(C.muted).lineLimit(2).truncationMode(.middle) }
            }
            Spacer(minLength: 10); right()
        }.padding(.leading, 16).padding(.trailing, 12).padding(.vertical, 8).frame(minHeight: 56)
    }

    private func choose() {
        let p = NSOpenPanel()
        p.allowedContentTypes = ["img", "gz", "xz", "zip", "7z"].compactMap { UTType(filenameExtension: $0) }
        guard p.runModal() == .OK, let u = p.url else { return }
        withAnimation(ease) {
            file = u
            if let a = guessAPI(u.lastPathComponent) { fileAPI = a }
        }
    }

    /// What Create would make, or nil while something is still to be chosen.
    private var plan: (title: String, sub: String, api: Int, source: InstanceStore.SystemSource?)? {
        if family == "Android" { return (version.title, kind.rawValue, version.api, nil) }
        if let m = maker {
            if let f = file { return ("\(m.name) \(versionName(fileAPI))", m.makers, fileAPI, .file(f, m, api: fileAPI)) }
            if let r = ready { return (r.name, m.makers, r.api, .ready(r)) }
            return offer.map { ($0.name, L($0.play ? "withPlay" : "noPlay"), $0.api, .build($0)) }
        }
        return offer.map { ($0.name, L($0.play ? "withPlay" : "noPlay"), $0.api, .build($0)) }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView { VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                PhoneGlyph(version: plan.map { versionName($0.api) } ?? "?", w: screen.width, h: screen.height, height: 64, width: 50, running: true).frame(width: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text(plan?.title ?? family).contentTransition(.opacity).font(.system(size: 16, weight: .bold)).lineLimit(1)
                    Text(plan?.sub ?? L("pickFirst")).foregroundStyle(C.muted).lineLimit(1)
                    Text(screen.size).foregroundStyle(C.muted).lineLimit(1)
                }
            }.padding(.bottom, 12)
            FieldLabel(L("name"))
            TextField("", text: $name, prompt: Text(plan?.title ?? family).foregroundStyle(C.muted)).modifier(Field()).padding(.bottom, 8)
            PowerFields(ram: $ram, cores: $cores)
            HStack { FieldLabel(L("howMany")); Spacer(); Stepper2(value: $count, range: 1...8) }.padding(.top, 10)
            } }.scrollBounceBehavior(.basedOnSize).scrollIndicators(.never)
            Button(L("create")) {
                guard let plan else { return }
                Task {
                    if let s = plan.source { await store.create(system: s, name: name, ram: ram, cores: cores, resolution: screen, count: count) }
                    else { await store.create(version: version, kind: kind, name: name, ram: ram, cores: cores, resolution: screen, count: count) }
                }
                started()
            }.buttonStyle(Btn(kind: .primary, fill: true)).disabled(store.jobRunning || plan == nil).keyboardShortcut(.return, modifiers: .command)
        }
        .padding(18).frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 14).fill(C.panel2))
    }
}

struct PickTile<V: View>: View {
    let on: Bool, go: () -> Void
    @ViewBuilder var content: V
    @State private var hover = false
    var body: some View {
        Button { withAnimation(ease) { go() } } label: {
            VStack(spacing: 2) { content }.frame(maxWidth: .infinity, minHeight: 64).padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: 12).fill(on || hover ? C.panel3 : C.panel2))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }.animation(ease, value: hover)
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Android versions on disk

struct VersionsPage: View {
    @EnvironmentObject var store: InstanceStore
    let back: () -> Void, ask: (Ask) -> Void, started: () -> Void
    @State private var sizes: [String: Int64] = [:]
    private struct Item: Identifiable { let v: AndroidVersion, k: Kind; var id: String { "\(v.api)-\(k.tag)" } }
    private var items: [Item] { androidVersions.flatMap { v in [Item(v: v, k: .playStore), Item(v: v, k: .root)] } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHead(title: L("versions"), back: back) {
                if !sizes.isEmpty { Text("\(bytes(sizes.values.reduce(0, +))) \(L("disk"))").foregroundStyle(C.muted).monospacedDigit() }
            }
            Text(L("versionsNote")).foregroundStyle(C.muted).padding(.horizontal, EDGE).padding(.vertical, 8)
            ScrollView {
                if !store.systems.isEmpty {
                    Card {
                        ForEach(Array(store.systems.enumerated()), id: \.element.id) { n, s in
                            VStack(spacing: 0) { if n > 0 { RowLine() }; systemLine(s) }.rise(n).transition(.opacity)
                        }
                    }.padding(.horizontal, EDGE).padding(.bottom, 14).transition(.opacity)
                }
                Card {
                    ForEach(Array(items.enumerated()), id: \.element.id) { n, it in
                        VStack(spacing: 0) { if n > 0 { RowLine() }; line(it) }.rise(n + store.systems.count)
                    }
                }.padding(.horizontal, EDGE).padding(.bottom, 24)
            }
        }
        .animation(ease, value: store.systems.map(\.id)).animation(ease, value: sizes)
        .task(id: store.jobRunning) { await measure() }
    }

    private func systemLine(_ s: InstalledSystem) -> some View {
        let n = store.users(s)
        return HStack(spacing: 14) {
            Text(versionName(s.api)).font(.system(size: 15, weight: .bold))
                .frame(width: 40, height: 40).background(RoundedRectangle(cornerRadius: 10).fill(C.panel3))
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).fontWeight(.semibold)
                Text([sizes[s.id].map(bytes), n > 0 ? L("usedBy", n) : L("unused"), s.starts == false ? L("startsNo") : nil].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(C.muted).monospacedDigit()
            }
            Spacer()
            Button { ask(Ask(title: L("sysDelTitle", s.name), body: L("imgDelBody"), button: L("delete")) { withAnimation(ease) { store.removeSystem(s); sizes[s.id] = nil } }) } label: { Image(systemName: "trash") }
                .buttonStyle(IconBtn(danger: true)).disabled(n > 0).help(n > 0 ? L("inUse") : L("delete")).accessibilityLabel(L("delete"))
        }.padding(.horizontal, 12).frame(height: 60)
    }

    private func line(_ it: Item) -> some View {
        let have = imageInstalled(api: it.v.api, kind: it.k), n = store.users(api: it.v.api, tag: it.k.tag)
        return HStack(spacing: 14) {
            Text(it.v.name).font(.system(size: 15, weight: .bold)).foregroundStyle(have ? C.text : C.muted)
                .frame(width: 40, height: 40).background(RoundedRectangle(cornerRadius: 10).fill(C.panel3))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(it.v.title) · \(it.k.rawValue)").fontWeight(.semibold)
                Text(have ? [sizes[it.id].map(bytes), n > 0 ? L("usedBy", n) : L("unused")].compactMap { $0 }.joined(separator: " · ") : L("needDl"))
                    .font(.system(size: 12)).foregroundStyle(C.muted).monospacedDigit()
            }
            Spacer()
            if have {
                Button { ask(Ask(title: L("imgDelTitle", it.v.name, it.k.rawValue), body: L("imgDelBody"), button: L("delete")) {
                    withAnimation(ease) { store.removeImage(api: it.v.api, kind: it.k); sizes[it.id] = nil }
                }) } label: { Image(systemName: "trash") }
                    .buttonStyle(IconBtn(danger: true)).disabled(n > 0).help(n > 0 ? L("inUse") : L("delete")).accessibilityLabel(L("delete"))
            } else {
                Button(L("download")) { Task { await store.download(version: it.v, kind: it.k) }; started() }
                    .buttonStyle(Btn(width: 130)).disabled(store.jobRunning)
            }
        }.padding(.horizontal, 12).frame(height: 60)
    }

    private func measure() async {
        for s in store.systems {
            let r = await runTool(URL(fileURLWithPath: "/usr/bin/du"), ["-sk", s.dir.path])
            if r.status == 0, let kb = Int64(r.output.split(separator: "\t").first.map(String.init) ?? "") { sizes[s.id] = kb * 1024 }
        }
        for it in items where imageInstalled(api: it.v.api, kind: it.k) {
            let r = await runTool(URL(fileURLWithPath: "/usr/bin/du"), ["-sk", imageDir(api: it.v.api, tag: it.k.tag).path])
            if r.status == 0, let kb = Int64(r.output.split(separator: "\t").first.map(String.init) ?? "") { sizes[it.id] = kb * 1024 }
        }
    }
}

// MARK: - Trash

struct TrashPage: View {
    @EnvironmentObject var store: InstanceStore
    let back: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHead(title: L("trash"), back: back) {}
            if store.trash.isEmpty { Empty(icon: "trash", title: L("trashEmpty"), text: L("trashEmptyBody")) {}.rise(0).transition(.opacity) }
            else {
                Text(L("trashNote")).foregroundStyle(C.muted).padding(.horizontal, EDGE).padding(.vertical, 8)
                ScrollView {
                    Card {
                        ForEach(Array(store.trash.enumerated()), id: \.element.id) { n, t in
                            VStack(spacing: 0) { if n > 0 { RowLine() }
                            HStack(spacing: 14) {
                                PhoneGlyph(version: versionName(t.api), w: t.width, h: t.height, height: 40, width: 32).frame(width: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.name).fontWeight(.semibold).lineLimit(1)
                                    Text("Android \(versionName(t.api)) · \(L("deletedOn", day(t.date)))").font(.system(size: 12)).foregroundStyle(C.muted)
                                }
                                Spacer()
                                Button(L("restore")) { withAnimation(ease) { store.restore(t) } }.buttonStyle(Btn(width: 130))
                            }.padding(.leading, 18).padding(.trailing, 12).frame(height: 60)
                            }.rise(n).transition(.opacity)
                        }
                    }.padding(.horizontal, EDGE).padding(.bottom, 24)
                }
            }
        }
        .animation(ease, value: store.trash.map(\.id))
    }
    private func day(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "dd.MM.yyyy HH:mm"; return f.string(from: d)
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var prefs: Prefs
    @EnvironmentObject var updater: Updater
    let close: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(L("settings")).font(.system(size: 17, weight: .bold)).padding(.leading, 8)
                Spacer()
                Button(action: close) { Image(systemName: "xmark") }.buttonStyle(IconBtn()).keyboardShortcut(.cancelAction).accessibilityLabel(L("close"))
            }
            Card {
                row(L("theme")) { Pick(items: Look.allCases.map { ($0, L($0.rawValue)) }, value: Binding(get: { prefs.look }, set: { Motion.fadeWindow(); prefs.look = $0 }), bg: C.panel3).frame(width: 180) }
                RowLine()
                row(L("language")) { Pick(items: Lang.allCases.map { ($0, $0.title) }, value: Binding(get: { prefs.lang }, set: { Motion.fadeWindow(); prefs.lang = $0 }), bg: C.panel3).frame(width: 180) }
                RowLine()
                row(L("aiRow"), L("aiSub")) { AIConnect() }
                RowLine()
                row(L("storage"), avdRootURL.path.replacingOccurrences(of: homeURL.path, with: "~")) {
                    Button(L("open")) { NSWorkspace.shared.open(avdRootURL) }.buttonStyle(Btn(width: 180))
                }
                RowLine()
                row(L("version", appVersion), updater.checked) {
                    if let r = updater.available {
                        Button(L("updateTo", r.version)) { Task { await updater.install() } }.buttonStyle(Btn(kind: .primary, width: 180)).disabled(updater.busy)
                    } else {
                        Button(L("checkUpd")) { Task { await updater.checkNow() } }.buttonStyle(Btn(width: 180))
                    }
                }
            }
        }.padding(14).frame(width: 460).animation(ease, value: updater.checked).animation(ease, value: updater.available?.version)
    }
    private func row<V: View>(_ t: String, _ sub: String = "", @ViewBuilder _ right: () -> V) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(t).fontWeight(.semibold)
                if !sub.isEmpty { Text(sub).font(.system(size: 11.5)).foregroundStyle(C.muted).textSelection(.enabled) }
            }
            Spacer(minLength: 8); right()
        }.padding(.leading, 14).padding(.trailing, 11).frame(minHeight: 56)
    }
}

// MARK: - Progress of a long job

struct LogBox: View {
    let lines: [String]
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                        Text(l).font(.system(size: 11, design: .monospaced)).foregroundStyle(C.muted).textSelection(.enabled).id(i)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }.onChange(of: lines.count) { _, n in proxy.scrollTo(n - 1, anchor: .bottom) }
        }.background(RoundedRectangle(cornerRadius: 10).fill(C.panel2))
    }
}

struct JobView: View {
    @EnvironmentObject var store: InstanceStore
    let close: () -> Void
    @State private var details = false
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(store.jobTitle).font(.system(size: 17, weight: .bold))
            if store.jobRunning {
                GeometryReader { g in
                    Capsule().fill(C.panel3).overlay(alignment: .leading) {
                        Capsule().fill(C.accent).frame(width: g.size.width * (store.percent ?? 0) / 100).animation(ease, value: store.percent)
                    }
                }.frame(height: 6)
            }
            HStack(spacing: 8) {
                if store.jobRunning {
                    ProgressView().controlSize(.small)
                    Text(store.percent.map { "\(Int($0))%" } ?? store.progress.last ?? L("working")).monospacedDigit().lineLimit(2)
                } else {
                    Image(systemName: store.jobFailed ? "xmark.circle.fill" : "checkmark.circle.fill").foregroundStyle(store.jobFailed ? C.danger : C.ok)
                    Text(L(store.jobFailed ? "failed" : "done"))
                }
            }.foregroundStyle(C.muted).frame(minHeight: 18)
            if details || store.jobFailed { LogBox(lines: store.progress).frame(height: 170).transition(.opacity) }
            HStack {
                if !store.jobFailed { Button(L("details")) { withAnimation(ease) { details.toggle() } }.buttonStyle(Btn(kind: .ghost)) }
                Spacer()
                // The job goes on without this card; the footer keeps its progress.
                Button(L("close"), action: close).buttonStyle(Btn(kind: store.jobRunning ? .normal : .primary)).keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 460).animation(ease, value: store.jobRunning).animation(ease, value: store.jobFailed)
    }
}
