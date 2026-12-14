import AppKit

// The Dock icon of a running device: a letter for the system and its Android version (A12, L15, S16) in white
// on the grey-to-black tile that all Multi apps share.

/// What runs inside: A12 is Google's Android 12, L15 LineageOS on Android 15, S16 One UI on Android 16.
func iconText(_ i: Instance) -> String { (i.system?.short ?? "A") + versionName(i.api) }

@MainActor
func drawDeviceIcon(_ text: String, size: Int = 512) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(size)
    func grey(_ r: Int, _ g: Int, _ b: Int) -> NSColor { NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1) }
    // Apple's icon grid: the tile fills 824 of 1024.
    let tile = NSRect(x: 0, y: 0, width: s, height: s).insetBy(dx: s * 100 / 1024, dy: s * 100 / 1024)
    let shape = NSBezierPath(roundedRect: tile, xRadius: tile.width * 0.225, yRadius: tile.width * 0.225)
    NSGradient(colors: [grey(0x5A, 0x5A, 0x60), grey(0x24, 0x24, 0x27), grey(0x07, 0x07, 0x08)], atLocations: [0, 0.55, 1], colorSpace: .sRGB)?
        .draw(in: shape, angle: -90)
    let w = s / 256
    let rim = NSBezierPath(roundedRect: tile.insetBy(dx: w / 2, dy: w / 2), xRadius: tile.width * 0.225, yRadius: tile.width * 0.225)
    rim.lineWidth = w; NSColor.white.withAlphaComponent(0.1).setStroke(); rim.stroke()

    // As large as fits, the same height for two and three letters unless the width runs out.
    var pt = tile.width * 0.46
    func line(_ p: CGFloat) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: p, weight: .bold), .foregroundColor: NSColor.white, .kern: -p * 0.03])
    }
    let wide = line(pt).size().width
    if wide > tile.width * 0.70 { pt *= tile.width * 0.70 / wide }
    let t = line(pt), font = NSFont.systemFont(ofSize: pt, weight: .bold)
    // Centred on the capital letters, not on the line box.
    t.draw(at: NSPoint(x: (s - t.size().width - pt * -0.03) / 2, y: s / 2 - font.capHeight / 2 + font.descender))
    return rep.representation(using: .png, properties: [:])
}

/// What the emulator needs to show that icon; empty when the module is missing.
@MainActor
func dockIconEnvironment(_ i: Instance) -> [String: String] {
    let fm = FileManager.default
    guard let module = Bundle.main.url(forResource: "dockicon", withExtension: "dylib"), let code = try? Data(contentsOf: module),
          let png = drawDeviceIcon(iconText(i)) else { return [:] }
    // The emulator keeps the module open while it runs, so it uses a copy that an
    // update of this app does not replace.
    let dir = supportURL.appendingPathComponent("DockIcon")
    let lib = dir.appendingPathComponent("dockicon.dylib"), pic = dir.appendingPathComponent("\(i.id).png")
    do {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if (try? Data(contentsOf: lib)) != code { try code.write(to: lib, options: .atomic) }
        try png.write(to: pic, options: .atomic)
    } catch { return [:] }
    return ["DYLD_INSERT_LIBRARIES": lib.path, "MULTIP_LATFORM_ICON": pic.path]
}
