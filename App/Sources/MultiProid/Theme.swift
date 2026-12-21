import SwiftUI
import AppKit

// The look shared by the Multi apps: grey, black and white. Colour appears only
// where it carries a fact: green = running, red = delete, amber = careful.

private func dyn(_ dark: UInt32, _ light: UInt32) -> Color {
    func c(_ h: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
    }
    return Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? c(dark) : c(light)
    })
}

enum C {
    static let bg = dyn(0x0c0c0d, 0xdcdcdf), bg2 = dyn(0x19191b, 0xececee)
    static let panel = dyn(0x151517, 0xfafafa), panel2 = dyn(0x1e1e21, 0xefeff1), panel3 = dyn(0x2a2a2e, 0xe2e2e5)
    static let line = dyn(0x2b2b2f, 0xdadade)
    static let text = dyn(0xf4f4f5, 0x141416), muted = dyn(0x9a9aa1, 0x63636b)
    static let accent = dyn(0xf4f4f5, 0x141416), onAccent = dyn(0x0c0c0d, 0xffffff)
    static let ok = dyn(0x3ecf74, 0x16853f), warn = dyn(0xe2a93b, 0x8f6200)
    static let danger = dyn(0xef5350, 0xc0302c), dangerBg = dyn(0xc93d3a, 0xc0302c)
}

/// Every button, field and segment in a row is this tall.
let H: CGFloat = 34
/// Everything on a page starts and ends this far from the panel's line, at the top as at the sides.
let EDGE: CGFloat = 14

struct Btn: ButtonStyle {
    enum Kind { case normal, primary, ghost, danger }
    var kind: Kind = .normal
    var height: CGFloat = H
    var width: CGFloat? = nil
    var fill = false
    func makeBody(configuration: Configuration) -> some View { Face(s: self, c: configuration) }

    private struct Face: View {
        let s: Btn; let c: ButtonStyleConfiguration
        @State private var hover = false
        @Environment(\.isEnabled) private var on
        var body: some View {
            c.label
                .font(.system(size: s.height < 30 ? 12 : 13, weight: .semibold)).lineLimit(1)
                .padding(.horizontal, s.width == nil ? 14 : 4)
                .frame(width: s.width, height: s.height)
                .frame(maxWidth: s.fill ? .infinity : nil)
                .foregroundStyle(s.kind == .primary ? C.onAccent : s.kind == .danger ? .white : C.text)
                .background(RoundedRectangle(cornerRadius: 10).fill(bg))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(s.kind == .normal ? C.line : .clear))
                .contentShape(RoundedRectangle(cornerRadius: 10))
                .opacity(on ? 1 : 0.45)
                .scaleEffect(c.isPressed ? 0.97 : 1)
                .onHover { hover = $0 && on }
                .animation(ease, value: hover).animation(.easeOut(duration: 0.12), value: c.isPressed)
        }
        private var bg: Color {
            switch s.kind {
            case .normal: return hover ? C.panel3 : C.panel2
            case .primary: return C.accent.opacity(hover ? 0.86 : 1)
            case .ghost: return hover ? C.panel3 : .clear
            case .danger: return C.dangerBg.opacity(hover ? 0.86 : 1)
            }
        }
    }
}

struct IconBtn: ButtonStyle {
    var size: CGFloat = H
    var active = false
    var filled = false
    var danger = false
    var bare = false      // the group draws the active mark
    func makeBody(configuration: Configuration) -> some View { Face(s: self, c: configuration) }
    private struct Face: View {
        let s: IconBtn; let c: ButtonStyleConfiguration
        @State private var hover = false
        @Environment(\.isEnabled) private var on
        var body: some View {
            c.label
                .font(.system(size: s.size >= 40 ? 17 : 14, weight: .medium))
                .frame(width: s.size, height: s.size)
                .foregroundStyle(hover && s.danger ? C.danger : hover || s.active || s.filled ? C.text : C.muted)
                .background(RoundedRectangle(cornerRadius: s.size >= 40 ? 12 : 10)
                    .fill((s.active && !s.bare) || (hover && s.size < 40) ? C.panel3 : (hover && !s.active) || s.filled ? C.panel2 : .clear))
                .contentShape(Rectangle())
                .opacity(on ? 1 : 0.45)
                .scaleEffect(c.isPressed ? 0.94 : 1)
                .onHover { hover = $0 && on }
                .animation(ease, value: hover).animation(.easeOut(duration: 0.12), value: c.isPressed)
        }
    }
}

struct Field: ViewModifier {
    var bg = C.panel
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).font(.system(size: 13))
            .padding(.horizontal, 11).frame(height: H)
            .background(RoundedRectangle(cornerRadius: 10).fill(bg))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(C.line))
    }
}

