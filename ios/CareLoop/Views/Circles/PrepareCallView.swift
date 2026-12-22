import SwiftUI

struct PrepareCallView: View {
    private struct Brief: Decodable {
        struct Change: Decodable { let id: String; let at: Date }
        let asOf: Date
        let userID: String
        let tasks: [CareTask]
        let changes: [Change]
    }
    let receiver: CareRecipient
    @EnvironmentObject private var app: AppState
    @Environment(\.scenePhase) private var phase
    @StateObject private var journal = CallJournal()
    @State private var brief: Brief?
    @State private var generation = UUID()
    @State private var failed = false
    @State private var composing = false
    @State private var marking = false

    var body: some View {
        List {
            if let snapshot = brief, journal.isLoaded {
                if let since = journal.checkpoint {
                    Section {
                        let ids = Set(snapshot.changes.filter { $0.at > since }.map(\.id))
                        if ids.isEmpty { Text("No updates to visible tasks.") }
                        ForEach(snapshot.tasks.filter { ids.contains($0.id) }) { row in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.title).font(.headline)
                                Text(row.status.label).font(.subheadline).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    } header: {
                        Label("Updated since " + since.formatted(), systemImage: "clock.arrow.circlepath")
                    } footer: {
                        Text("Only current tasks are shown. Deleted or archived updates may be unavailable.")
                    }
                }
                Section {
                    let rows = PlannerOrder.open(snapshot.tasks)
                    if rows.isEmpty { Text("No open tasks for this receiver.") }
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(row.title).font(.headline)
                            Label(row.assignee?.name ?? (row.assigneeId == nil ? "Unassigned" : "Check assignee"),
                                  systemImage: "person")
                            Label(row.dueAt.map { (row.isOverdue ? "Overdue · " : "Due ") + $0.formatted() } ?? "No deadline",
                                  systemImage: row.isOverdue ? "exclamationmark.circle" : "clock")
                        }
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Label("Open commitments", systemImage: "checklist")
                }
                PrivateQuestionsSection(journal: journal, onConvert: { composing = true })
                Section {
                    Button("Mark call complete") { marking = true }
                        .font(.headline)
                        .frame(minHeight: 44)
                } footer: {
                    Text("Updated " + snapshot.asOf.formatted())
                }
            } else if failed {
                Text("Couldn’t verify access or open your questions. They remain locked.")
                Button("Retry") { Task { await refresh() } }
            } else { ProgressView("Checking access…") }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Call · " + receiver.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .refreshable { await refresh() }
        .onDisappear { lock() }
        .onChange(of: phase) { value in
            if value == .background { lock() }
            if value == .active && !journal.isLoaded { Task { await refresh() } }
        }
        .confirmationDialog("Mark this call complete?", isPresented: $marking, titleVisibility: .visible) {
            Button("Mark complete") { Task { await refresh(mark: true) } }
        } message: {
            Text("Next time, you’ll see changes since this call. Your saved questions stay private.")
        }
        .sheet(isPresented: $composing, onDismiss: { Task { await refresh() } }) {
            if let circle = app.activeCircle, let user = app.currentUser {
                NewTaskView(circleId: circle.id, creatorId: user.id, members: circle.members ?? [],
                            recipients: [receiver], isAdmin: app.userRole == .admin,
                            plannerReview: true, onCreated: { _ in })
            }
        }
    }
    private func lock() {
        generation = UUID()
        journal.lock()
        brief = nil
    }
    @MainActor private func refresh(mark: Bool = false) async {
        lock()
        let token = generation
        failed = false
        guard let circle = app.activeCircle?.id, let user = app.currentUser?.id else { failed = true; return }
        do {
            let result: Brief = try await APIClient.shared.get("/circles/\(circle)/briefing/\(receiver.id)")
            guard token == generation, !Task.isCancelled, phase == .active,
                  app.currentUser?.id == user, app.activeCircle?.id == circle else { return }
            guard result.userID == user else { failed = true; return }
            try journal.load(userID: user, circleID: circle, receiverID: receiver.id)
            if mark { try journal.markCall(at: result.asOf) }
            brief = result
        } catch {
            if token == generation { lock(); failed = true }
        }
    }
}
