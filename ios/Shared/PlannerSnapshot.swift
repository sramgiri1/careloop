import AppIntents
import Foundation
import WidgetKit

/// One scoped projection, never a second task store. No token or private call data crosses processes.
struct PlannerSnapshot: Codable {
    struct Item: Codable, Identifiable {
        let id: String
        let title: String
        let receiver: String?
        let due: Date?
        let mine: Bool
        let canComplete: Bool
        let canSnooze: Bool
        let appointment: Bool
        let receiverID: String?

        init(id: String, title: String, receiver: String?, due: Date?, mine: Bool,
             canComplete: Bool, canSnooze: Bool, appointment: Bool = false, receiverID: String? = nil) {
            self.id = id
            self.title = title
            self.receiver = receiver
            self.due = due
            self.mine = mine
            self.canComplete = canComplete
            self.canSnooze = canSnooze
            self.appointment = appointment
            self.receiverID = receiverID
        }
    }

    let userID: String
    let circleID: String
    let items: [Item]
    let detailed: Bool
    let updatedAt: Date

    init(userID: String, circleID: String, items: [Item], detailed: Bool = false, updatedAt: Date = Date()) {
        self.userID = userID
        self.circleID = circleID
        self.detailed = detailed
        self.updatedAt = updatedAt
        self.items = detailed ? items : items.map {
            Item(id: $0.id, title: "", receiver: nil, due: $0.due, mine: $0.mine,
                 canComplete: false, canSnooze: false, appointment: $0.appointment)
        }
    }

    var expiresAt: Date { updatedAt.addingTimeInterval(3600) }

    func isCurrent(at now: Date) -> Bool {
        updatedAt <= now && now < expiresAt
    }

    private static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.careloop.ios")?
            .appendingPathComponent("planner-v1.json")
    }

    static func save(_ snapshot: PlannerSnapshot?) {
        guard var url else { return }
        defer { WidgetCenter.shared.reloadAllTimelines() }
        do {
            if let snapshot {
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: url, options: [.atomic, .completeFileProtection])
                var options = URLResourceValues()
                options.isExcludedFromBackup = true
                try url.setResourceValues(options)
            } else {
                try FileManager.default.removeItem(at: url)
            }
        } catch {
            // A failed refresh must not leave a previous account's information on screen.
            try? FileManager.default.removeItem(at: url)
        }
    }

    static func load() -> PlannerSnapshot? {
        guard let url, let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(PlannerSnapshot.self, from: data),
              snapshot.isCurrent(at: Date()) else { return nil }
        return snapshot
    }
}

@available(iOS 17.0, *)
struct PlannerTaskAction: LiveActivityIntent {
    static var title: LocalizedStringResource = "Update CareLoop task"
    static var isDiscoverable: Bool { false }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(title: "Action") var action: String
    @Parameter(title: "Circle") var circleID: String
    @Parameter(title: "Task") var taskID: String
    @Parameter(title: "Account") var userID: String
    @Parameter(title: "Snapshot") var revision: Double

    init() {}

    init(_ action: String, snapshot: PlannerSnapshot, item: PlannerSnapshot.Item) {
        self.action = action
        circleID = snapshot.circleID
        taskID = item.id
        userID = snapshot.userID
        revision = snapshot.updatedAt.timeIntervalSince1970
    }

    #if WIDGET_EXTENSION
    private func unavailableInExtension() throws { throw CocoaError(.userCancelled) }
    #endif

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let current = PlannerSnapshot.load(), current.detailed,
              current.circleID == circleID, current.userID == userID,
              current.updatedAt.timeIntervalSince1970 == revision,
              let task = current.items.first(where: { !$0.appointment && $0.id == taskID }),
              (action == "done" && task.canComplete) || (action == "snooze15" && task.canSnooze)
        else {
            WidgetCenter.shared.reloadAllTimelines()
            throw CocoaError(.userCancelled)
        }
        // LiveActivityIntent runs in the containing app. The extension has no keychain access.
        #if WIDGET_EXTENSION
        try unavailableInExtension()
        #else
        try await PlannerActions.perform(action, circleID: circleID, taskID: taskID, userID: userID)
        #endif
        return .result()
    }
}
