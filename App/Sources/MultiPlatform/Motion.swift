import SwiftUI
import AppKit

// Things move the way you went: a page further down the rail comes from below, Back goes
// back, a device's page grows out of its tile. What leaves fades quickly, what arrives
// settles in. The same rules and times as in MultiP-lace.

@MainActor enum Motion {
    enum Way { case deeper, back, grow(UnitPoint), shrink(UnitPoint), rail(CGFloat), side(CGFloat), swap }
    static var way = Way.swap { didSet { moved = Date() } }
    private static var moved = Date()
    /// The tile the open device page grew from; Back shrinks into it again.
    static var tile: UnitPoint?

    /// Rows settle in one by one only right after a move, not while scrolling, and not
    /// inside a page that is itself growing or coming back.
    static var fresh: Bool {
        guard !calm, Date().timeIntervalSince(moved) < 0.25 else { return false }
        switch way { case .grow, .shrink, .back, .deeper: return false; default: return true }
    }

    /// Where the pointer is inside the page area, as a point things can grow from.
    static func pointer(in area: CGRect) -> UnitPoint? {
        guard let w = NSApp.keyWindow ?? NSApp.mainWindow, let h = w.contentView?.bounds.height, area.width > 0, area.height > 0 else { return nil }
        let p = NSApp.currentEvent?.window == w ? NSApp.currentEvent!.locationInWindow : w.mouseLocationOutsideOfEventStream
        let at = CGPoint(x: p.x, y: h - p.y)
        return area.contains(at) ? UnitPoint(x: (at.x - area.minX) / area.width, y: (at.y - area.minY) / area.height) : nil
    }

    /// Theme and language repaint the whole window at once; the old picture fades over.
    static func fadeWindow() {
        guard !calm, let v = (NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible })?.contentView,
              let frame = v.superview, let shot = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: shot)
        let old = NSImageView(frame: v.frame), picture = NSImage(size: v.bounds.size)
        picture.addRepresentation(shot)
        old.image = picture; old.imageScaling = .scaleAxesIndependently; old.wantsLayer = true
        frame.addSubview(old, positioned: .above, relativeTo: v)
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.35; old.animator().alphaValue = 0 } completionHandler: { old.removeFromSuperview() }
    }
}

/// The system's "reduce motion" switch turns every movement off.
let calm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
private func curve(_ s: Double) -> Animation? { calm ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: s) }
let ease = curve(0.3)
let glide = curve(0.34)
private let arrive = curve(0.34) ?? .linear(duration: 0.01)
private let leave = calm ? Animation.linear(duration: 0.01) : .easeIn(duration: 0.15)

// MARK: - Pages and lists

/// Reads the way at the moment it runs, so the leaving view also knows where it goes.
private struct Travel: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        let gone = phase == .didDisappear, still = phase.isIdentity || calm
        var x: CGFloat = 0, y: CGFloat = 0, scale: CGFloat = 1, anchor = UnitPoint.center
        switch Motion.way {
        case .deeper: x = gone ? -22 : 30
        case .back: x = gone ? 22 : -30
        case .rail(let d): y = d * (gone ? -22 : 30)
        case .side(let d): x = d * (gone ? -26 : 26)
        case .grow(let p): anchor = p; scale = gone ? 1 : 0.9
        case .shrink(let p): anchor = p; scale = gone ? 0.9 : 1.015
        case .swap: scale = gone ? 0.98 : 1; y = gone ? 0 : 8
        }
        return content.scaleEffect(still ? 1 : scale, anchor: anchor).offset(x: still ? 0 : x, y: still ? 0 : y)
            .opacity(phase.isIdentity ? 1 : 0).allowsHitTesting(!gone)
    }
}

/// A card or a menu: rises a little and grows to full size.
private struct Pop: Transition {
    var from: CGFloat = 0.95, dy: CGFloat = 10, anchor = UnitPoint.center
    func body(content: Content, phase: TransitionPhase) -> some View {
        let still = phase.isIdentity || calm
        return content.scaleEffect(still ? 1 : from, anchor: anchor).offset(y: still ? 0 : dy).opacity(phase.isIdentity ? 1 : 0)
    }
}

