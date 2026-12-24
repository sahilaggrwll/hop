import AppKit
import HopCore
import LocalAuthentication
import UserNotifications

/// Shows the phone's notifications as normal Mac ones, with a reply box where the app allows it.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onReply: (String, String) -> Void = { _, _ in }
    var onDismiss: (String) -> Void = { _ in }
    /// A one-time code the user has just unlocked.
    var onCode: (String) -> Void = { _ in }
    private(set) var isBlocked = false

    private let center = UNUserNotificationCenter.current()
    /// Codes waiting for Touch ID, by notification. Only ever in memory.
    private var locked: [String: Locked] = [:]

    private struct Locked { let code: String, text: String, who: String, icon: Data? }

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
                code: found.code, text: body, who: OneTimeCode(in: title) == nil ? content.title : app, icon: icon)
            content.body = OneTimeCode(in: body)?.hidden ?? body
            content.title = OneTimeCode(in: title)?.hidden ?? content.title
            content.categoryIdentifier = "code"
        }
        content.threadIdentifier = app
        content.sound = silent ? nil : .default
        content.interruptionLevel = silent ? .passive : .active
        dress(content, icon: icon, photo: photo)
        // Reusing the phone's key means an updated notification replaces the old one.
        center.add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
    }

    func remove(key: String) {
        locked[key] = nil
        center.removeDeliveredNotifications(withIdentifiers: [key])
    }

    func removeAll() {
        locked = [:]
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
                    content.interruptionLevel = .passive
                }
                self.dress(content, icon: item.icon, photo: nil)
                self.center.add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
            }
        }
    }

    /// Puts the phone app's icon on the left and the sender's photo on the right.
    private func dress(_ content: UNMutableNotificationContent, icon: Data?, photo: Data?) {
        let hasIcon = icon.map { NotificationIcon.set($0, on: content) } ?? false
        // Where macOS won't change the icon on the left, the app's icon goes on the right instead.
        if let picture = photo ?? (hasIcon ? nil : icon), let attachment = attachment(picture) {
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
                self.onDismiss(key)
            }
            done()
        }
    }
}

/// Replaces Hop's icon on a notification with another one.
///
/// macOS has no public way to do this without Apple's approval, so it uses the private one. Every step is
/// checked first, and if any is missing the notification simply keeps Hop's icon.
private enum NotificationIcon {
    static func set(_ png: Data, on content: UNMutableNotificationContent) -> Bool {
        let setIcon = NSSelectorFromString("setIcon:"), withData = NSSelectorFromString("iconWithData:")
        guard content.responds(to: setIcon),
              let type = NSClassFromString("UNNotificationIcon") as AnyObject?, type.responds(to: withData),
              let data = systemFormat(png),
              let icon = type.perform(withData, with: data)?.takeUnretainedValue() else { return false }
        content.perform(setIcon, with: icon)
        return true
    }

    /// Notification Centre reads icons only in the system's own format, not as PNG.
    private static func systemFormat(_ png: Data) -> NSData? {
        dlopen("/System/Library/PrivateFrameworks/IconFoundation.framework/IconFoundation", RTLD_NOW)
        let make = NSSelectorFromString("initWithCGImage:scale:"), bitmapData = NSSelectorFromString("bitmapData")
        guard let image = padded(png), let type = NSClassFromString("IFImage"),
              type.instancesRespond(to: make), type.instancesRespond(to: bitmapData),
              let method = class_getMethodImplementation(type, make),
              let blank = (type as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() else { return nil }
        typealias Make = @convention(c) (AnyObject, Selector, CGImage, CGFloat) -> Unmanaged<AnyObject>?
        let made = unsafeBitCast(method, to: Make.self)(blank, make, image, 2)?.takeRetainedValue()
        return made?.perform(bitmapData)?.takeUnretainedValue() as? NSData
    }

    /// Android icons fill their square. Mac icons leave a margin, so add one to match.
    private static func padded(_ png: Data) -> CGImage? {
        guard let icon = NSImage(data: png) else { return nil }
        let size = NSSize(width: 128, height: 128)
        let image = NSImage(size: size, flipped: false) { rect in
            icon.draw(in: rect.insetBy(dx: rect.width * 0.08, dy: rect.height * 0.08))
            return true
        }
        var rect = NSRect(origin: .zero, size: size)
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 128, pixelsHigh: 128, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: rect)
        return bitmap.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
