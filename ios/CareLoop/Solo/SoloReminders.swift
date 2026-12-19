import Foundation
import UserNotifications

struct SoloReminderReport {
    var scheduled: Set<UUID> = []
    var inAppOnly: Set<UUID> = []
    var authorized = false
}

actor SoloReminders {
    static let shared = SoloReminders()
    private static let prefix = "careloop.solo."
    private let center = UNUserNotificationCenter.current()
    private var pending: Task<SoloReminderReport, Never>?

    func requestPermission() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound])
    }

    func reconcile(_ items: [SoloItem]) async -> SoloReminderReport {
        let previous = pending
        let task = Task {
            _ = await previous?.value
            return await self.apply(items)
        }
        pending = task
        return await task.value
    }

    static func plan(_ items: [SoloItem], now: Date, authorized: Bool) -> [(UUID, Date)] {
        guard authorized else { return [] }
        let candidates: [(UUID, Date)] = items.compactMap { item in
            guard item.status != .completed, !item.unscheduled, let date = item.reminder?.fireDate(for: item), date > now else { return nil }
            return (item.id, date)
        }.sorted { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.0.uuidString < rhs.0.uuidString : lhs.1 < rhs.1
        }
        return Array(candidates.prefix(48))
    }

    private func apply(_ items: [SoloItem]) async -> SoloReminderReport {
        let now = Date()
        let settings = await center.notificationSettings()
        let requests = await center.pendingNotificationRequests()
        var report = SoloReminderReport()
        report.authorized = [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus)
        let active = items.filter { $0.reminder != nil && $0.status != .completed }
        report.inAppOnly = Set(active.map(\.id))
        let chosen = Self.plan(items, now: now, authorized: report.authorized)
        let wanted = Set(chosen.map { Self.prefix + $0.0.uuidString })
        let obsolete = requests.map(\.identifier).filter { $0.hasPrefix(Self.prefix) && !wanted.contains($0) }
        center.removePendingNotificationRequests(withIdentifiers: obsolete)
        for (id, date) in chosen {
            let identifier = Self.prefix + id.uuidString
            let previous = requests.first { $0.identifier == identifier }
            if (previous?.content.userInfo["fire"] as? Double) != date.timeIntervalSince1970 {
                let content = UNMutableNotificationContent()
                content.title = "CareLoop reminder"
                content.body = "Open CareLoop to review your plans."
                content.sound = .default
                content.userInfo = ["fire": date.timeIntervalSince1970]
                var parts = SoloSchedule.utc.dateComponents([.year,.month,.day,.hour,.minute,.second], from: date)
                parts.timeZone = SoloSchedule.utc.timeZone
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                do {
                    try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
                } catch {
                    center.removePendingNotificationRequests(withIdentifiers: [identifier])
                    continue
                }
            }
            report.scheduled.insert(id)
            report.inAppOnly.remove(id)
        }
        return report
    }
}
