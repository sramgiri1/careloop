import SwiftUI
import UIKit
import UserNotifications

#if DEBUG
private enum LaunchArguments {
    static let privateWorkspace = "-careloop-private-workspace"
    static let resetSession = "-careloop-ui-reset-session"
}
#endif

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        NotificationCenter.default.post(name: .careLoopPushTokenRegistered, object: token)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let taskId = response.notification.request.content.userInfo["taskId"] as? String {
            var payload = ["taskId": taskId]
            if let circleId = response.notification.request.content.userInfo["circleId"] as? String {
                payload["circleId"] = circleId
            }
            if let recipientId = response.notification.request.content.userInfo["recipientId"] as? String {
                payload["recipientId"] = recipientId
            }
            NotificationCenter.default.post(name: .careLoopPushTaskOpened, object: payload)
        }
        completionHandler()
    }
}

@main
@MainActor
struct CareLoopApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private static let soloPreference = "careloop.prefersSolo"
    @State private var route: WorkspaceRoute
    // One shared reference across windows. CirclesRoot observes its published changes.
    @State private var appState: AppState?
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        let defaults = UserDefaults.standard
        if arguments.contains(LaunchArguments.resetSession) {
            defaults.removeObject(forKey: Self.soloPreference)
            AppState.resetPersistedSession()
        }
        let enabled = arguments.contains(LaunchArguments.privateWorkspace)
        let fixture = UITestScenario.current != nil || DemoLaunchSession.current != nil
        let initial = WorkspaceRoute.initial(
            enabled: enabled,
            hasSession: enabled && !fixture && APIClient.shared.hasAccessToken,
            prefersSolo: defaults.bool(forKey: Self.soloPreference),
            isFixture: fixture
        )
        #else
        let initial = WorkspaceRoute.circles
        #endif
        _route = State(initialValue: initial)
        if case .circles = initial {
            _appState = State(initialValue: Self.makeCirclesState())
        } else {
            _appState = State(initialValue: nil)
        }
    }

    private static func makeCirclesState() -> AppState {
        #if DEBUG
        if let scenario = UITestScenario.current {
            return AppState(uiTestScenario: scenario)
        }
        if let launchSession = DemoLaunchSession.current {
            return AppState(launchSession: launchSession)
        }
        #endif
        return AppState()
    }

    private func enterCircles() {
        guard appState == nil else { return }
        UserDefaults.standard.removeObject(forKey: Self.soloPreference)
        appState = Self.makeCirclesState()
        route = .circles
    }

    var body: some Scene {
        WindowGroup {
            if let appState {
                CirclesRoot(appState: appState)
            } else if route == .solo {
                SoloRoot(openCircles: enterCircles)
            } else {
                WorkspaceEntryView(onSolo: {
                    UserDefaults.standard.set(true, forKey: Self.soloPreference)
                    route = .solo
                }, onCircles: enterCircles)
            }
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active,
                  let user = appState?.currentUser,
                  let circle = appState?.activeCircle
            else { return }
            Task { try? await APIClient.shared.logSession(userId: user.id, circleId: circle.id) }
        }
    }
}

private struct CirclesRoot: View {
    @ObservedObject var appState: AppState

    var body: some View {
        if appState.currentUser == nil {
            OnboardingView()
                .environmentObject(appState)
        } else {
            ContentView()
                .environmentObject(appState)
        }
    }
}
