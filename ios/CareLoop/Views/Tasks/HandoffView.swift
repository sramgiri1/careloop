import SwiftUI

private struct HandoffState: Decodable {
    struct Helper: Decodable, Identifiable {
        let id: String
        let name: String
    }
    let ownerId: String
    let uncovered: Bool
    let actions: [String]
    let candidates: [Helper]
    let pendingID: String?
    let expiresAt: Date?
    let version: String
}

private struct HandoffAlert: Decodable {
    let taskId: String
    let kind: String
    var label: String {
        switch kind {
        case "request": return "Help requested from you"
        case "pending": return "Waiting for a response"
        case "accepted": return "Help confirmed"
        case "uncovered": return "Needs coverage"
        default: return "Review coverage"
        }
    }
}

struct HandoffInbox: View {
    let tasks: [CareTask]
    let onChange: () -> Void
    @EnvironmentObject private var appState: AppState
    @Environment(\.scenePhase) private var phase
    @State private var alerts: [HandoffAlert]?
    @State private var failed = false
    @State private var request = UUID()

    var body: some View {
        List {
            if failed {
                Text("Requests unavailable. Check your access and connection.")
                Button("Retry") { Task { await reload() } }
            } else if let alerts {
                if alerts.isEmpty { Text("No requests for these tasks.") }
                ForEach(alerts, id: \.taskId) { alert in
                    if let task = tasks.first(where: { $0.id == alert.taskId && $0.circleId == appState.activeCircle?.id }) {
                        NavigationLink {
                            HandoffView(task: task, onChange: onChange)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(alert.label).font(.headline)
                                Text(task.title)
                                if let name = task.recipient?.name {
                                    Text(name).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
            } else { ProgressView("Checking requests") }
        }
        .navigationTitle("Help requests")
        .task(id: appState.activeCircle?.id) { await reload() }
        .refreshable { await reload() }
        .onChange(of: phase) { if $0 == .active { Task { await reload() } } }
    }

    @MainActor private func reload() async {
        let token = UUID()
        request = token
        failed = false
        alerts = nil
        guard let circle = appState.activeCircle?.id, let user = appState.currentUser?.id,
              appState.userRole != .recipient else { failed = true; return }
        do {
            let response: [HandoffAlert] = try await APIClient.shared.get("/circles/\(circle)/handoff-alerts")
            guard request == token, appState.activeCircle?.id == circle, appState.currentUser?.id == user else { return }
            let visible = Set(tasks.filter { $0.circleId == circle }.map(\.id))
            alerts = response.filter { visible.contains($0.taskId) }
        } catch {
            if request == token { failed = true }
        }
    }
}

struct HandoffView: View {
    let task: CareTask
    let onChange: () -> Void
    @EnvironmentObject private var appState: AppState
    @Environment(\.scenePhase) private var phase
    @State private var state: HandoffState?
    @State private var freshTask: CareTask?
    @State private var helperID = ""
    @State private var expiry = Date().addingTimeInterval(3600)
    @State private var busy = false
    @State private var failure: String?
    @State private var receipt: String?
    @State private var confirmation: String?
    @State private var request = UUID()
    @State private var actor: String?

    private var path: String { "/circles/\(task.circleId)/tasks/\(task.id)/handoff" }

    var body: some View {
        Form {
            if let failure {
                Text(failure)
                Button("Refresh status") { Task { await load() } }
            } else if let state, let freshTask, actor == appState.currentUser?.id,
                      appState.activeCircle?.id == task.circleId {
                if let receipt {
                    HStack {
                        Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                        Text(receipt).font(.headline)
                    }
                }
                details(freshTask, state)
                if state.actions.contains("offer") { offer(state) }
                responses(state)
            } else {
                ProgressView("Checking coverage")
            }
            if busy { ProgressView("Waiting for confirmation") }
        }
        .disabled(busy)
        .navigationTitle("Task coverage")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: appState.activeCircle?.id) { await load() }
        .refreshable { await load() }
        .onChange(of: phase) { if $0 == .active { Task { await load() } } }
        .confirmationDialog("Confirm change", isPresented: Binding(
            get: { confirmation != nil },
            set: { if !$0 { confirmation = nil } }
        ), titleVisibility: .visible, presenting: confirmation) { action in
            Button(actionLabel(action)) { Task { await send(action) } }
            Button("Keep as is", role: .cancel) {}
        } message: { action in
            Text(explanation(action))
        }
    }

    @ViewBuilder private func details(_ item: CareTask, _ status: HandoffState) -> some View {
        Section("This task only") {
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(.title3.weight(.semibold))
                if let name = item.recipient?.name { Label("For " + name, systemImage: "person") }
                if let due = item.dueAt { Label("Due \(local(due))", systemImage: "clock").font(.subheadline) }
            }
            .fixedSize(horizontal: false, vertical: true)
            // A confirmed acceptance can change the owner before the task list refreshes.
            if status.ownerId == actor {
                Text("Assigned to You").font(.headline)
            } else if item.assigneeId == status.ownerId, let name = item.assignee?.name {
                Text("Assigned to \(name)").font(.headline)
            } else {
                Text("Refresh the task to check the assignee.")
            }
            if status.uncovered {
                Label("Needs coverage. Assignment does not confirm help.", systemImage: "exclamationmark.triangle")
            }
            if status.actions.isEmpty && status.pendingID == nil {
                Text("No coverage actions available.").foregroundStyle(.secondary)
            }
        }
        if status.pendingID != nil, let expires = status.expiresAt {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(status.actions.contains("accept") ? "You’ve been asked to help." : "A response is pending.")
                        .font(.headline)
                    Text("Expires \(local(expires))").font(.subheadline)
                }
            } header: {
                Label("Pending request", systemImage: "hourglass")
            } footer: {
                Text("The assignment stays in place until acceptance.")
            }
        }
    }

