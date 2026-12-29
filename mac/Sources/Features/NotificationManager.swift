import AppKit
import Foundation
import UserNotifications

@MainActor
@Observable
public final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    public var items: [NotificationPostPayload] = []
    public var selected: NotificationPostPayload?
    public var mirrorToMacOS: Bool = true
    public var authorizationStatus: UNAuthorizationStatus = .notDetermined
    public var lastDeliveryError: String?

    public var onOpenBanner: ((NotificationPostPayload) -> Void)?
    public var onDismissOnPhone: ((String) -> Void)?
    public var onReplyOnPhone: ((String, String) -> Void)?

    private let replyActionId = "LMD_REPLY_ACTION"
    private let dismissActionId = "LMD_DISMISS_ACTION"
    private let categoryId = "LMD_PHONE_NOTIFICATION"

    public override init() {
        super.init()
    }

    public func configure() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let reply = UNTextInputNotificationAction(
            identifier: replyActionId,
            title: "Reply",
            options: [],
            textInputButtonTitle: "Send",
            textInputPlaceholder: "Reply on phone…"
        )
        let dismiss = UNNotificationAction(
            identifier: dismissActionId,
            title: "Dismiss",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: categoryId,
            actions: [reply, dismiss],
            intentIdentifiers: []
        )
        center.setNotificationCategories([category])
        Task {
            await requestAndRefreshStatus()
        }
    }

    public func requestAndRefreshStatus() async {
        let center = UNUserNotificationCenter.current()
        let current = await center.notificationSettings().authorizationStatus
        if current == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        await refreshAuthorizationStatus()
    }

    public func refreshAuthorizationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    public func openSystemNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    public func sendTestBanner() {
        postLocalNotice(title: "Notifications are working", body: "Test banner from your Mac.")
    }

    public func postLocalNotice(title: String, body: String) {
        let sample = NotificationPostPayload(
            key: "lmd-local-\(UUID().uuidString)",
            packageName: Bundle.main.bundleIdentifier ?? "com.kenny.linkmydroid.mac",
            appName: "LinkMyDroid",
            title: title,
            text: body,
            ts: Int64(Date().timeIntervalSince1970 * 1000),
            canReply: false
        )
        postSystemBanner(sample)
    }

    public func handlePost(_ post: NotificationPostPayload) {
        items.removeAll { $0.key == post.key }
        items.insert(post, at: 0)
        if selected?.key == post.key { selected = post }
        if items.count > 100 {
            items.removeLast(items.count - 100)
        }
        guard mirrorToMacOS else { return }
        postSystemBanner(post)
    }

    private func postSystemBanner(_ post: NotificationPostPayload) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let content = UNMutableNotificationContent()
        content.title = post.appName.isEmpty ? "Phone Notification" : post.appName
        if !post.distinctTitle.isEmpty {
            content.subtitle = post.distinctTitle
        }
        content.body = post.text.isEmpty ? post.title : post.text
        content.sound = .default
        if let b64 = post.appIconB64, let png = Data(base64Encoded: b64) {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lmd-notif-icons", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let fileURL = dir.appendingPathComponent("\(UUID().uuidString).png")
            if (try? png.write(to: fileURL)) != nil,
               let attachment = try? UNNotificationAttachment(
                identifier: UUID().uuidString,
                url: fileURL,
                options: [UNNotificationAttachmentOptionsTypeHintKey: "public.png"]
               ) {
                content.attachments = [attachment]
            }
        }
        if post.canReply {
            content.categoryIdentifier = categoryId
        }
        content.userInfo = ["key": post.key]

        let req = UNNotificationRequest(identifier: post.key, content: content, trigger: nil)
        Task {
            let status = await center.notificationSettings().authorizationStatus
            authorizationStatus = status
            if status == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
                await refreshAuthorizationStatus()
            }
            do {
                try await center.add(req)
                lastDeliveryError = nil
            } catch {
                lastDeliveryError = error.localizedDescription
            }
        }
    }

    public func removeBanners() {
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    public func handleRemove(_ remove: NotificationRemovePayload) {
        items.removeAll { $0.key == remove.key }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [remove.key])
    }

    public func dismiss(_ key: String) {
        items.removeAll { $0.key == key }
        if selected?.key == key { selected = nil }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [key])
        onDismissOnPhone?(key)
    }

    public func reply(_ key: String, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onReplyOnPhone?(key, trimmed)
    }

    /// Critical: without willPresent, macOS silently suppresses all banners while LinkMyDroid is frontmost.
    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let key = (response.notification.request.content.userInfo["key"] as? String) ?? response.notification.request.identifier
        let actionId = response.actionIdentifier
        let replyText = (response as? UNTextInputNotificationResponse)?.userText
        // Local notices and cleared notifications are not in `items`, so rebuild those from the banner itself.
        let content = response.notification.request.content
        let fromBanner = NotificationPostPayload(
            key: key,
            packageName: "",
            appName: content.title,
            title: content.subtitle,
            text: content.body,
            ts: Int64(response.notification.date.timeIntervalSince1970 * 1000),
            canReply: false
        )
        Task { @MainActor [weak self] in
            if actionId == self?.replyActionId, let replyText {
                self?.reply(key, text: replyText)
            } else if actionId == self?.dismissActionId {
                self?.dismiss(key)
            } else if actionId == UNNotificationDefaultActionIdentifier {
                self?.onOpenBanner?(self?.items.first { $0.key == key } ?? fromBanner)
            }
        }
        completionHandler()
    }
}
