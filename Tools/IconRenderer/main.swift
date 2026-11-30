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
/// a clipboard with a strip of three thumbnail cards across it.
func drawIcon(side: CGFloat) {
    let transform = NSAffineTransform()
    transform.scale(by: side / 1024)
    transform.concat()

    // Body.
    let body = rounded(100, 100, 824, 824, 185)
    withShadow(side, alpha: 0.3, y: 10, blur: 24) { color(0x13857A).setFill(); body.fill() }
    NSGradient(starting: color(0x3FD3B4), ending: color(0x0F7C78))!.draw(in: body, angle: -90)

    // Clipboard board and paper.
    let board = rounded(272, 190, 480, 600, 56)
    withShadow(side, alpha: 0.3, y: 8, blur: 20) { color(0x8A5A3B).setFill(); board.fill() }
    NSGradient(starting: color(0xA8734E), ending: color(0x7D4F33))!.draw(in: board, angle: -90)
    color(0xFAFAF7).setFill()
    rounded(312, 230, 400, 510, 24).fill()

    // Clip.
    let clip = rounded(402, 730, 220, 100, 30)
    withShadow(side, alpha: 0.3, y: 6, blur: 12) { color(0x9AA3AE).setFill(); clip.fill() }
    NSGradient(starting: color(0xE3E7EC), ending: color(0x9AA3AE))!.draw(in: clip, angle: -90)
    color(0x6B7480).setFill()
    rounded(482, 790, 60, 22, 11).fill()

    // Thumbnail strip extending past the board.
    let cards: [(x: CGFloat, top: UInt32, bottom: UInt32)] = [
        (150, 0xFFFFFF, 0xE9EDF3),
        (402, 0x8FC8FF, 0x3D8BF0),
        (654, 0xFFC76B, 0xFF8A3D),
    ]
    let cardY: CGFloat = 330, cardW: CGFloat = 220, cardH: CGFloat = 230
    for (index, card) in cards.enumerated() {
        let path = rounded(card.x, cardY, cardW, cardH, 34)
        withShadow(side, alpha: 0.28, y: 8, blur: 18) { color(card.bottom).setFill(); path.fill() }
        NSGradient(starting: color(card.top), ending: color(card.bottom))!.draw(in: path, angle: -90)
        switch index {
        case 0: // text lines
            color(0x9AA6B8).setFill()
            for (row, width) in [CGFloat(150), 120, 150, 90].enumerated() {
                rounded(card.x + 35, cardY + cardH - 62 - CGFloat(row) * 42, width, 18, 9).fill()
            }
        case 1: // picture: sun and mountains
            NSColor.white.withAlphaComponent(0.95).setFill()
            NSBezierPath(ovalIn: NSRect(x: card.x + 140, y: cardY + 140, width: 44, height: 44)).fill()
            let hills = NSBezierPath()
            hills.move(to: NSPoint(x: card.x + 20, y: cardY + 40))
            hills.line(to: NSPoint(x: card.x + 85, y: cardY + 140))
            hills.line(to: NSPoint(x: card.x + 130, y: cardY + 85))
            hills.line(to: NSPoint(x: card.x + 155, y: cardY + 110))
            hills.line(to: NSPoint(x: card.x + 200, y: cardY + 40))
            hills.close()
            NSColor.white.withAlphaComponent(0.85).setFill()
            hills.fill()
        default: // file: folded page
            let page = NSBezierPath()
            let px = card.x + 62, py = cardY + 40, pw: CGFloat = 96, ph: CGFloat = 140, fold: CGFloat = 32
            page.move(to: NSPoint(x: px, y: py))
            page.line(to: NSPoint(x: px + pw, y: py))
            page.line(to: NSPoint(x: px + pw, y: py + ph - fold))
            page.line(to: NSPoint(x: px + pw - fold, y: py + ph))
            page.line(to: NSPoint(x: px, y: py + ph))
            page.close()
            NSColor.white.withAlphaComponent(0.95).setFill()
            page.fill()
        }
    }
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
