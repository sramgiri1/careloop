import Foundation
import UserNotifications
import UIKit

@MainActor
enum PlannerActions {
    private static var generation = UUID()
    private static var pending = Set<String>()
    static let changed = Notification.Name("CareLoopPlannerChanged")

    static func register() {
        let actions = [("done", "Mark Complete"), ("snooze15", "Snooze 15 minutes"), ("snooze60", "Snooze 1 hour")]
            .map { UNNotificationAction(identifier: $0.0, title: $0.1, options: .authenticationRequired) }
        func category(_ id: String, _ buttons: [UNNotificationAction]) -> UNNotificationCategory {
            UNNotificationCategory(identifier: id, actions: buttons, intentIdentifiers: [], options: [])
        }
        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories([category("CARE_DUE", actions), category("CARE_TASK", [actions[0]]),
                                         category("CARE_VIEW", [])])
        center.getNotificationSettings { settings in
            if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
                DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
            }
        }
    }

    static func handle(_ response: UNNotificationResponse, completion: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        Task {
            defer { completion() }
            do {
                guard let user = info["userId"] as? String, let task = info["taskId"] as? String,
                      let circle = info["circleId"] as? String, let issued = info["issuedAt"] as? NSNumber,
                      (0...3600).contains(Date().timeIntervalSince1970 - issued.doubleValue / 1000)
                else { throw CocoaError(.userCancelled) }
                try await perform(response.actionIdentifier, circleID: circle, taskID: task, userID: user, fromPush: true)
            } catch {
                let notice = UNMutableNotificationContent()
                notice.title = "CareLoop"
                notice.body = "Update unconfirmed. Open CareLoop to check the task."
                try? await UNUserNotificationCenter.current().add(.init(identifier: UUID().uuidString, content: notice, trigger: nil))
            }
        }
    }

    static func perform(_ action: String, circleID: String, taskID: String, userID: String, fromPush: Bool = false) async throws {
        let api = APIClient.shared
        guard ["done", "snooze15", "snooze60"].contains(action),
              validID(circleID), validID(taskID), current(userID), pending.insert(taskID).inserted
        else { throw CocoaError(.userCancelled) }
        defer { pending.remove(taskID) }
        let user = try await api.fetchCurrentUser()
        guard user.id == userID, current(userID),
              let role = user.memberships?.first(where: { $0.circleId == circleID })?.role
        else { throw CocoaError(.userCancelled) }
        let tasks = try await api.fetchTasks(circleId: circleID)
        guard current(userID), let task = PlannerOrder.open(tasks).first(where: {
            $0.id == taskID && $0.circleId == circleID
        }) else { throw CocoaError(.userCancelled) }
        if fromPush {
            guard user.notificationPreview == "detailed", task.assigneeId == userID else {
                throw CocoaError(.userCancelled)
            }
        }
        if action == "done" {
            guard task.capabilities?.canMarkDone == true else { throw CocoaError(.userCancelled) }
            _ = try await api.updateTaskStatus(circleId: circleID, taskId: taskID, status: .done)
        } else {
            guard snoozable(task, userID, role) else { throw CocoaError(.userCancelled) }
            _ = try await api.snoozeReminder(circleId: circleID, taskId: taskID, minutes: action == "snooze15" ? 15 : 60)
        }
        guard current(userID) else { return }
        NotificationCenter.default.post(name: changed, object: circleID)
        await refresh(userID, circleID, role)
    }

    private static func snoozable(_ task: CareTask, _ user: String, _ role: MemberRole) -> Bool {
        TaskWorkflowPolicy.detailPresentation(for: task, currentUserId: user, role: role, selectedRecipient: nil)
            .permissions.canSnoozeReminder
    }

    nonisolated static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    private static func current(_ id: String) -> Bool {
        UserDefaults.standard.string(forKey: "careloop.userId") == id && APIClient.shared.hasAccessToken
    }

    static func clear() {
        generation = UUID()
        PlannerSnapshot.save(nil)
        UNUserNotificationCenter.current().setBadgeCount(0) { _ in }
    }

    private struct Visit: Decodable {
        let id, circleId, recipientId, title: String
        let startsAt: Date
    }

    static func refresh(_ user: String, _ circle: String, _ role: MemberRole, tasks: [CareTask]? = nil) async {
        func matches() -> Bool {
            current(user) && UserDefaults.standard.string(forKey: "careloop.circleId") == circle
        }
        guard matches(), validID(circle), UITestScenario.current == nil else { return }
        let request = UUID()
        generation = request
        do {
            let rows: [CareTask]
            if let tasks { rows = tasks }
            else { rows = try await APIClient.shared.fetchTasks(circleId: circle) }
            guard matches(), generation == request else { return }
            let open = PlannerOrder.open(rows.filter { $0.circleId == circle })
            let count = open.filter { $0.assigneeId == user && ($0.isOverdue || $0.dueAt.map(Calendar.current.isDateInToday) == true) }.count
            UNUserNotificationCenter.current().setBadgeCount(count) { _ in }
            var items = open.map { task in
                PlannerSnapshot.Item(id: task.id, title: task.title, receiver: task.recipient?.name,
                    due: task.dueAt, mine: task.assigneeId == user,
                    canComplete: task.capabilities?.canMarkDone == true,
                    canSnooze: snoozable(task, user, role), receiverID: task.recipientId,
                    unassigned: task.assigneeId == nil)
            }
            var visitsAvailable = false
            if role != .recipient,
               let visits: [Visit] = try? await APIClient.shared.get("/circles/\(circle)/appointments") {
                visitsAvailable = true
                items += visits.filter { $0.circleId == circle && $0.startsAt > Date() }
                    .sorted { $0.startsAt < $1.startsAt }.map { visit in
                        PlannerSnapshot.Item(id: visit.id, title: visit.title,
                            receiver: open.first { $0.recipientId == visit.recipientId }?.recipient?.name,
                            due: visit.startsAt, mine: false, canComplete: false, canSnooze: false,
                            appointment: true, receiverID: visit.recipientId)
                    }
            }
            guard matches(), generation == request else { return }
            PlannerSnapshot.save(PlannerSnapshot(userID: user, circleID: circle, items: items,
                detailed: UserDefaults.standard.bool(forKey: "widgets.details." + user),
                visitsAvailable: visitsAvailable))
        } catch {
            if generation == request { clear() }
        }
    }
}