extension AnyTransition {
    static let travel = AnyTransition.asymmetric(insertion: AnyTransition(Travel()).animation(arrive), removal: AnyTransition(Travel()).animation(leave))
    static let card = AnyTransition(Pop())
    static func menu(_ a: UnitPoint) -> AnyTransition { AnyTransition(Pop(from: 0.92, dy: 0, anchor: a)) }
    /// A device, system or row that comes to or leaves a list.
    static let item = AnyTransition(Pop(from: 0.86, dy: 0))
}

private struct Rise: ViewModifier {
    let i: Int
    @State private var up = !Motion.fresh
    @State private var dx: CGFloat = { if case .side(let d) = Motion.way { return d * 26 }; return 0 }()
    func body(content: Content) -> some View {
        content.opacity(up ? 1 : 0).offset(x: up ? 0 : dx, y: up || dx != 0 ? 0 : 12)
            .onAppear { if !up { withAnimation(arrive.delay(Double(min(i, 18)) * 0.025)) { up = true } } }
    }
}
extension View {
    /// The rows in sight arrive one after another.
    func rise(_ i: Int) -> some View { modifier(Rise(i: i)) }
}

// MARK: - The highlight that glides to the chosen button

private struct Stops: PreferenceKey {
    static let defaultValue: [AnyHashable: Anchor<CGRect>] = [:]
    static func reduce(value: inout [AnyHashable: Anchor<CGRect>], nextValue: () -> [AnyHashable: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}
extension View {
    func stop<T: Hashable>(_ id: T) -> some View { anchorPreference(key: Stops.self, value: .bounds) { [AnyHashable(id): $0] } }

    /// One mark for the whole group: behind the buttons, or over them when it is an outline.
    func glider<T: Hashable, G: View>(_ at: T, over: Bool = false, @ViewBuilder _ mark: @escaping () -> G) -> some View {
        @ViewBuilder func layer(_ stops: [AnyHashable: Anchor<CGRect>]) -> some View {
            GeometryReader { g in
                if let a = stops[AnyHashable(at)] {
                    let r = g[a]
                    mark().frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                        .animation(glide, value: at).transition(.opacity)
                }
            }.allowsHitTesting(false)
            .environment(\.layoutDirection, .leftToRight)   // the places are counted from the left, in Arabic too
        }
        return self
            .backgroundPreferenceValue(Stops.self) { if !over { layer($0) } }
            .overlayPreferenceValue(Stops.self) { if over { layer($0) } }
            .transformPreference(Stops.self) { $0 = [:] }   // not the business of a group around this one
    }
}

// MARK: - Drop-downs

struct DropItem { var label = "", icon: String? = nil, on = false, danger = false, off = false, line = false, run: () -> Void = {} }

/// The one open menu of the window. It is drawn by `DropLayer` above everything else, so
/// no scroll view cuts it.
@MainActor final class Drop: ObservableObject {
    static let shared = Drop()
    struct Open { let id: UUID, frame: CGRect, items: [DropItem], right: Bool }
    @Published private(set) var open: Open?
    @Published var hot: Int?
    private var watch: [Any] = []

    func toggle(_ id: UUID, _ frame: CGRect, right: Bool = false, _ items: [DropItem]) {
        if open?.id == id { return close() }
        hot = items.firstIndex(where: \.on)
        withAnimation(ease) { open = Open(id: id, frame: frame, items: items, right: right) }
        guard watch.isEmpty else { return }
        watch = [NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in MainActor.assumeIsolated { self.key(e) } ? nil : e } as Any]
    }
    func close() {
        guard open != nil else { return }
        watch.forEach(NSEvent.removeMonitor); watch = []
        withAnimation(leave) { open = nil }
    }
    func choose(_ i: Int) {
        guard let it = open?.items[i], !it.off, !it.line else { return }
        close(); it.run()
    }
    private func key(_ e: NSEvent) -> Bool {
        guard let items = open?.items else { return false }
        switch e.keyCode {
        case 53: close()
        case 36, 49, 76: if let hot { choose(hot) }
        case 125, 126:
            let ok = items.indices.filter { !items[$0].line && !items[$0].off }
            guard !ok.isEmpty else { return true }
            let at = hot.flatMap { ok.firstIndex(of: $0) }
            hot = e.keyCode == 125 ? ok[min((at ?? -1) + 1, ok.count - 1)] : ok[max((at ?? ok.count) - 1, 0)]
        default: if !e.modifierFlags.contains(.command) { return true }; close(); return false
        }
        return true
    }
}

struct DropLayer: View {
    @ObservedObject private var drop = Drop.shared
    var body: some View {
        GeometryReader { g in
            if let d = drop.open {
                Color.clear.contentShape(Rectangle()).onTapGesture { drop.close() }
                panel(d, in: g)
            }
        }
        .environment(\.layoutDirection, .leftToRight)   // places are counted from the left; the rows turn back below
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { _ in drop.close() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in drop.close() }
    }

