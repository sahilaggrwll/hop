import AppKit

struct PopUp {
    enum Action { case reply, copyCode }
    var key: String, app: String, title: String, body: String, icon: NSImage?, photo: NSImage?, action: Action?
}

/// Shows the phone's notifications in Hop's own windows, because macOS puts Hop's icon on any that it draws.
final class PopUps {
    var onReply: (String, String) -> Void = { _, _ in }
    var onDismiss: (String) -> Void = { _ in }
    var onCopyCode: (String) -> Void = { _ in }

    private static let limit = 4, seconds = 6.0
    /// Newest last.
    private var items: [Item] = []

    private final class Item {
        let key: String, view = PopUpView()
        lazy var panel = CornerPanel(view)
        var timer: Timer?
        init(key: String) { self.key = key }
    }

    func isShowing(_ key: String) -> Bool { items.contains { $0.key == key } }

    func show(_ popUp: PopUp) {
        if let item = items.first(where: { $0.key == popUp.key }) {
            item.view.show(popUp)
            Corner.shared.arrange()
            startTimer(item)
            return
        }
        if items.count >= Self.limit, let oldest = items.first(where: { !$0.view.isBusy }) { close(oldest) }
        let key = popUp.key, item = Item(key: key)
        item.view.show(popUp)
        item.view.onDismiss = { [weak self] in
            self?.close(key: key)
            self?.onDismiss(key)
        }
        item.view.onHide = { [weak self] in self?.close(key: key) }
        item.view.onCopyCode = { [weak self] in self?.onCopyCode(key) }
        item.view.onReply = { [weak self] in
            self?.close(key: key)
            self?.onReply(key, $0)
        }
        item.view.onResize = { Corner.shared.arrange() }
        item.view.onBusy = { [weak self, weak item] in if let item { self?.startTimer(item) } }
        items.append(item)
        Corner.shared.add(item.panel)
        startTimer(item)
    }

    /// Takes it off the screen only. It stays in Notification Centre and on the phone.
    func close(key: String) { items.filter { $0.key == key }.forEach(close) }
    func closeAll() { items.forEach(close) }

    private func close(_ item: Item) {
        item.timer?.invalidate()
        items.removeAll { $0 === item }
        Corner.shared.remove(item.panel)
    }

    /// Starts the wait again, or stops it while the pointer is on the pop-up or a reply is being typed.
    private func startTimer(_ item: Item) {
        item.timer?.invalidate()
        guard !item.view.isBusy else { return }
        item.timer = Timer.scheduledTimer(withTimeInterval: Self.seconds, repeats: false) { [weak self, weak item] _ in
            if let item { self?.close(item) }
        }
    }
}

/// The phone app's icon, the message, and a button to reply or copy a code.
final class PopUpView: NSView, NSTextFieldDelegate {
    var onDismiss = {}, onHide = {}, onCopyCode = {}, onResize = {}, onBusy = {}
    var onReply: (String) -> Void = { _ in }
    var isBusy: Bool { isHovered || !replyRow.isHidden }

    private static let width: CGFloat = 350, iconSize: CGFloat = 38, photoSize: CGFloat = 34, gap: CGFloat = 10
    private let icon = NSImageView(), photo = NSImageView()
    private let title = label(13, .semibold, .labelColor)
    private let app = label(11, .regular, .secondaryLabelColor)
    private let body = NSTextField(wrappingLabelWithString: "")
    private let field = NSTextField()
    private var button: NSButton!, close: NSButton!, replyRow: NSStackView!
    private var action: PopUp.Action?
    private var isHovered = false

