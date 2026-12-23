import AppKit

/// Trundle's tortoise. The shell fills from the bottom as the weekly limit
/// is used. One drawing serves the menu bar, the popover and the app icon.
enum TortoiseIcon {
    struct Colors {
        var body: NSColor
        var outline: NSColor
        var empty: NSColor
        var full: NSColor
        var eye: NSColor

        static let green = Colors(body: rgb(0x1D9E75), outline: rgb(0x085041), empty: rgb(0x5DCAA5),
                                  full: rgb(0x085041), eye: rgb(0x04342C))

        /// One colour throughout, for the menu bar.
        static func single(_ color: NSColor) -> Colors {
            Colors(body: color, outline: color, empty: .clear, full: color, eye: .clear)
        }

        static func rgb(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
    }

    /// The drawing's own units; y points down.
    static let bounds = NSSize(width: 84, height: 44)

    /// Draws into the current context, scaled to fit `rect` (flipped).
    static func draw(in rect: NSRect, level: Double, colors: Colors) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        let transform = NSAffineTransform()
        transform.translateX(by: rect.midX - bounds.width * scale / 2, yBy: rect.midY - bounds.height * scale / 2)
        transform.scale(by: scale)
        transform.concat()

        colors.body.setFill()
        let head = NSBezierPath(ovalIn: NSRect(x: 60, y: 8, width: 21, height: 21))
        head.fill()
        polygon([(56, 18), (72, 26), (72, 32), (56, 32)]).fill()                    // neck
        polygon([(9, 27), (1, 33), (10, 33)]).fill()                                 // tail
        for x in [14.0, 45] {
            NSBezierPath(roundedRect: NSRect(x: x, y: 28, width: 13, height: 15), xRadius: 4, yRadius: 4).fill()
        }

        let shell = NSBezierPath()
        shell.appendArc(withCenter: NSPoint(x: 36, y: 31), radius: 27, startAngle: 180, endAngle: 360)
        shell.close()
        NSGraphicsContext.saveGraphicsState()
        // Cut the shell out first, so limbs don't show through an empty one.
        NSGraphicsContext.current?.compositingOperation = .clear
        shell.fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        shell.addClip()
        colors.empty.setFill()
        NSRect(x: 0, y: 0, width: 84, height: 44).fill()
        colors.full.setFill()
        let height = 27 * CGFloat(min(max(level, 0), 1))
        NSRect(x: 0, y: 31 - height, width: 84, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()

        colors.outline.setStroke()
        shell.lineWidth = 5
        shell.lineJoinStyle = .round
        shell.stroke()
        colors.eye.setFill()
        NSBezierPath(ovalIn: NSRect(x: 71, y: 14, width: 4.5, height: 4.5)).fill()
    }

    static func image(height: CGFloat, level: Double, colors: Colors) -> NSImage {
        let size = NSSize(width: (height * bounds.width / bounds.height).rounded(), height: height)
        return NSImage(size: size, flipped: true) { rect in
            draw(in: rect, level: level, colors: colors)
            return true
        }
    }

    /// Black template image that macOS tints to suit the menu bar, or a
    /// fixed colour when something needs attention.
    static func menuBar(level: Double, color: NSColor?, muted: Bool) -> NSImage {
        let ink = (color ?? .black).withAlphaComponent(muted ? 0.45 : 1)
        let image = image(height: 13, level: level, colors: .single(ink))
        image.isTemplate = color == nil
        return image
    }

    private static func polygon(_ points: [(Double, Double)]) -> NSBezierPath {
        let path = NSBezierPath()
        for (i, p) in points.enumerated() {
            i == 0 ? path.move(to: NSPoint(x: p.0, y: p.1)) : path.line(to: NSPoint(x: p.0, y: p.1))
        }
        path.close()
        return path
    }
}