    private func panel(_ d: Drop.Open, in g: GeometryProxy) -> some View {
        let o = g.frame(in: .global).origin, b = d.frame.offsetBy(dx: -o.x, dy: -o.y)
        let full: CGFloat = d.items.reduce(CGFloat(12)) { sum, it in sum + (it.line ? 13 : 32) }
        let h: CGFloat = min(full, g.size.height * 0.7)
        let w = max(d.right ? 220 : 0, b.width)
        let x = max(8, min(d.right && !currentLang.rtl ? b.maxX - w : b.minX, g.size.width - w - 8))
        let up = b.maxY + 6 + h > g.size.height - 8
        let y = up ? max(8, b.minY - h - 6) : b.maxY + 6
        let side: CGFloat = !d.right ? 0.5 : currentLang.rtl ? 0 : 1     // the button's side
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(d.items.indices, id: \.self) { i in
                    if d.items[i].line { RowLine().padding(.vertical, 6).padding(.horizontal, 4) }
                    else { row(d.items[i], i) }
                }
            }
            .glider(drop.hot) { RoundedRectangle(cornerRadius: 8).fill(C.panel3) }
            .padding(6)
        }
        .environment(\.layoutDirection, currentLang.rtl ? .rightToLeft : .leftToRight)
        .scrollDisabled(full <= h).scrollIndicators(.never)
        .frame(width: w, height: h)
        .background(RoundedRectangle(cornerRadius: 13).fill(C.panel2))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(C.line))
        .compositingGroup().shadow(color: .black.opacity(0.4), radius: 18, y: 10)
        // The transition also takes in the offset below, so its anchor counts from where the menu was before the offset:
        // without x and y the menu came flying from the window's top left corner, not from its button.
        .transition(.menu(UnitPoint(x: x / w + side, y: y / h + (up ? 1 : 0))))
        .offset(x: x, y: y)
        .id(d.id)
    }

    private func row(_ it: DropItem, _ i: Int) -> some View {
        Button { drop.choose(i) } label: {
            HStack(spacing: 10) {
                if let icon = it.icon { Image(systemName: icon).font(.system(size: 13)).frame(width: 16).foregroundStyle(it.danger ? C.danger : C.muted) }
                Text(it.label).lineLimit(1)
                Spacer(minLength: 0)
                if it.on { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
            }
            .font(.system(size: 13)).foregroundStyle(it.danger ? C.danger : C.text)
            .padding(.horizontal, 10).frame(height: 32).contentShape(Rectangle()).opacity(it.off ? 0.4 : 1)
        }
        .buttonStyle(.plain).disabled(it.off).stop(Optional(i))
        .onHover { if $0 && !it.off { drop.hot = i } }
        .accessibilityAddTraits(it.on ? .isSelected : [])
    }
}

/// A button that opens a menu under itself.
struct DropButton<S: ButtonStyle, V: View>: View {
    let style: S
    var right = false
    let items: () -> [DropItem]
    @ViewBuilder var label: (Bool) -> V
    @ObservedObject private var drop = Drop.shared
    @State private var id = UUID()
    var body: some View {
        GeometryReader { g in
            Button { drop.toggle(id, g.frame(in: .global), right: right, items()) } label: { label(drop.open?.id == id) }.buttonStyle(style)
        }
    }
}
struct Bare: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.8 : 1) } }
