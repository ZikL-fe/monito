import Foundation
import UserNotifications

public actor NotificationService {
    public static let shared = NotificationService()

    public func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            return try await center.requestAuthorization(options: [.alert, .badge, .sound])
        } catch {
            return false
        }
    }

    public func scheduleExpiryNotifications(for nodes: [ServerNode], daysBefore: Int) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let expiryIDs = pending.map(\.identifier).filter { $0.hasPrefix("servermonito.expiry.") }
        center.removePendingNotificationRequests(withIdentifiers: expiryIDs)

        for node in nodes {
            guard let expiry = node.billing.nextEffectiveExpiry() else { continue }
            guard let triggerDate = Calendar.current.date(byAdding: .day, value: -max(1, daysBefore), to: expiry),
                  triggerDate > Date() else { continue }

            let content = UNMutableNotificationContent()
            content.title = "服务器即将到期提醒"
            content.body = "\(node.name)（\(node.panelName)）将在 \(daysBefore) 天内到期，请及时检查续费状态。"
            content.sound = .default

            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: triggerDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let req = UNNotificationRequest(identifier: "servermonito.expiry.\(node.id)", content: content, trigger: trigger)
            try? await center.add(req)
        }
    }

    public func sendLocalNotification(title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.5, repeats: false)
        let req = UNNotificationRequest(identifier: "servermonito.inbox.\(UUID().uuidString)", content: content, trigger: trigger)
        try? await UNUserNotificationCenter.current().add(req)
    }
}