struct Seg<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var value: T
    var icons = false
    var bg = C.panel2
    var body: some View {
        HStack(spacing: 3) {
            ForEach(items, id: \.0) { v, label in
                Button { withAnimation(ease) { value = v } } label: {
                    Group { if icons { Image(systemName: label).font(.system(size: 13, weight: .medium)) } else { Text(label).font(.system(size: 12.5, weight: .semibold)) } }
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .frame(width: icons ? 32 : nil, height: H - 6).frame(maxWidth: icons ? nil : .infinity)
                        .foregroundStyle(value == v ? C.text : C.muted)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).stop(v)
                .accessibilityAddTraits(value == v ? .isSelected : [])
            }
        }
        .glider(value) { RoundedRectangle(cornerRadius: 8).fill(C.panel3) }
        .padding(3).frame(height: H)
        .background(RoundedRectangle(cornerRadius: 11).fill(bg))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(C.line))
    }
}

/// A drop-down that looks like the text fields beside it.
struct Pick<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var value: T
    var bg = C.panel
    var body: some View {
        DropButton(style: Bare(), items: { items.map { v, l in DropItem(label: l, on: v == value) { withAnimation(ease) { value = v } } } }) { open in
            HStack(spacing: 6) {
                Text(items.first { $0.0 == value }?.1 ?? "").lineLimit(1).contentTransition(.opacity)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(C.muted).rotationEffect(.degrees(open ? 180 : 0))
            }
            .font(.system(size: 13)).foregroundStyle(C.text)
            .padding(.horizontal, 11).frame(height: H).frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10).fill(bg))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(C.line))
            .contentShape(Rectangle())
        }
        .frame(height: H)
    }
}

struct Stepper2: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var body: some View {
        HStack(spacing: 0) {
            Button { withAnimation(ease) { value -= 1 } } label: { Image(systemName: "minus").frame(width: 32, height: H).contentShape(Rectangle()) }.disabled(value <= range.lowerBound)
            Text("\(value)").font(.system(size: 13, weight: .bold)).monospacedDigit().contentTransition(.numericText(value: Double(value))).frame(minWidth: 26)
            Button { withAnimation(ease) { value += 1 } } label: { Image(systemName: "plus").frame(width: 32, height: H).contentShape(Rectangle()) }.disabled(value >= range.upperBound)
        }
        .buttonStyle(.plain).font(.system(size: 11, weight: .bold)).foregroundStyle(C.text)
        .background(RoundedRectangle(cornerRadius: 10).fill(C.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(C.line))
    }
}

struct FieldLabel: View {
    let t: String
    init(_ t: String) { self.t = t }
    var body: some View { Text(t).font(.system(size: 12, weight: .semibold)).foregroundStyle(C.muted) }
}

struct Card<V: View>: View {
    @ViewBuilder var content: V
    var body: some View {
        VStack(spacing: 0) { content }.frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 14).fill(C.panel2))
    }
}
struct RowLine: View { var body: some View { Rectangle().fill(C.line).frame(height: 1) } }

/// A device drawn as what it is: the screen's own proportions with the Android version on it.
struct PhoneGlyph: View {
    let version: String
    let w: Int, h: Int
    var height: CGFloat = 92
    /// The room it has across: a wide screen (1920 × 1080) gets smaller to fit in it, not cut at the sides.
    var width: CGFloat? = nil
    var running = false
    var body: some View {
        let ratio = CGFloat(w) / CGFloat(max(h, 1))
        let room = width ?? (ratio > 1 ? height * 1.1 : height)
        let ph = min(height, room / ratio)
        let pw = ph * ratio
        let r = min(pw, ph) * 0.2
        ZStack {
            RoundedRectangle(cornerRadius: r, style: .continuous)
                .fill(LinearGradient(colors: [C.panel3, C.panel2], startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(running ? C.text : C.muted.opacity(0.5), lineWidth: max(1.5, height / 46))
            Text(version).contentTransition(.numericText()).font(.system(size: min(pw, ph) * 0.4, weight: .bold)).foregroundStyle(running ? C.text : C.muted)
            VStack { Spacer(); Capsule().fill(C.muted.opacity(0.6)).frame(width: pw * 0.3, height: max(1.5, height / 46)).padding(.bottom, ph * 0.06) }
        }
        .frame(width: pw, height: ph)
        .frame(height: height)
    }
}

struct Dot: View {
    let on: Bool
    var body: some View { Circle().fill(on ? C.ok : C.muted.opacity(0.6)).frame(width: 7, height: 7) }
}

struct Chip: View {
    let t: String; let n: Int; let on: Bool; let go: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: go) {
            HStack(spacing: 7) { Text(t).fontWeight(.semibold); Text("\(n)").monospacedDigit().contentTransition(.numericText(value: Double(n))).opacity(0.75) }
                .font(.system(size: 13)).padding(.horizontal, 12).frame(height: 30)
                .foregroundStyle(on ? C.onAccent : hover ? C.text : C.muted)
                .background(Capsule().fill(hover && !on ? C.panel2 : .clear)).contentShape(Capsule())
        }.buttonStyle(.plain).onHover { hover = $0 }.animation(ease, value: hover)
    }
}
