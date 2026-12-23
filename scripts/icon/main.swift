import AppKit

// Draws the app icon at every size macOS wants. Run by scripts/make-icon.sh.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])

func png(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let side = CGFloat(pixels)
    func drawing(_ body: @escaping (NSRect) -> Void) -> NSImage {
        NSImage(size: NSSize(width: side, height: side), flipped: true) { body($0); return true }
    }
    // The tortoise is drawn on its own layer because it cuts out its shell.
    let tortoise = drawing { r in
        TortoiseIcon.draw(in: r.insetBy(dx: side * 0.17, dy: side * 0.2), level: 0.5, colors: .green)
    }
    let background = drawing { r in
        // Apple's grid: an 824-point tile on a 1024-point canvas.
        let tile = r.insetBy(dx: side * 100 / 1024, dy: side * 100 / 1024)
        TortoiseIcon.Colors.rgb(0x9FE1CB).setFill()
        NSBezierPath(roundedRect: tile, xRadius: side * 185 / 1024, yRadius: side * 185 / 1024).fill()
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let all = NSRect(x: 0, y: 0, width: side, height: side)
    background.draw(in: all)
    tortoise.draw(in: all)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try png(size).write(to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try png(size * 2).write(to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
