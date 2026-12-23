import AppKit
import SwiftUI

/// A borderless, transparent panel whose only visible part is a rounded
/// sheet of system material, sized exactly to its content.
/// - macOS 26+: `NSGlassEffectView`, the glass system drop-downs use.
/// - macOS 13–15: `NSVisualEffectView` with the `.menu` material.
/// Both follow light/dark mode and "Reduce transparency" by themselves.
final class GlassPanel: NSPanel {
    static let cornerRadius: CGFloat = 18
    private static let gap: CGFloat = 6
    /// Transparent room around the sheet for the soft shadow the glass draws
    /// inside the window; without it the shadow is cut off square at the corners.
    private static let shadowMargin: CGFloat = 32
    private static let screenMargin: CGFloat = 8

    var onDismiss: (() -> Void)?
    private let anchor: NSRect
    private let visibleArea: NSRect

    init(anchor: NSRect, screen: NSScreen?) {
        self.anchor = anchor
        self.visibleArea = screen?.visibleFrame ?? anchor
        super.init(contentRect: NSRect(x: 0, y: 0, width: PopoverView.width, height: 200),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isReleasedWhenClosed = false
        animationBehavior = .utilityWindow
    }

    override var canBecomeKey: Bool { true }

    /// The shadow margin overlaps the menu bar; don't let AppKit push it down.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    func setContent<Content: View>(_ view: Content) {
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []   // the panel is sized by fit(_:), not by constraints
        let fitting = NSHostingController(rootView: view).sizeThatFits(in: NSSize(width: PopoverView.width, height: 10_000))

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = Self.cornerRadius
            // A light wash keeps small text readable over dark windows.
            glass.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(0.35)
            glass.contentView = host
            embed(glass)
            hasShadow = false   // the glass brings its own
        } else {
            let effect = NSVisualEffectView()
            effect.material = .menu
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.maskImage = Self.roundedMask(radius: Self.cornerRadius)
            host.frame = effect.bounds
            host.autoresizingMask = [.width, .height]
            effect.addSubview(host)
            embed(effect)
        }
        fit(fitting)
    }

    private func embed(_ sheet: NSView) {
        let container = MarginView(frame: NSRect(origin: .zero, size: frame.size))
        container.onClick = { [weak self] in self?.onDismiss?() }
        sheet.frame = container.bounds.insetBy(dx: Self.shadowMargin, dy: Self.shadowMargin)
        sheet.autoresizingMask = [.width, .height]
        container.addSubview(sheet)
        contentView = container
    }

    /// Resizes to the content, keeping the top edge just under the menu bar.
    func fit(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let width = ceil(size.width), height = ceil(size.height)
        var x = anchor.midX - width / 2
        x = min(max(x, visibleArea.minX + Self.screenMargin), visibleArea.maxX - width - Self.screenMargin)
        let sheet = NSRect(x: x.rounded(), y: (anchor.minY - Self.gap - height).rounded(), width: width, height: height)
        let new = sheet.insetBy(dx: -Self.shadowMargin, dy: -Self.shadowMargin)
        guard new != frame else { return }
        setFrame(new, display: true)
        if hasShadow { invalidateShadow() }
    }

    override func cancelOperation(_ sender: Any?) { onDismiss?() }   // Esc

    override func resignKey() {
        super.resignKey()
        onDismiss?()
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// The invisible shadow margin: a click there counts as a click outside.
private final class MarginView: NSView {
    var onClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onClick?() }
    override func rightMouseDown(with event: NSEvent) { onClick?() }
}
