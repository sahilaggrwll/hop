import AppKit

/// The Hop mark, a laptop with a phone in front. Used in the menu bar and, by icon.swift, for the app icon.
enum HopMark {
    /// Draws in a 24 x 24 space.
    static func draw(_ color: NSColor) {
        color.set()
        stroke(box(2.6, 7.4, 15.2, 10.8, 1.9))
        let base = NSBezierPath()
        base.move(to: NSPoint(x: 1.6, y: 4.2))
        base.line(to: NSPoint(x: 13, y: 4.2))
        stroke(base)
        clear(box(13.1, 1.5, 9.6, 14.8, 3.1)) // a gap, so the phone stands clear of the laptop
        color.set()
        box(14.6, 3, 6.6, 11.8, 1.7).fill()
        clear(NSBezierPath(ovalIn: NSRect(x: 17.15, y: 12.25, width: 1.5, height: 1.5)))
    }

    static func image(size: CGFloat, color: NSColor = .black) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            // Drawn in its own layer, because clearing would also cut through whatever is behind it.
            NSGraphicsContext.current?.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            let scale = NSAffineTransform()
            scale.scale(by: rect.width / 24)
            scale.concat()
            draw(color)
            NSGraphicsContext.current?.cgContext.endTransparencyLayer()
            return true
        }
    }

    private static func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
    }

    private static func stroke(_ path: NSBezierPath) {
        path.lineWidth = 1.6
        path.lineCapStyle = .round
        path.stroke()
    }

    private static func clear(_ path: NSBezierPath) {
        NSGraphicsContext.current?.compositingOperation = .clear
        path.fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
    }
}
