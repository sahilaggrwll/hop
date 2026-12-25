import AppKit
import HopCore
import LocalAuthentication
import UserNotifications

/// Shows the phone's notifications as Hop's own pop-ups, and lists them quietly in Notification Centre.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onReply: (String, String) -> Void = { _, _ in }
    var onDismiss: (String) -> Void = { _ in }
    /// A one-time code the user has just unlocked.
    var onCode: (String) -> Void = { _ in }
    private(set) var isBlocked = false
    /// While paused, everything goes to Notification Centre without a pop-up or a sound.
    var isPaused = UserDefaults.standard.bool(forKey: "paused") {
        didSet {
            UserDefaults.standard.set(isPaused, forKey: "paused")
            if isPaused { popUps.closeAll() }
        }
    }

    private let popUps = PopUps()

    private let center = UNUserNotificationCenter.current()
    /// Codes waiting for Touch ID, by notification. Only ever in memory.
    private var locked: [String: Locked] = [:]

    private struct Locked { let code: String, text: String, who: String, app: String, icon: Data? }

    override init() {
        super.init()
        center.delegate = self
        let reply = UNTextInputNotificationAction(
            identifier: "reply", title: "Reply", options: [],
            textInputButtonTitle: "Send", textInputPlaceholder: "Message")
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: "message", actions: [reply], intentIdentifiers: [], options: .customDismissAction),
            UNNotificationCategory(
                identifier: "plain", actions: [], intentIdentifiers: [], options: .customDismissAction),
            UNNotificationCategory(
                identifier: "code", actions: [UNNotificationAction(identifier: "unlock", title: "Copy Code")],
                intentIdentifiers: [], options: .customDismissAction),
        ])
        popUps.onCopyCode = { [weak self] in self?.unlock($0) }
        popUps.onReply = { [weak self] key, text in
            self?.center.removeDeliveredNotifications(withIdentifiers: [key])
            self?.onReply(key, text)
        }
        popUps.onDismiss = { [weak self] key in
            self?.locked[key] = nil
            self?.center.removeDeliveredNotifications(withIdentifiers: [key])
            self?.onDismiss(key)
        }
    }

    func askPermission() {
        center.requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in self?.refreshPermission() }
    }

    func refreshPermission() {
        center.getNotificationSettings { settings in
            DispatchQueue.main.async { self.isBlocked = settings.authorizationStatus == .denied }
        }
    }

    func show(
        key: String, app: String, title: String, body: String, icon: Data?, photo: Data?, canReply: Bool, silent: Bool
    ) {
        let content = UNMutableNotificationContent()
        content.title = title.isEmpty ? app : title
        content.subtitle = title.isEmpty || title == app ? "" : app
        content.body = body
        content.categoryIdentifier = canReply ? "message" : "plain"
        locked[key] = nil
        if let found = OneTimeCode(in: body) ?? OneTimeCode(in: title) {
            locked[key] = Locked(
                code: found.code, text: body, who: OneTimeCode(in: title) == nil ? content.title : app, app: app,
                icon: icon)
            content.body = OneTimeCode(in: body)?.hidden ?? body
            content.title = OneTimeCode(in: title)?.hidden ?? content.title
            content.categoryIdentifier = "code"
        }
        content.threadIdentifier = app
        if !silent, !isPaused, !isLocked { NSSound(named: "Pop")?.play() }
        deliver(content, key: key, app: app, icon: icon, photo: photo, silent: silent)
    }

    /// Hop's pop-ups can't be seen on the lock screen, so there macOS shows the notification itself.
    private var isLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private func deliver(
        _ content: UNMutableNotificationContent, key: String, app: String, icon: Data?, photo: Data?, silent: Bool
    ) {
        let action: PopUp.Action? = switch content.categoryIdentifier {
        case "message": .reply
        case "code": .copyCode
        default: nil
        }
        if !isPaused, !isLocked, !silent || popUps.isShowing(key) {
            popUps.show(PopUp(
                key: key, app: app, title: content.title, body: content.body,
                icon: icon.flatMap(NSImage.init(data:)), photo: photo.flatMap(NSImage.init(data:)), action: action))
        }
        let loud = isLocked && !isPaused && !silent
        content.sound = loud ? .default : nil
        content.interruptionLevel = loud ? .active : .passive
        dress(content, icon: icon, photo: photo)
        // Reusing the phone's key means an updated notification replaces the old one.
        center.add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
    }

    func remove(key: String) {
        locked[key] = nil
        popUps.close(key: key)
        center.removeDeliveredNotifications(withIdentifiers: [key])
    }

    func removeAll() {
        locked = [:]
        popUps.closeAll()
        center.removeAllDeliveredNotifications()
    }

    /// Asks for Touch ID, then shows the code and hands it over to be copied.
    private func unlock(_ key: String) {
        guard let item = locked[key] else { return }
        let context = LAContext()
        // The Mac's password is the way in only where Touch ID can't be used, such as with the lid closed.
        let touchID = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        if touchID { context.localizedFallbackTitle = "" }
        context.evaluatePolicy(
            touchID ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication,
            localizedReason: "copy the code from \(item.who)"
        ) { allowed, _ in
            DispatchQueue.main.async {
                let content = UNMutableNotificationContent()
                content.title = item.who
                if allowed {
                    self.locked[key] = nil
                    self.onCode(item.code)
                    content.subtitle = "Code copied"
                    content.body = item.text
                    content.categoryIdentifier = "plain"
                } else {
                    // Clicking removed the notification, so put it back for another try.
                    guard self.locked[key] != nil else { return }
                    content.body = OneTimeCode(in: item.text)?.hidden ?? "One-time code"
                    content.categoryIdentifier = "code"
                }
                self.deliver(
                    content, key: key, app: allowed ? "Code copied" : item.app, icon: item.icon, photo: nil,
                    silent: !allowed)
            }
        }
    }

    /// In Notification Centre macOS always shows Hop's own icon on the left, so the phone app's icon goes on the right.
    private func dress(_ content: UNMutableNotificationContent, icon: Data?, photo: Data?) {
        if let picture = NotificationPicture.make(icon: icon, photo: photo), let attachment = attachment(picture) {
            content.attachments = [attachment]
        }
    }

    /// macOS takes the file away when the notification is added, so there is nothing to clean up.
    private func attachment(_ png: Data) -> UNNotificationAttachment? {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".png")
        guard (try? png.write(to: file)) != nil else { return nil }
        return try? UNNotificationAttachment(identifier: "icon", url: file)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        done(notification.request.content.interruptionLevel == .passive ? [.list] : [.banner, .list, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler done: @escaping () -> Void
    ) {
        let key = response.notification.request.identifier
        DispatchQueue.main.async {
            if let reply = response as? UNTextInputNotificationResponse {
                if !reply.userText.isEmpty { self.onReply(key, reply.userText) }
            } else if self.locked[key] != nil, response.actionIdentifier != UNNotificationDismissActionIdentifier {
                self.unlock(key)
            } else {
                self.locked[key] = nil
                self.popUps.close(key: key)
                self.onDismiss(key)
            }
            done()
        }
    }
}