    init() {
        super.init(frame: .zero)
        button = PanelButton(title: "", target: self, action: #selector(buttonPressed))
        button.controlSize = .small
        button.bezelStyle = .rounded
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        close = PanelButton(
            image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)!
                .withSymbolConfiguration(.init(pointSize: 17, weight: .regular)
                    .applying(.init(paletteColors: [.labelColor, .windowBackgroundColor])))!,
            target: self, action: #selector(closePressed))
        close.isBordered = false
        close.toolTip = "Dismiss, on your phone too"
        close.setAccessibilityLabel("Dismiss")
        close.isHidden = true

        for (picture, radius) in [(icon, 9), (photo, Self.photoSize / 2)] {
            picture.wantsLayer = true
            picture.layer?.cornerRadius = radius
            picture.layer?.masksToBounds = true
            picture.imageScaling = .scaleProportionallyUpOrDown
        }
        body.font = .systemFont(ofSize: 12)
        body.isSelectable = false
        body.maximumNumberOfLines = 3
        body.cell?.truncatesLastVisibleLine = true
        let words = NSStackView(views: [title, app, body])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 1
        words.setCustomSpacing(3, after: app)
        words.setHuggingPriority(.init(1), for: .horizontal) // so the button stays at the right edge
        let row = NSStackView(views: [icon, words, photo, button])
        row.spacing = Self.gap

        field.placeholderString = "Message"
        field.bezelStyle = .roundedBezel
        field.delegate = self
        field.target = self
        field.action = #selector(sendPressed)
        let send = PanelButton(title: "Send", target: self, action: #selector(sendPressed))
        send.bezelStyle = .rounded
        send.setContentCompressionResistancePriority(.required, for: .horizontal)
        replyRow = NSStackView(views: [field, send])
        replyRow.spacing = 8
        replyRow.isHidden = true

        let column = NSStackView(views: [row, replyRow])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 10
        for view in [column, close!] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.width),
            icon.widthAnchor.constraint(equalToConstant: Self.iconSize), icon.heightAnchor.constraint(equalToConstant: Self.iconSize),
            photo.widthAnchor.constraint(equalToConstant: Self.photoSize), photo.heightAnchor.constraint(equalToConstant: Self.photoSize),
            row.widthAnchor.constraint(equalTo: column.widthAnchor), replyRow.widthAnchor.constraint(equalTo: column.widthAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            column.topAnchor.constraint(equalTo: topAnchor, constant: 13),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -13),
            close.centerXAnchor.constraint(equalTo: icon.leadingAnchor, constant: 2),
            close.centerYAnchor.constraint(equalTo: icon.topAnchor, constant: 2),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    func show(_ popUp: PopUp) {
        action = popUp.action
        icon.image = popUp.icon
        icon.isHidden = popUp.icon == nil
        photo.image = popUp.photo
        photo.isHidden = popUp.photo == nil
        title.stringValue = popUp.title
        app.stringValue = popUp.app
        app.isHidden = popUp.app == popUp.title
        body.stringValue = popUp.body
        body.isHidden = popUp.body.isEmpty
        button.title = popUp.action == .copyCode ? "Copy Code" : "Reply"
        button.isHidden = popUp.action == nil || !replyRow.isHidden
        fitText()
    }

    /// The text's height depends on how much room the other parts leave.
    private func fitText() {
        var room = Self.width - 28
        if !icon.isHidden { room -= Self.iconSize + Self.gap }
        if !photo.isHidden { room -= Self.photoSize + Self.gap }
        if !button.isHidden { room -= button.fittingSize.width + Self.gap }
        body.preferredMaxLayoutWidth = room
    }

    // MARK: - Pointer and keyboard

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Everything but the buttons and the reply box counts as the pop-up itself.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSButton || hit.isDescendant(of: field) ? hit : self
    }

    override func mouseDown(with event: NSEvent) { }

    override func mouseUp(with event: NSEvent) {
        guard replyRow.isHidden, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        if action == .copyCode { onCopyCode() } else { onDismiss() }
    }

    override func mouseEntered(with event: NSEvent) { hover(true) }
    override func mouseExited(with event: NSEvent) { hover(false) }

    private func hover(_ on: Bool) {
        isHovered = on
        close.isHidden = !on
        onBusy()
    }

    @objc private func closePressed() { onDismiss() }

    @objc private func buttonPressed() {
        guard action == .reply else { return onCopyCode() }
        replyRow.isHidden = false
        button.isHidden = true
        fitText()
        onResize()
        onBusy()
        (window as? CornerPanel)?.takesKeys = true
        window?.makeKey()
        window?.makeFirstResponder(field)
    }

    @objc private func sendPressed() {
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { onReply(text) }
    }

    /// Escape puts the pop-up away without sending or dismissing anything.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(cancelOperation) else { return false }
        onHide()
        return true
    }
}