    private func offer(_ status: HandoffState) -> some View {
        Section("Request help") {
            Picker("Helper", selection: $helperID) {
                Text("Choose a helper").tag("")
                ForEach(status.candidates) { person in
                    Text(person.name).tag(person.id)
                }
            }
            DatePicker("Expires", selection: $expiry, in: Date()...Date().addingTimeInterval(86400))
            Text(local(expiry)).font(.footnote)
            Text("Only helpers who can already see this task are eligible. A request does not transfer responsibility.")
            Button("Review request") { confirmation = "offer" }
                .disabled(helperID.isEmpty || expiry <= Date())
        }
    }

    @ViewBuilder private func responses(_ status: HandoffState) -> some View {
        let actions = status.actions.filter { ["accept", "decline", "cancel", "release", "cover"].contains($0) }
        if !actions.isEmpty {
            Section("Actions") {
                ForEach(actions, id: \.self) { action in
                    Button(actionLabel(action)) { confirmation = action }
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private func local(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened) + " · " + TimeZone.current.identifier
    }

    private func actionLabel(_ action: String) -> String {
        switch action {
        case "offer": return "Send request"
        case "accept": return "Accept responsibility"
        case "decline": return "Decline privately"
        case "cancel": return "Withdraw request"
        case "release": return "I can’t cover this task"
        default: return "I can cover this task"
        }
    }

    private func explanation(_ action: String) -> String {
        switch action {
        case "offer":
            let name = state?.candidates.first { $0.id == helperID }?.name ?? "this helper"
            return "Ask \(name) to take “\(freshTask?.title ?? "this task")”? The request expires \(local(expiry))."
        case "accept": return "You will become the assignee for this task."
        case "decline": return "The request will close without a public activity entry. The assignee will stay the same."
        case "cancel": return "The request will close. The assignee will stay the same."
        case "release": return "Organizers will see a gap in coverage. You remain the assigned contact. Any pending request will close."
        default: return "You confirm coverage. Any pending request will close."
        }
    }

    @MainActor private func load() async {
        guard !busy else { return }
        let token = UUID()
        request = token
        state = nil
        freshTask = nil
        receipt = nil
        helperID = ""
        confirmation = nil
        failure = nil
        guard let user = appState.currentUser?.id, task.circleId == appState.activeCircle?.id,
              appState.userRole != .recipient else { failure = "Access unavailable."; return }
        do {
            // Bind the displayed task to a server version. A later edit invalidates the command.
            let status: HandoffState = try await APIClient.shared.get(path)
            let rows = try await APIClient.shared.fetchTasks(circleId: task.circleId)
            guard token == request, user == appState.currentUser?.id, task.circleId == appState.activeCircle?.id else { return }
            guard let latest = rows.first(where: { $0.id == task.id && $0.circleId == task.circleId }),
                  latest.assigneeId == status.ownerId, latest.recipientId == task.recipientId else {
                failure = "Task changed. Return to the board and refresh."
                return
            }
            actor = user
            freshTask = latest
            state = status
            expiry = Date().addingTimeInterval(3600)
        } catch {
            if token == request { failure = "Coverage unavailable. Check your connection and task access." }
        }
    }

    @MainActor private func send(_ action: String) async {
        guard !busy, let state, state.actions.contains(action),
              let actor, actor == appState.currentUser?.id,
              appState.activeCircle?.id == task.circleId else { return }
        var body = ["version": state.version, "action": action]
        if let id = state.pendingID { body["pendingID"] = id }
        if action == "offer" {
            guard state.candidates.contains(where: { $0.id == helperID }), expiry > Date() else {
                failure = "Not sent. Check the helper and expiry."
                return
            }
            body["helperId"] = helperID
            body["expiresAt"] = ISO8601DateFormatter().string(from: expiry)
        }
        busy = true
        receipt = nil
        defer { busy = false }
        do {
            let updated: HandoffState = try await APIClient.shared.post(path, body: body)
            guard actor == appState.currentUser?.id, task.circleId == appState.activeCircle?.id else { return }
            self.state = updated
            helperID = ""
            receipt = action == "offer" ? "Request sent" : "Coverage updated"
            onChange()
        } catch {
            if (error as? URLError)?.code == .notConnectedToInternet {
                failure = "Not sent. Reconnect and check the task. No action is queued."
            } else {
                failure = "Change unconfirmed. Refresh before trying again. No action is queued."
            }
        }
    }
}
