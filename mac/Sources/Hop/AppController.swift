import AppKit
import HopCore
import LocalAuthentication
import ServiceManagement

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let macName = Host.current().localizedName ?? "Mac"
    private lazy var server = Server(name: macName)
    private let notifier = Notifier()
    private let clipboard = Clipboard()
    private let nowPlaying = NowPlaying()
    private let pairPanel = PairPanel()
    private let callPanel = CallPanel()

    private var statusItem: NSStatusItem!
    private var pairing = Pairing.load()
    private var battery: (level: Int, charging: Bool)?
    private var phoneTrack: PhoneTrack?
    private var header: HeaderView?
    private var player: PlayerView?
    private var isRinging = false
    private var port = Server.defaultPort
    private var problem: String?
    private var quitSignal: DispatchSourceSignal?

    // MARK: - Start

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        NSApp.mainMenu = editMenu()
        refreshIcon()

        server.key = pairing?.key
        server.onListening = { [weak self] in self?.port = $0; self?.problem = nil }
        server.onListenError = { [weak self] in self?.problem = $0 }
        server.onConnect = { [weak self] in self?.phoneConnected($0) }
        server.onDisconnect = { [weak self] in self?.phoneDisconnected() }
        server.onMessage = { [weak self] in self?.handle($0) }
        server.onPairingCode = { [weak self] code, confirm in
            self?.pairPanel.showCode(code, approve: { self?.askOwner(then: $0) }, confirm: confirm)
        }
        server.onPairingEnded = { [weak self] in self?.pairingEnded() }
        server.onPaired = { [weak self] in self?.paired($0, $1) }
        server.start()

        notifier.onReply = { [weak self] in self?.server.send(["t": "reply", "key": $0, "text": $1]) }
        notifier.onDismiss = { [weak self] in self?.server.send(["t": "dismiss", "key": $0]) }
        notifier.onCode = { [weak self] in self?.clipboard.write($0, secret: true) }
        callPanel.onChoice = { [weak self] key, accept in
            self?.server.send(["t": "call_cmd", "key": key, "cmd": accept ? "accept" : "decline"])
        }
        clipboard.onCopy = { [weak self] in self?.server.send(["t": "clip", "text": $0]) }
        nowPlaying.onChange = { [weak self] in self?.sendMacTrack(withArt: $0) }

        // Hang up before sleeping, so the phone knows at once instead of waiting for a timeout.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.server.disconnect() }

        // Quit in the usual way when told to by a signal too.
        signal(SIGTERM, SIG_IGN)
        quitSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        // From the run loop, because quitting waits for work on the main queue.
        quitSignal?.setEventHandler { RunLoop.main.perform { NSApp.terminate(nil) } }
        quitSignal?.resume()

        if pairing == nil { startPairing() } else { notifier.askPermission() }
    }

    /// macOS doesn't tell the phone when an app goes away. Without a goodbye, the phone would think it's still
    /// connected for minutes, and what it sent in that time would be lost.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard server.isConnected else { return .terminateNow }
        server.disconnect()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    // MARK: - Phone

    private func phoneConnected(_ hello: Message) {
        if let name = hello["name"] as? String, name != pairing?.phone, var pairing {
            pairing.phone = name
            try? pairing.save()
            self.pairing = pairing
        }
        clipboard.start()
        nowPlaying.start()
        sendMacTrack(withArt: true)
        refreshIcon()
    }

    private func phoneDisconnected() {
        clipboard.stop()
        nowPlaying.stop()
        callPanel.close()
        battery = nil
        phoneTrack = nil
        isRinging = false
        refreshIcon()
    }

    private func handle(_ message: Message) {
        func text(_ key: String) -> String { message[key] as? String ?? "" }
        func flag(_ key: String) -> Bool { message[key] as? Bool ?? false }
        func picture(_ key: String) -> Data? {
            let data = Data(base64Encoded: text(key))
            return data?.isEmpty == false ? data : nil
        }

        switch text("t") {
        case "battery":
            battery = (message["level"] as? Int ?? 0, flag("charging"))
            refreshIcon()
        case "notif" where (flag("canAnswer") || flag("canDecline")) && !flag("silent") && !notifier.isPaused:
            callPanel.show(PhoneCall(
                key: text("key"), app: text("app"), name: text("title"), detail: text("text"),
                icon: picture("icon").flatMap(NSImage.init(data:)), photo: picture("photo").flatMap(NSImage.init(data:)),
                canAnswer: flag("canAnswer"), canDecline: flag("canDecline")))
        case "call_failed":
            callPanel.failed(key: text("key"))
        case "notif":
            notifier.show(
                key: text("key"), app: text("app"), title: text("title"), body: text("text"),
                icon: picture("icon"), photo: picture("photo"), canReply: flag("canReply"), silent: flag("silent"))
        case "notif_gone":
            notifier.remove(key: text("key"))
            callPanel.hide(key: text("key"))
        case "clip":
            clipboard.write(text("text"))
        case "media":
            phoneTrack = text("title").isEmpty ? nil : PhoneTrack(
                title: text("title"), artist: text("artist"), playing: flag("playing"),
                art: picture("art").flatMap(NSImage.init(data:)))
            if let phoneTrack { player?.show(phoneTrack) }
        case "ringing":
            isRinging = flag("on")
        case "mac_cmd":
            if let problem = MacControls.perform(text("cmd")) { server.send(["t": "note", "text": problem]) }
        default: break // sent by a newer phone app
        }
    }

    private func sendMacTrack(withArt: Bool) {
        let track = nowPlaying.track
        var message: Message = [
            "t": "mac_media", "title": track.title, "artist": track.artist, "playing": track.playing,
            "duration": track.duration, "position": track.position,
        ]
        if withArt { message["art"] = nowPlaying.art }
        server.send(message)
    }

    // MARK: - Pairing

    @objc private func startPairing() {
        server.allowPairing = true
        pairPanel.onClose = { [weak self] in self?.server.allowPairing = false }
        pairPanel.showWaiting(macName: macName, address: "\(localAddress() ?? "?"):\(port)")
    }

    /// Whoever pairs a phone gets to send to this Mac and read its clipboard, so being at the keyboard isn't enough.
    private func askOwner(then done: @escaping (Bool) -> Void) {
        let context = LAContext()
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "pair with a phone") { allowed, _ in
            DispatchQueue.main.async {
                context.invalidate() // also keeps it alive until now
                done(allowed)
            }
        }
    }

    private func pairingEnded() {
        // Still allowed means the phone gave up, not the user, so wait for another try.
        if server.allowPairing {
            pairPanel.showWaiting(macName: macName, address: "\(localAddress() ?? "?"):\(port)")
        }
    }

    private func paired(_ key: Data, _ phone: String) {
        let new = Pairing(key: key, phone: phone)
        pairing = new
        do {
            try new.save()
            pairPanel.showDone(phone)
        } catch {
            pairPanel.showFailure("Paired, but the pairing could not be saved: \(error.localizedDescription)")
        }
        notifier.askPermission()
    }

    @objc private func unpair() {
        let alert = NSAlert()
        alert.messageText = "Forget \(pairing?.phone ?? "this phone")?"
        alert.informativeText = "You'll need to pair again to reconnect."
        alert.addButton(withTitle: "Forget").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Pairing.forget()
        pairing = nil
        server.key = nil
        server.disconnect()
        notifier.removeAll()
        refreshIcon()
    }

    // MARK: - Menu

    private func refreshIcon() {
        guard let button = statusItem.button else { return }
        let connected = server.isConnected
        let icon = HopMark.image(size: 20)
        icon.isTemplate = true
        icon.accessibilityDescription = "Hop"
        button.image = icon
        button.appearsDisabled = !connected
        button.title = connected ? battery.map { "\($0.level)%" } ?? "" : ""
        header?.show(name: pairing?.phone, connected: connected, battery: battery)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let connected = server.isConnected

        let header = HeaderView()
        header.show(name: pairing?.phone, connected: connected, battery: battery)
        menu.addItem(custom(header))
        self.header = header
        if let problem { menu.addItem(note(problem)) }

        player = nil
        if connected, let phoneTrack {
            let player = PlayerView { [weak self] in self?.server.send(["t": "media_cmd", "cmd": $0]) }
            player.show(phoneTrack)
            menu.addItem(custom(player))
            self.player = player
        }
        menu.addItem(.separator())

        if pairing == nil {
            menu.addItem(action("Pair Phone…", "plus", #selector(startPairing)))
        } else {
            menu.addItem(action(
                isRinging ? "Stop Ringing" : "Ring Phone", isRinging ? "bell.slash" : "bell.and.waves.left.and.right",
                #selector(toggleRing), enabled: connected))
            menu.addItem(action("Send Clipboard to Phone", "doc.on.clipboard", #selector(sendClipboard), enabled: connected))
            let pause = action("Pause Pop-Ups", "moon", #selector(togglePause))
            pause.state = notifier.isPaused ? .on : .off
            menu.addItem(pause)
            if clipboard.needsPermission || notifier.isBlocked { menu.addItem(.separator()) }
            if clipboard.needsPermission {
                menu.addItem(action("Turn On Automatic Clipboard…", "exclamationmark.circle", #selector(openClipboardSettings)))
            }
            if notifier.isBlocked {
                menu.addItem(action("Turn On Notifications…", "bell.badge", #selector(openNotificationSettings)))
            }
        }

        menu.addItem(.separator())
        let settings = action("Settings", "gearshape", nil)
        settings.submenu = settingsMenu()
        menu.addItem(settings)
        menu.addItem(NSMenuItem(title: "Quit Hop", action: #selector(NSApplication.terminate), keyEquivalent: "q"))
        notifier.refreshPermission()
    }

    /// Never seen, but without it ⌘V and the like don't work while typing a reply.
    private func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let menu = NSMenu()
        menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        return menu
    }

    private func settingsMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let login = action("Open at Login", nil, #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        if pairing != nil {
            menu.addItem(.separator())
            menu.addItem(action("Pair a Different Phone…", nil, #selector(startPairing)))
            menu.addItem(action("Forget This Phone…", nil, #selector(unpair)))
        }
        return menu
    }

    private func custom(_ view: NSView) -> NSMenuItem {
        let item = NSMenuItem()
        item.view = view
        return item
    }

    private func note(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func action(_ title: String, _ symbol: String?, _ selector: Selector?, enabled: Bool = true) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        if let symbol {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
        }
        return item
    }

    @objc private func toggleRing() {
        isRinging.toggle()
        server.send(["t": "ring", "on": isRinging])
    }

    @objc private func togglePause() { notifier.isPaused.toggle() }

    @objc private func sendClipboard() { clipboard.sendNow() }

    @objc private func openClipboardSettings() {
        // macOS lists an app here only after it has asked once.
        clipboard.sendNow()
        open("x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard")
    }

    @objc private func openNotificationSettings() {
        open("x-apple.systempreferences:com.apple.Notifications-Settings.extension")
    }

    private func open(_ link: String) {
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSApp.activate()
            NSAlert(error: error).runModal()
        }
    }
}
