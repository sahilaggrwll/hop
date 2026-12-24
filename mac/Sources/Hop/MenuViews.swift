import AppKit

struct PhoneTrack {
    var title: String, artist: String, playing: Bool, art: NSImage?
}

private let menuWidth: CGFloat = 290
private let margin: CGFloat = 14

private func label(_ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) -> NSTextField {
    let field = NSTextField(labelWithString: "")
    field.font = .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.lineBreakMode = .byTruncatingTail
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
}

private func symbol(_ name: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: size, weight: weight))
}

/// A rounded area of colour that follows light and dark mode.
private final class Tile: NSView {
    var color: NSColor { didSet { needsDisplay = true } }
    private let radius: CGFloat

    init(_ color: NSColor, radius: CGFloat) {
        self.color = color
        self.radius = radius
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirty: NSRect) {
        color.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }
}

/// The top of the menu: which phone, whether it's connected, and its battery.
final class HeaderView: NSView {
    private let badge = Tile(.controlAccentColor, radius: 17)
    private let name = label(13, .semibold, .labelColor)
    private let status = label(11, .regular, .secondaryLabelColor)
    private let percent = label(12, .regular, .secondaryLabelColor)
    private let gauge = NSImageView()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: menuWidth, height: 50))
        let icon = NSImageView(image: symbol("smartphone", 17, .medium) ?? NSImage())
        icon.contentTintColor = .white
        icon.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(icon)

        let words = NSStackView(views: [name, status])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 1
        gauge.contentTintColor = .secondaryLabelColor
        percent.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = NSStackView(views: [badge, words, NSView(), percent, gauge])
        row.spacing = 5
        row.setCustomSpacing(10, after: badge)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 34), badge.heightAnchor.constraint(equalToConstant: 34),
            icon.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margin),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func show(name phone: String?, connected: Bool, battery: (level: Int, charging: Bool)?) {
        name.stringValue = phone ?? "Hop"
        status.stringValue = phone == nil ? "No phone paired" : connected ? "Connected" : "Not connected"
        badge.color = connected ? .controlAccentColor : .tertiaryLabelColor
        let shown = connected ? battery : nil
        percent.isHidden = shown == nil
        gauge.isHidden = shown == nil
        guard let shown else { return }
        percent.stringValue = "\(shown.level)%"
        let step = [0, 25, 50, 75, 100].min { abs($0 - shown.level) < abs($1 - shown.level) }!
        gauge.image = symbol(shown.charging ? "battery.100percent.bolt" : "battery.\(step)percent", 15)
        gauge.contentTintColor = shown.level <= 20 && !shown.charging ? .systemRed : .secondaryLabelColor
    }
}

/// What the phone is playing, with controls, laid out like Now Playing in Control Center.
final class PlayerView: NSView {
    private let send: (String) -> Void
    private let art = NSImageView()
    private let title = label(13, .semibold, .labelColor)
    private let artist = label(11, .regular, .secondaryLabelColor)
    private var play: NSButton!
    private var isPlaying = false

    init(send: @escaping (String) -> Void) {
        self.send = send
        super.init(frame: NSRect(x: 0, y: 0, width: menuWidth, height: 102))
        let tile = Tile(.quaternarySystemFill, radius: 12)
        addSubview(tile)

        art.wantsLayer = true
        art.layer?.cornerRadius = 7
        art.layer?.masksToBounds = true
        art.imageScaling = .scaleProportionallyUpOrDown
        let words = NSStackView(views: [title, artist])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 1
        let top = NSStackView(views: [art, words])
        top.spacing = 10

        play = button("play.fill", 21, "Play or Pause", #selector(playPressed))
        let controls = NSStackView(views: [
            button("speaker.wave.1.fill", 13, "Quieter", #selector(quieterPressed)),
            button("backward.fill", 16, "Previous", #selector(previousPressed)),
            play,
            button("forward.fill", 16, "Next", #selector(nextPressed)),
            button("speaker.wave.3.fill", 13, "Louder", #selector(louderPressed)),
        ])
        controls.distribution = .fillEqually
        for view in [top, controls] {
            view.translatesAutoresizingMaskIntoConstraints = false
            tile.addSubview(view)
        }
        NSLayoutConstraint.activate([
            tile.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            tile.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            tile.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            tile.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            art.widthAnchor.constraint(equalToConstant: 38), art.heightAnchor.constraint(equalToConstant: 38),
            top.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 10),
            top.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -10),
            top.topAnchor.constraint(equalTo: tile.topAnchor, constant: 10),
            controls.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: 10),
            controls.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -10),
            controls.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            controls.heightAnchor.constraint(equalToConstant: 28),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func show(_ track: PhoneTrack) {
        title.stringValue = track.title
        artist.stringValue = track.artist
        artist.isHidden = track.artist.isEmpty
        art.image = track.art ?? symbol("music.note", 18, .medium)
        art.contentTintColor = .secondaryLabelColor
        art.layer?.backgroundColor = track.art == nil ? NSColor.tertiaryLabelColor.withAlphaComponent(0.15).cgColor : nil
        isPlaying = track.playing
        play.image = symbol(isPlaying ? "pause.fill" : "play.fill", 21)
    }

    private func button(_ name: String, _ size: CGFloat, _ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(image: symbol(name, size) ?? NSImage(), target: self, action: action)
        button.isBordered = false
        button.contentTintColor = .labelColor
        button.toolTip = title
        button.setAccessibilityLabel(title)
        return button
    }

    @objc private func previousPressed() { send("prev") }
    @objc private func nextPressed() { send("next") }
    @objc private func quieterPressed() { send("quieter") }
    @objc private func louderPressed() { send("louder") }
    @objc private func playPressed() {
        // Show it at once. The phone confirms a moment later.
        isPlaying.toggle()
        play.image = symbol(isPlaying ? "pause.fill" : "play.fill", 21)
        send("play")
    }
}
