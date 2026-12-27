import SwiftUI
import UIKit

enum CareTheme {
    static let background = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    // Filled controls with white labels keep the same contrast in both appearances.
    static let fill = Color(red: 0, green: 0.39, blue: 0.36)
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.42, green: 0.89, blue: 0.80, alpha: 1)
            : UIColor(red: 0, green: 0.39, blue: 0.36, alpha: 1)
    })
    static let warning = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.58, blue: 0.55, alpha: 1)
            : UIColor(red: 0.69, green: 0.14, blue: 0.13, alpha: 1)
    })
}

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
        case .today, .week, .newTask:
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
