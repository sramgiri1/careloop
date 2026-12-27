import SwiftUI

struct ContentView: View {
    @EnvironmentObject var appState: AppState

    @ObservedObject private var inbox = PlannerLinkInbox.shared

    var body: some View {
        currentScreen
            .task(id: inbox.pending?.id) {
                guard let request = inbox.pending else { return }
                await appState.openPlannerLink(request.link)
                if inbox.pending?.id == request.id { inbox.pending = nil }
            }
            .sheet(item: $appState.plannerDestination) { destination in
                if destination.user == appState.currentUser?.id,
                   let circle = appState.activeCircle, circle.id == destination.circle,
                   let role = circle.members?.first(where: { $0.userId == destination.user })?.role,
                   destination.link.allowed(for: role) {
                    shortcutScreen(destination.link, circle: circle)
                        .environmentObject(appState)
                        .presentationDragIndicator(.visible)
                } else {
                    Text("This shortcut is no longer available.")
                }
            }
    }

    @ViewBuilder
    private func shortcutScreen(_ link: PlannerLink, circle: CareCircle) -> some View {
        switch link {
        case .call:
            NavigationStack {
                let recipients = CircleHomePolicy.activeRecipients(in: circle)
                if recipients.count == 1, let receiver = recipients.first {
                    PrepareCallView(receiver: receiver)
                } else if recipients.isEmpty {
                    Text("Activate a care receiver to prepare for a call.")
                } else {
                    List(recipients) { receiver in
                        NavigationLink(receiver.name) { PrepareCallView(receiver: receiver) }
                    }
                    .navigationTitle("Prepare for Call")
                }
            }
        case .appointment:
            NavigationStack { AppointmentView(tasks: [], receiverID: nil) }
        case .today, .plan, .week, .newTask:
            CirclesView(launch: link)
        case .task:
            EmptyView() // Task links use the existing scoped pending-task flow.
        }
    }

    @ViewBuilder
    private var currentScreen: some View {
        if UITestScenario.current == .taskComments, let task = uiTestCommentsTask {
            NavigationStack {
                TaskCommentsView(task: task)
                    .environmentObject(appState)
            }
        } else if appState.activeCircle == nil {
            CircleListView()
                .environmentObject(appState)
        } else {
            CircleHomeView()
                .environmentObject(appState)
        }
    }

    private var uiTestCommentsTask: CareTask? {
        let taskId = UITestScenario.pendingTaskId(ProcessInfo.processInfo.arguments) ?? "t2"
        return appState.activeCircle?.tasks?.first { $0.id == taskId }
    }
}
