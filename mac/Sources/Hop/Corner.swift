import AppKit

/// What Hop shows in the top right corner of the screen, one below the other: a ringing call, then the newest pop-ups.
final class Corner {
    static let shared = Corner()

    private var panels: [CornerPanel] = []
    private var screen: NSScreen?

    func add(_ panel: CornerPanel) {
        if panels.isEmpty { screen = NSScreen.main }
        panels.insert(panel, at: panel.isCall ? 0 : panels.firstIndex { !$0.isCall } ?? panels.count)
        panel.alphaValue = 0
        arrange()
        panel.orderFrontRegardless()
        fade(panel, to: 1)
    }

    func remove(_ panel: CornerPanel) {
        panels.removeAll { $0 === panel }
        arrange()
        fade(panel, to: 0) { panel.orderOut(nil) }
    }

    /// Call this when a panel's content has changed size.
    func arrange() {
        guard let area = (screen ?? NSScreen.main)?.visibleFrame else { return }
        var top = area.maxY - 12
        for panel in panels {
            let size = panel.content.fittingSize
            top -= size.height
            panel.setFrame(NSRect(x: area.maxX - size.width - 12, y: top, width: size.width, height: size.height), display: true)
            top -= 8
        }
    }

    private func fade(_ panel: NSPanel, to alpha: CGFloat, then done: @escaping () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({
            $0.duration = 0.2
            panel.animator().alphaValue = alpha
        }, completionHandler: done)
    }
}

/// A floating window that never takes over from the app you're in.
final class CornerPanel: NSPanel {
    let content: NSView, isCall: Bool
    /// On only while a reply is being typed.
    var takesKeys = false

    init(_ content: NSView, isCall: Bool = false) {
        self.content = content
        self.isCall = isCall
        super.init(
            contentRect: NSRect(origin: .zero, size: content.fittingSize), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        contentView = background(content)
    }

    override var canBecomeKey: Bool { takesKeys }

    private func background(_ view: NSView) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 24
            glass.contentView = view
            return glass
        }
        let blur = NSVisualEffectView()
        blur.material = .popover
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 18
        blur.layer?.masksToBounds = true
        view.frame = blur.bounds
        view.autoresizingMask = [.width, .height]
        blur.addSubview(view)
        return blur
    }
}

/// Works on the first click, even while another app is in front.
class PanelButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
