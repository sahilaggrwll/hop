import AppKit

struct PhoneCall {
    var key: String, app: String, name: String, detail: String, icon: NSImage?, photo: NSImage?
    var canAnswer: Bool, canDecline: Bool
}

/// Shows a ringing call in the corner of the screen until it's answered or stops.
/// A normal notification would leave after a few seconds, while the phone is still ringing.
final class CallPanel {
    /// The call's key, and true to accept it or false to decline.
    var onChoice: (String, Bool) -> Void = { _, _ in }

    private var panel: NSPanel?
    private var call: PhoneCall?
    private var view: CallView?
    private var timeout: Timer?

    func show(_ new: PhoneCall) {
        let isNew = call?.key != new.key || panel == nil
        call = new
        if !isNew {
            view?.show(new)
            return
        }
        close()
        call = new
        let view = CallView(
            choose: { [weak self] in self?.choose($0) }, hide: { [weak self] in self?.close() })
        view.show(new)
        self.view = view
        let panel = makePanel(view)
        self.panel = panel
        panel.orderFrontRegardless()
        NSSound(named: "Glass")?.play()
    }

    func hide(key: String) { if call?.key == key { close() } }

    /// The phone couldn't do it, so let the user try again.
    func failed(key: String) {
        guard let call, call.key == key else { return }
        timeout?.invalidate()
        view?.show(call)
        view?.say("That didn't work. Use your phone.")
    }

    /// Takes the panel away. It never declines the call.
    func close() {
        timeout?.invalidate()
        panel?.orderOut(nil)
        panel = nil
        view = nil
        call = nil
    }

    private func choose(_ accept: Bool) {
        guard let key = call?.key else { return }
        view?.wait(accept ? "Answering on your phone…" : "Declining…")
        onChoice(key, accept)
        timeout?.invalidate()
        timeout = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in self?.failed(key: key) }
    }

    private func makePanel(_ view: CallView) -> NSPanel {
        let size = view.fittingSize
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = background(view)
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrame(NSRect(
                x: screen.maxX - size.width - 12, y: screen.maxY - size.height - 12,
                width: size.width, height: size.height), display: true)
        }
        return panel
    }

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

/// Who's calling, with round buttons to decline and accept.
final class CallView: NSView {
    private let choose: (Bool) -> Void, hide: () -> Void
    private let picture = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private var decline: RoundButton!, accept: RoundButton!, later: NSButton!

    init(choose: @escaping (Bool) -> Void, hide: @escaping () -> Void) {
        self.choose = choose
        self.hide = hide
        super.init(frame: .zero)
        decline = RoundButton("phone.down.fill", "Decline", .systemRed, self, #selector(declinePressed))
        accept = RoundButton("phone.fill", "Accept", .systemGreen, self, #selector(acceptPressed))
        later = CallButton(
            image: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)!
                .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))!,
            target: self, action: #selector(hidePressed))
        later.isBordered = false
        later.contentTintColor = .tertiaryLabelColor
        later.toolTip = "Hide. Your phone keeps ringing."
        later.setAccessibilityLabel("Hide")

        name.font = .systemFont(ofSize: 13, weight: .semibold)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        for label in [name, detail] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        picture.wantsLayer = true
        picture.layer?.masksToBounds = true
        picture.imageScaling = .scaleProportionallyUpOrDown
        let words = NSStackView(views: [name, detail])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 2
        let row = NSStackView(views: [later, picture, words, NSView(), decline, accept])
        row.spacing = 10
        row.setCustomSpacing(8, after: later)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 350), heightAnchor.constraint(equalToConstant: 68),
            later.widthAnchor.constraint(equalToConstant: 16), later.heightAnchor.constraint(equalToConstant: 40),
            picture.widthAnchor.constraint(equalToConstant: 40), picture.heightAnchor.constraint(equalToConstant: 40),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func show(_ call: PhoneCall) {
        name.stringValue = call.name
        detail.stringValue = [call.app, call.detail].filter { !$0.isEmpty }.joined(separator: " · ")
        picture.image = call.photo ?? call.icon
        picture.layer?.cornerRadius = call.photo == nil ? 9 : 20
        picture.isHidden = picture.image == nil
        accept.isHidden = !call.canAnswer
        decline.isHidden = !call.canDecline
        accept.isEnabled = true
        decline.isEnabled = true
    }

    func say(_ text: String) { detail.stringValue = text }

    func wait(_ text: String) {
        say(text)
        accept.isEnabled = false
        decline.isEnabled = false
    }

    @objc private func acceptPressed() { choose(true) }
    @objc private func declinePressed() { choose(false) }
    @objc private func hidePressed() { hide() }
}

/// Works on the first click, even while another app is in front.
private class CallButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class RoundButton: CallButton {
    private let color: NSColor

    init(_ symbol: String, _ title: String, _ color: NSColor, _ target: AnyObject, _ action: Selector) {
        self.color = color
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .medium).applying(.init(paletteColors: [.white])))
        self.target = target
        self.action = action
        isBordered = false
        toolTip = title
        setAccessibilityLabel(title)
        widthAnchor.constraint(equalToConstant: 38).isActive = true
        heightAnchor.constraint(equalToConstant: 38).isActive = true
    }

    required init?(coder: NSCoder) { nil }

    /// Without this the symbol's own margins stretch the circle.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    override func draw(_ dirty: NSRect) {
        color.withAlphaComponent(!isEnabled ? 0.4 : isHighlighted ? 0.75 : 1).setFill()
        NSBezierPath(ovalIn: bounds).fill()
        super.draw(dirty)
    }
}