/// The app's icon, or the sender's photo with the app's icon in its corner.
enum NotificationPicture {
    static func make(icon: Data?, photo: Data?) -> Data? {
        guard let icon = icon.flatMap(NSImage.init(data:)) else { return photo }
        let side = 192
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high

        let full = NSRect(x: 0, y: 0, width: side, height: side)
        guard let photo = photo.flatMap(NSImage.init(data:)) else {
            draw(icon, in: full, NSBezierPath(roundedRect: full, xRadius: 44, yRadius: 44))
            return bitmap.representation(using: .png, properties: [:])
        }
        let face = NSRect(x: 0, y: 28, width: 164, height: 164), badge = NSRect(x: 92, y: 0, width: 100, height: 100)
        draw(photo, in: face, NSBezierPath(ovalIn: face))
        context.compositingOperation = .clear // a gap around the icon
        NSBezierPath(roundedRect: badge.insetBy(dx: -8, dy: -8), xRadius: 31, yRadius: 31).fill()
        context.compositingOperation = .sourceOver
        draw(icon, in: badge, NSBezierPath(roundedRect: badge, xRadius: 24, yRadius: 24))
        return bitmap.representation(using: .png, properties: [:])
    }

    private static func draw(_ image: NSImage, in rect: NSRect, _ shape: NSBezierPath) {
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        image.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
    }
}
