import AppKit

// Vector artwork, in 1024-point icon coordinates.
func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func gradient(_ colors: [Int], in shape: NSBezierPath, angle: CGFloat = -90) {
    NSGradient(colors: colors.map { color($0) })!.draw(in: shape, angle: angle)
}

func shadow(_ blur: CGFloat, dy: CGFloat, alpha: CGFloat = 0.45, fill: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let shade = NSShadow()
    shade.shadowColor = color(0x061033, alpha)
    shade.shadowOffset = NSSize(width: 0, height: dy)
    shade.shadowBlurRadius = blur
    shade.set()
    fill()
    NSGraphicsContext.restoreGraphicsState()
}

func roundedRect(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

func draw() {
    let background = roundedRect(NSRect(x: 100, y: 100, width: 824, height: 824), 186)
    shadow(24, dy: -12) {
        color(0x081744).setFill()
        background.fill()
    }
    gradient([0x3470ff, 0x173fb6, 0x0a1a64], in: background, angle: -68)
    color(0xffffff, 0.22).setStroke()
    background.lineWidth = 5
    background.stroke()

    // Back window, offset up and to the left.
    let back = roundedRect(NSRect(x: 218, y: 396, width: 420, height: 374), 48)
    shadow(34, dy: -22, alpha: 0.35) {
        color(0x16328f).setFill()
        back.fill()
    }
    gradient([0xdce9ff, 0xa9c4fb, 0x7f9fe8], in: back, angle: -62)
    color(0xffffff, 0.55).setStroke()
    back.lineWidth = 4
    back.stroke()

    NSGraphicsContext.saveGraphicsState()
    back.addClip()
    gradient([0xf4f9ff, 0xc9dcff], in: NSBezierPath(rect: NSRect(x: 218, y: 690, width: 420, height: 80)), angle: -90)
    color(0xffffff, 0.5).setStroke()
    let backDivider = NSBezierPath()
    backDivider.move(to: NSPoint(x: 218, y: 690))
    backDivider.line(to: NSPoint(x: 638, y: 690))
    backDivider.lineWidth = 3
    backDivider.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // Front window, offset down and to the right.
    let front = roundedRect(NSRect(x: 366, y: 250, width: 456, height: 432), 54)
    shadow(44, dy: -30, alpha: 0.42) {
        color(0x0c2170).setFill()
        front.fill()
    }
    gradient([0xffffff, 0xf2f7ff, 0xdbe8ff, 0xb9cff8], in: front, angle: -58)
    color(0xffffff, 0.85).setStroke()
    front.lineWidth = 4
    front.stroke()

    // Title bar with window controls.
    NSGraphicsContext.saveGraphicsState()
    front.addClip()
    gradient([0xeaf2ff, 0xd4e3fc], in: NSBezierPath(rect: NSRect(x: 366, y: 594, width: 456, height: 88)), angle: -90)
    color(0xa9c0ec, 0.65).setStroke()
    let divider = NSBezierPath()
    divider.move(to: NSPoint(x: 366, y: 594))
    divider.line(to: NSPoint(x: 822, y: 594))
    divider.lineWidth = 3
    divider.stroke()

    for (x, rgb) in [(CGFloat(412), 0xff6b67), (CGFloat(450), 0xffc44d), (CGFloat(488), 0x4cd964)] {
        color(rgb).setFill()
        NSBezierPath(ovalIn: NSRect(x: x, y: 622, width: 24, height: 24)).fill()
    }
    NSGraphicsContext.restoreGraphicsState()

    // Command symbol in the front window body.
    let glyph = NSAttributedString(string: "⌘", attributes: [
        .font: NSFont.systemFont(ofSize: 300, weight: .semibold),
        .foregroundColor: color(0x1c46d4)
    ])
    let size = glyph.size()
    let origin = NSPoint(x: 366 + (456 - size.width) / 2, y: 250 + (344 - size.height) / 2 + 2)
    glyph.draw(at: origin)
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let factor = CGFloat(pixels) / 1024
        NSGraphicsContext.current?.cgContext.scaleBy(x: factor, y: factor)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
