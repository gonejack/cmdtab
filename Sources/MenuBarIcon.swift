import AppKit

@MainActor
enum MenuBarIcon {
    // Filled front window with a bold outlined window behind it.
    static let ready: NSImage = drawing {
        let back = roundedRect(x: 2.1, y: 2.8, width: 10.4, height: 9.0, radius: 2.5)
        let front = roundedRect(x: 5.5, y: 6.3, width: 11.4, height: 9.9, radius: 2.7)

        NSColor.black.setStroke()
        back.lineWidth = 1.9
        back.stroke()

        knockOut(roundedRect(x: 5.5 - 1.05, y: 6.3 - 1.05, width: 11.4 + 2.1, height: 9.9 + 2.1, radius: 3.75))

        NSColor.black.setFill()
        front.fill()
    }

    // Bold outlined frame with two filled pause bars.
    static let paused: NSImage = drawing {
        let frame = roundedRect(x: 2.3, y: 2.3, width: 13.4, height: 13.4, radius: 3.8)
        NSColor.black.setStroke()
        frame.lineWidth = 1.9
        frame.stroke()

        NSColor.black.setFill()
        roundedRect(x: 4.85, y: 5.0, width: 2.8, height: 8.0, radius: 1.4).fill()
        roundedRect(x: 10.35, y: 5.0, width: 2.8, height: 8.0, radius: 1.4).fill()
    }

    // Bold outlined rounded triangle with a filled exclamation mark.
    static let warning: NSImage = drawing {
        let triangle = roundedPolygon(
            points: [CGPoint(x: 9, y: 1.05), CGPoint(x: 17.2, y: 15.2), CGPoint(x: 0.8, y: 15.2)],
            radius: 1.8)
        NSColor.black.setStroke()
        triangle.lineWidth = 1.9
        triangle.stroke()

        NSColor.black.setFill()
        roundedRect(x: 7.9, y: 6.05, width: 2.2, height: 4.6, radius: 1.1).fill()
        NSBezierPath(ovalIn: NSRect(x: 7.85, y: 11.4, width: 2.3, height: 2.3)).fill()
    }

    // Draw in top-left 18×18 coordinates, stored upright in an unflipped NSImage.
    private static func drawing(_ body: @escaping () -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let context = NSGraphicsContext.current!.cgContext
            context.translateBy(x: 0, y: 18)
            context.scaleBy(x: 1, y: -1)
            body()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func roundedRect(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height), xRadius: radius, yRadius: radius)
    }

    private static func roundedPolygon(points: [CGPoint], radius: CGFloat) -> NSBezierPath {
        let path = CGMutablePath()
        let count = points.count
        let first = CGPoint(x: (points[count - 1].x + points[0].x) / 2, y: (points[count - 1].y + points[0].y) / 2)
        path.move(to: first)
        for index in 0..<count {
            path.addArc(tangent1End: points[index], tangent2End: points[(index + 1) % count], radius: radius)
        }
        path.closeSubpath()
        return NSBezierPath(cgPath: path)
    }

    private static func knockOut(_ path: NSBezierPath) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.compositingOperation = .clear
        NSColor.black.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}
