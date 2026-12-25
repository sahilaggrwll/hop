import AppKit

/// The small window used while pairing.
final class PairPanel: NSObject, NSWindowDelegate {
    var onClose: () -> Void = {}
    var isVisible: Bool { panel?.isVisible ?? false }

    private var panel: NSPanel?
    private let heading = NSTextField(labelWithString: "")
    private let code = CodeView()
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let cancel = NSButton(title: "Cancel", target: nil, action: nil)
    private let confirm = NSButton(title: "Codes Match", target: nil, action: nil)
    private var onConfirm: () -> Void = {}

    func showWaiting(macName: String, address: String) {
        show(
            "Pair your phone", code: nil,
            detail: "Open Hop on your phone and tap “\(macName)”.\n\nBoth need to be on the same Wi-Fi. If your Mac isn't listed, type this address on the phone:\n\(address)",
            cancelTitle: "Cancel", confirm: nil)
    }

    /// `approve` asks who's there, and says whether this Mac's owner agreed.
    func showCode(
        _ digits: String, approve: @escaping (@escaping (Bool) -> Void) -> Void, confirm: @escaping () -> Void
    ) {
        show(
            "Does your phone show this code?", code: digits,
            detail: "If the codes are different, press Cancel.", cancelTitle: "Cancel"
        ) { [weak self] in
            self?.confirm.isEnabled = false
            approve { approved in
                // The window may have closed or moved on to another code in the meantime.
                guard let self, self.isVisible, !self.code.isHidden, self.code.digits == digits else { return }
                self.confirm.isEnabled = !approved
                self.detail.stringValue = approved
                    ? "Now confirm on your phone." : "Pairing needs Touch ID or this Mac's password."
                if approved { confirm() }
            }
        }
    }

    func showDone(_ phone: String) {
        show("Paired with \(phone)", code: nil, detail: "Hop stays in your menu bar.", cancelTitle: "Done", confirm: nil)
    }

    func showFailure(_ message: String) {
        show("Something went wrong", code: nil, detail: message, cancelTitle: "Close", confirm: nil)
    }

    private func show(
        _ title: String, code digits: String?, detail text: String, cancelTitle: String, confirm action: (() -> Void)?
    ) {
        let panel = self.panel ?? build()
        self.panel = panel
        heading.stringValue = title
        code.digits = digits ?? ""
        code.isHidden = digits == nil
        detail.stringValue = text
        cancel.title = cancelTitle
        confirm.isHidden = action == nil
        confirm.isEnabled = true
        onConfirm = action ?? {}
        panel.layoutIfNeeded()
        if let size = panel.contentView?.fittingSize { panel.setContentSize(size) }
        if !panel.isVisible { panel.center() }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    private func build() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 300),
            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "Hop"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self

        let icon = NSImageView(image: NSApp.applicationIconImage)
        heading.font = .systemFont(ofSize: 15, weight: .bold)
        heading.alignment = .center
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .center
        detail.isSelectable = true
        cancel.target = self
        cancel.action = #selector(cancelPressed)
        cancel.keyEquivalent = "\u{1b}"
        confirm.target = self
        confirm.action = #selector(confirmPressed)
        confirm.keyEquivalent = "\r"
        for button in [cancel, confirm] { button.controlSize = .large }

        let buttons = NSStackView(views: [cancel, confirm])
        buttons.distribution = .fillEqually
        buttons.spacing = 10
        let stack = NSStackView(views: [icon, heading, code, detail, buttons])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(8, after: icon)
        stack.setCustomSpacing(20, after: detail)
        stack.edgeInsets = NSEdgeInsets(top: 28, left: 24, bottom: 20, right: 24)
        NSLayoutConstraint.activate([
            stack.widthAnchor.constraint(equalToConstant: 340),
            icon.widthAnchor.constraint(equalToConstant: 72), icon.heightAnchor.constraint(equalToConstant: 72),
            detail.widthAnchor.constraint(equalToConstant: 292),
            buttons.widthAnchor.constraint(equalToConstant: 292),
        ])
        panel.contentView = stack
        return panel
    }

    @objc private func confirmPressed() { onConfirm() }
    @objc private func cancelPressed() { panel?.close() }
    func windowWillClose(_ note: Notification) { onClose() }
}

/// Six digits, each in its own box, as Apple shows its codes.
private final class CodeView: NSView {
    var digits = "" {
        didSet {
            needsDisplay = true
            setAccessibilityLabel(digits.map(String.init).joined(separator: " "))
        }
    }

    private let box = NSSize(width: 36, height: 46), gap: CGFloat = 7, middle: CGFloat = 12

    override var intrinsicContentSize: NSSize { NSSize(width: box.width * 6 + gap * 5 + middle, height: box.height) }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }

    override func draw(_ dirty: NSRect) {
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 25, weight: .medium), .foregroundColor: NSColor.labelColor,
        ]
        for (i, digit) in digits.enumerated() {
            let x = CGFloat(i) * (box.width + gap) + (i >= 3 ? middle : 0)
            NSColor.quaternarySystemFill.setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: 0, width: box.width, height: box.height), xRadius: 9, yRadius: 9).fill()
            let text = String(digit) as NSString, size = text.size(withAttributes: style)
            text.draw(at: NSPoint(x: x + (box.width - size.width) / 2, y: (box.height - size.height) / 2), withAttributes: style)
        }
    }
}

/// This Mac's address on the local network, for typing in by hand.
func localAddress() -> String? {
    var first: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&first) == 0 else { return nil }
    defer { freeifaddrs(first) }
    var found: [String: String] = [:]
    var next = first
    while let entry = next?.pointee {
        next = entry.ifa_next
        guard let address = entry.ifa_addr, address.pointee.sa_family == AF_INET else { continue }
        let name = String(cString: entry.ifa_name)
        guard name.hasPrefix("en") else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
        found[name] = String(cString: host)
    }
    return found.sorted { $0.key < $1.key }.first?.value
}
