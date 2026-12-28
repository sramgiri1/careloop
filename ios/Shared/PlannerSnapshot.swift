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
        let unassigned: Bool?
        let canComplete: Bool
        let canSnooze: Bool
        let appointment: Bool
        let receiverID: String?

        init(id: String, title: String, receiver: String?, due: Date?, mine: Bool,
             canComplete: Bool, canSnooze: Bool, appointment: Bool = false, receiverID: String? = nil, unassigned: Bool? = nil) {
            self.id = id
            self.title = title
            self.receiver = receiver
            self.due = due
            self.mine = mine
            self.unassigned = unassigned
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
    let visitsAvailable: Bool?

    init(userID: String, circleID: String, items: [Item], detailed: Bool = false, updatedAt: Date = Date(),
         visitsAvailable: Bool? = nil) {
        self.userID = userID
        self.circleID = circleID
        self.detailed = detailed
        self.updatedAt = updatedAt
        self.visitsAvailable = visitsAvailable
        self.items = detailed ? items : items.map {
            Item(id: $0.id, title: "", receiver: nil, due: $0.due, mine: $0.mine,
                 canComplete: false, canSnooze: false, appointment: $0.appointment, unassigned: $0.unassigned)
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

// Work exclusively from the filtered rows so counts never leak other receivers.
enum WidgetSummary {
    struct Bucket: Identifiable, Equatable {
        let id: String
        let count: Int
    }

    static func inAgenda(_ item: PlannerSnapshot.Item, at now: Date, onlyMine: Bool,
                         visitsAvailable: Bool, calendar: Calendar = .current) -> Bool {
        guard let due = item.due else { return false }
        let today = calendar.isDate(due, inSameDayAs: now)
        if item.appointment { return visitsAvailable && !onlyMine && today && due > now }
        return (!onlyMine || item.mine) && (due < now || today)
    }

    static func dayParts(_ tasks: [PlannerSnapshot.Item], at now: Date,
                         calendar: Calendar = .current) -> [Bucket] {
        var counts = [0, 0, 0, 0]
        for item in tasks where !item.appointment {
            guard let due = item.due else { continue }
            if due < now { counts[0] += 1 }
            else if calendar.isDate(due, inSameDayAs: now) {
                let hour = calendar.component(.hour, from: due)
                counts[hour < 12 ? 1 : (hour < 17 ? 2 : 3)] += 1
            }
        }
        return zip(["Overdue", "Morning", "Afternoon", "Evening"], counts)
            .map { Bucket(id: $0.0, count: $0.1) }
    }

    static func workload(_ rows: [PlannerSnapshot.Item]) -> [Bucket] {
        let tasks = rows.filter { !$0.appointment }
        let mine = tasks.filter { $0.mine }.count
        let rest = tasks.filter { !$0.mine }
        // An older snapshot cannot distinguish unassigned tasks from other owners.
        if rest.contains(where: { $0.unassigned == nil }) {
            return [Bucket(id: "Assigned to me", count: mine), Bucket(id: "Other tasks", count: rest.count)]
        }
        let free = rest.filter { $0.unassigned == true }.count
        return [Bucket(id: "Assigned to me", count: mine),
                Bucket(id: "With others", count: rest.count - free),
                Bucket(id: "Unassigned", count: free)]
    }

    static func period(for due: Date?, at now: Date, calendar: Calendar = .current) -> String {
        guard let due else { return "Anytime" }
        if due < now { return "Overdue" }
        if calendar.isDate(due, inSameDayAs: now) { return "Today" }
        if let next = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(due, inSameDayAs: next) { return "Tomorrow" }
        if calendar.isDate(due, equalTo: now, toGranularity: .weekOfYear) { return "This week" }
        return "Later"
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
