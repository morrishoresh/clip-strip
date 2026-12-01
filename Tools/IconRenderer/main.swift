import AppKit

// Usage: icon-renderer <output.iconset> [preview.png]

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
}

func withShadow(_ side: CGFloat, alpha: CGFloat, y: CGFloat, blur: CGFloat, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(alpha)
    shadow.shadowOffset = NSSize(width: 0, height: -y * side / 1024)
    shadow.shadowBlurRadius = blur * side / 1024
    shadow.set()
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

/// Draws the icon on a 1024-unit canvas scaled to `side` pixels:
/// a flat tray seen from above holding a 2×2 grid of clipboard cards (text, picture, file, link),
/// with a clipboard clip on its top edge.
func drawIcon(side: CGFloat) {
    let transform = NSAffineTransform()
    transform.scale(by: side / 1024)
    transform.concat()

    // Body.
    let body = rounded(100, 100, 824, 824, 185)
    withShadow(side, alpha: 0.3, y: 10, blur: 24) { color(0x13857A).setFill(); body.fill() }
    NSGradient(starting: color(0x3FD3B4), ending: color(0x0F7C78))!.draw(in: body, angle: -90)

    // Tray rim and recessed floor.
    let rim = rounded(196, 186, 632, 600, 76)
    withShadow(side, alpha: 0.3, y: 10, blur: 22) { color(0xE6EAF5).setFill(); rim.fill() }
    NSGradient(starting: color(0xFFFFFF), ending: color(0xD5DCEE))!.draw(in: rim, angle: -90)
    let floor = rounded(232, 222, 560, 528, 48)
    NSGradient(starting: color(0xAEB9CF), ending: color(0xCDD5E5))!.draw(in: floor, angle: -90)

    // Cards in a 2×2 grid on the floor.
    let pad: CGFloat = 16, gap: CGFloat = 16
    let cardW = (560 - 2 * pad - gap) / 2, cardH = (528 - 2 * pad - gap) / 2
    let cards: [(top: UInt32, bottom: UInt32)] = [
        (0xFFFFFF, 0xE9EDF3), (0x8FC8FF, 0x3D8BF0),
        (0xFFC76B, 0xFF8A3D), (0xC9A7FF, 0x8A5CF0),
    ]
    for (index, card) in cards.enumerated() {
        let x = 232 + pad + CGFloat(index % 2) * (cardW + gap)
        let y = 222 + pad + CGFloat(1 - index / 2) * (cardH + gap)
        NSGraphicsContext.saveGraphicsState()
        let move = NSAffineTransform()
        move.translateX(by: x, yBy: y)
        move.concat()
        let path = rounded(0, 0, cardW, cardH, 28)
        withShadow(side, alpha: 0.22, y: 5, blur: 10) { color(card.bottom).setFill(); path.fill() }
        NSGradient(starting: color(card.top), ending: color(card.bottom))!.draw(in: path, angle: -90)
        NSColor.white.withAlphaComponent(0.95).setFill()
        switch index {
        case 0: // text lines
            color(0x9AA6B8).setFill()
            for (row, width) in [CGFloat(170), 130, 170, 100].enumerated() {
                rounded(34, cardH - 58 - CGFloat(row) * 40, width, 18, 9).fill()
            }
        case 1: // picture: sun and mountains
            NSBezierPath(ovalIn: NSRect(x: cardW - 86, y: cardH - 86, width: 44, height: 44)).fill()
            let hills = NSBezierPath()
            hills.move(to: NSPoint(x: 26, y: 34))
            hills.line(to: NSPoint(x: 96, y: 150))
            hills.line(to: NSPoint(x: 146, y: 92))
            hills.line(to: NSPoint(x: 172, y: 118))
            hills.line(to: NSPoint(x: cardW - 26, y: 34))
            hills.close()
            NSColor.white.withAlphaComponent(0.85).setFill()
            hills.fill()
        case 2: // file: folded page
            let page = NSBezierPath()
            let pw: CGFloat = 104, ph: CGFloat = 146, fold: CGFloat = 32
            let px = (cardW - pw) / 2, py = (cardH - ph) / 2
            page.move(to: NSPoint(x: px, y: py))
            page.line(to: NSPoint(x: px + pw, y: py))
            page.line(to: NSPoint(x: px + pw, y: py + ph - fold))
            page.line(to: NSPoint(x: px + pw - fold, y: py + ph))
            page.line(to: NSPoint(x: px, y: py + ph))
            page.close()
            page.fill()
        default: // link: two interlocking capsules
            NSColor.white.withAlphaComponent(0.95).setStroke()
            let link = NSAffineTransform()
            link.translateX(by: cardW / 2, yBy: cardH / 2)
            link.rotate(byDegrees: 45)
            link.concat()
            for dx in [CGFloat(-40), 40] {
                let ring = rounded(dx - 60, -30, 120, 60, 30)
                ring.lineWidth = 18
                ring.stroke()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    // Clipboard clip on the tray's top edge.
    let clip = rounded(402, 730, 220, 100, 30)
    withShadow(side, alpha: 0.3, y: 6, blur: 12) { color(0x9AA3AE).setFill(); clip.fill() }
    NSGradient(starting: color(0xE3E7EC), ending: color(0x9AA3AE))!.draw(in: clip, angle: -90)
    color(0x6B7480).setFill()
    rounded(482, 790, 60, 22, 11).fill()
}

func renderPNG(pixels: Int, to url: URL) throws {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    drawIcon(side: CGFloat(pixels))
    NSGraphicsContext.restoreGraphicsState()
    try rep.representation(using: .png, properties: [:])!.write(to: url)
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write("usage: icon-renderer <output.iconset> [preview.png]\n".data(using: .utf8)!)
    exit(2)
}
let out = URL(fileURLWithPath: args[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let name = factor == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
        try renderPNG(pixels: points * factor, to: out.appendingPathComponent(name))
    }
}
if args.count >= 3 {
    try renderPNG(pixels: 512, to: URL(fileURLWithPath: args[2]))
}
