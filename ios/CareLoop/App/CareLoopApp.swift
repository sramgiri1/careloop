import SwiftUI
import UIKit
import UserNotifications

#if DEBUG
private enum LaunchArguments {
    static let resetSession = "-careloop-ui-reset-session"
}
#endif

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        PlannerActions.register()
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let shortcut = options.shortcutItem {
            _ = PlannerLinkInbox.shared.receive(shortcut)
        }
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = PlannerSceneDelegate.self
        return configuration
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
        if let id = notification.request.content.userInfo["userId"] as? String,
           id != UserDefaults.standard.string(forKey: "careloop.userId") {
            completionHandler([])
            return
        }
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        guard response.actionIdentifier != UNNotificationDismissActionIdentifier else {
            completionHandler()
            return
        }
        if response.actionIdentifier != UNNotificationDefaultActionIdentifier {
            DispatchQueue.main.async { PlannerActions.handle(response, completion: completionHandler) }
            return
        }
        let info = response.notification.request.content.userInfo
        if let task = info["taskId"] as? String, PlannerActions.validID(task),
           let circle = info["circleId"] as? String, PlannerActions.validID(circle),
           let user = info["userId"] as? String, user == UserDefaults.standard.string(forKey: "careloop.userId") {
            DispatchQueue.main.async {
                PlannerLinkInbox.shared.pending = .init(link: .task(circle: circle, id: task))
                completionHandler()
            }
            return
        }
        completionHandler()
    }
}

@main
struct CareLoopApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState: AppState
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(LaunchArguments.resetSession) {
            AppState.resetPersistedSession()
        }
        if let scenario = UITestScenario.current {
            _appState = StateObject(wrappedValue: AppState(uiTestScenario: scenario))
            return
        }
        if let launchSession = DemoLaunchSession.current {
            _appState = StateObject(wrappedValue: AppState(launchSession: launchSession))
            return
        }
        #endif
        _appState = StateObject(wrappedValue: AppState())
    }

    private var shortcutRole: MemberRole? {
        guard let user = appState.currentUser else { return nil }
        if let circle = appState.activeCircle {
            return circle.members?.first(where: { $0.userId == user.id })?.role
        }
        return user.memberships?.first(where: { $0.circleId == appState.rememberedCircleId })?.role
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let notice = appState.deletionNotice {
                    VStack(alignment: .leading, spacing: 20) {
                        Image(systemName: "clock.badge.checkmark").font(.largeTitle)
                        Text("Deletion in progress").font(.title.bold())
                        Text(notice).textSelection(.enabled)
                        Button("Done") { appState.deletionNotice = nil }.buttonStyle(.borderedProminent)
                    }.padding(24)
                } else if appState.currentUser == nil {
                    OnboardingView()
                } else {
                    ContentView()
                }
            }
            .environmentObject(appState)
            .tint(CareTheme.accent)
            .onOpenURL { url in
                guard appState.currentUser != nil || APIClient.shared.hasAccessToken,
                      let link = PlannerLink(url: url) else { return }
                PlannerLinkInbox.shared.pending = .init(link: link)
            }
            .onAppear { PlannerLinkInbox.install(for: shortcutRole) }
            .onChange(of: appState.currentUser?.id) { id in
                if id != nil { PlannerActions.register() }
            }
            .onChange(of: shortcutRole) { role in PlannerLinkInbox.install(for: role) }
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active,
                  let user   = appState.currentUser,
                  let circle = appState.activeCircle
            else { return }
            Task { try? await APIClient.shared.logSession(userId: user.id, circleId: circle.id) }
        }
    }
}

@MainActor
final class PlannerSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        completionHandler(PlannerLinkInbox.shared.receive(shortcutItem))
    }
}

@MainActor
final class PlannerLinkInbox: ObservableObject {
    struct Request: Identifiable {
        let id = UUID()
        let link: PlannerLink
    }

    static let shared = PlannerLinkInbox()
    @Published var pending: Request?

    func receive(_ item: UIApplicationShortcutItem) -> Bool {
        guard let url = URL(string: item.type), let link = PlannerLink(url: url) else { return false }
        pending = Request(link: link)
        return true
    }

    static func install(for role: MemberRole?) {
        guard let role else { UIApplication.shared.shortcutItems = []; return }
        func item(_ host: String, _ title: String, _ icon: String) -> UIApplicationShortcutItem {
            UIApplicationShortcutItem(type: "careloop://" + host, localizedTitle: title,
                                      localizedSubtitle: nil, icon: .init(systemImageName: icon), userInfo: nil)
        }
        if role == .recipient {
            UIApplication.shared.shortcutItems = [item("today", "My Tasks", "checklist")]
            return
        }
        UIApplication.shared.shortcutItems = [
            item("new-task", "New Task", "plus.circle"),
            item("today", "Today’s Plan", "calendar"),
            item("appointment", "Appointments", "calendar.badge.clock"),
            item("call", "Prepare for Call", "phone")
        ]
    }
}
