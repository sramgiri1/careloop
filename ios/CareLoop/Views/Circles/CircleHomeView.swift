import SwiftUI
import UIKit

struct CircleHomeView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        // Dispose the whole navigation stack, including presented task detail, on a scope change.
        CircleHomeContent()
            .id([appState.currentUser?.id, appState.activeCircle?.id, appState.userRole.rawValue])
    }
}

private struct CircleHomeContent: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.scenePhase) private var phase
    @State private var requestID = UUID()
    @State private var tasks: [CareTask] = []
    @State private var loading = true
    @State private var error: String?
    @State private var deepLinkToTaskBoard = false
    @State private var isCompletingNextTask = false
    @State private var paywallRecipient: CareRecipient?

    private enum SectionTab: Hashable { case today, plan, people, more }
    @State private var section: SectionTab = .today
    @Environment(\.dynamicTypeSize) private var typeSize
    private let bg = CareTheme.background
    private let card = CareTheme.card
    private let dark = Color.primary
    private let mid = Color.secondary
    private let actionFill = CareTheme.fill
    private let teal = CareTheme.accent
    private let warning = CareTheme.warning

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize >= .xxLarge ? 1 : 2)
    }

    private var rowLayout: AnyLayout {
        typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
    }

    private var role: MemberRole { appState.userRole }
    private var isOrganizer: Bool { role == .admin }
    private var isCaregiver: Bool { role == .member }
    private var isReceiver: Bool { role == .recipient }

    private var activeCircle: CareCircle? { appState.activeCircle }
    private var activeRecipients: [CareRecipient] {
        guard let circle = activeCircle else { return [] }
        return CircleHomePolicy.activeRecipients(in: circle)
    }
    private var receiverSummaries: [ReceiverDashboardSummary] {
        guard let circle = activeCircle else { return [] }
        return CircleHomePolicy.receiverSummaries(in: circle, tasks: tasks)
    }
    private var nextReceiverTask: CareTask? {
        CircleHomePolicy.nextDueTask(in: tasks)
    }
    private var laterReceiverTasks: [CareTask] {
        CircleHomePolicy.remainingOpenTasks(after: nextReceiverTask?.id, in: tasks, limit: 3)
    }
    private var upgradeRecipient: CareRecipient? {
        ReceiverPremiumPolicy.defaultPaywallRecipient(in: activeCircle)
    }
    private var receiverProfile: CareRecipient? {
        guard isReceiver, let userId = appState.currentUser?.id else { return nil }
        return activeCircle?.orderedRecipients.first { $0.receiverUserId == userId }
    }

    var body: some View {
        Group {
            if isReceiver {
                homeStack(.today)
            } else {
                TabView(selection: $section) {
                    homeStack(.today)
                        .tabItem { Label("Today", systemImage: "sun.max") }.tag(SectionTab.today)
                    CirclesView(isPlanTab: true)
                        .tabItem { Label("Plan", systemImage: "calendar") }.tag(SectionTab.plan)
                    homeStack(.people)
                        .tabItem { Label("People", systemImage: "person.2") }.tag(SectionTab.people)
                    homeStack(.more)
                        .tabItem { Label("More", systemImage: "ellipsis.circle") }.tag(SectionTab.more)
                }
            }
        }
        .sheet(item: $paywallRecipient) { recipient in
            PaywallView(circleId: activeCircle?.id ?? "", recipient: recipient)
                .environmentObject(appState)
        }
        .task(id: section == .plan) {
            syncPendingTaskNavigation()
            if section != .plan { await loadTasks() }
        }
        .onChange(of: appState.pendingTaskId) { _ in
            syncPendingTaskNavigation()
        }
        .onChange(of: phase) { value in
            if value == .active && !isCompletingNextTask { Task { await loadTasks() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: PlannerActions.changed)) { note in
            if note.object as? String == activeCircle?.id { Task { await loadTasks() } }
        }
        .onChange(of: tasks) { rows in
            guard let user = appState.currentUser, let circle = activeCircle, error == nil else { return }
            Task { await PlannerActions.refresh(user.id, circle.id, role, tasks: rows) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            if !isCompletingNextTask { Task { await loadTasks() } }
        }
    }

    private func homeStack(_ tab: SectionTab) -> some View {
        NavigationStack {
            ZStack {
                bg.ignoresSafeArea()
                if let circle = activeCircle {
                    if isReceiver {
                        receiverHome(circle: circle)
                    } else if tab == .today {
                        dashboardHome()
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                if tab == .people {
                                    peopleActions(circle: circle)
                                    if loading { ProgressView() }
                                    else if error != nil { retryTasks }
                                    else { receiverSection }
                                } else {
                                    moreActions
                                    if !loading && error == nil { statsRow }
                                }
                            }
                            .padding(16)
                        }
                    }
                } else { ProgressView() }
            }
            .navigationTitle(activeCircle?.name ?? "Care Circle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { appState.clearActiveCircleSelection() } label: {
                        Image(systemName: "square.grid.2x2")
                    }
                    .accessibilityLabel("Choose care circle")
                    .accessibilityIdentifier("circle-directory-button")
                }
                if !isReceiver && tab == .today {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            if !activeRecipients.isEmpty {
                                Button {
                                    section = .plan
                                    appState.shouldPromptNewTask = true
                                } label: { Label("New task", systemImage: "checklist") }
                            }
                            Button { PlannerLinkInbox.shared.pending = .init(link: .appointment) } label: {
                                Label("Appointments", systemImage: "calendar.badge.plus")
                            }
                            Button { PlannerLinkInbox.shared.pending = .init(link: .call) } label: {
                                Label("Prepare for call", systemImage: "phone")
                            }
                        } label: { Label("Add", systemImage: "plus") }
                        .accessibilityIdentifier("today-add-menu")
                    }
                }
            }
            .navigationDestination(isPresented: $deepLinkToTaskBoard) {
                RecipientBoardView().environmentObject(appState)
            }
            .refreshable {
                if let id = appState.activeCircle?.id, UITestScenario.current == nil {
                    try? await appState.activateCircle(id: id)
                }
                await loadTasks()
            }
        }
        .careLoopBrandBanner()
    }

    private func dashboardHome() -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !typeSize.isAccessibilitySize { dashboardHeader }
                if !typeSize.isAccessibilitySize && !loading && error == nil { todayStatus }
                previewSection
                if !loading && error == nil {
                    NavigationLink {
                        HandoffInbox(tasks: tasks, onChange: { Task { await loadTasks() } })
                    } label: {
                        HStack {
                            Label("Help requests", systemImage: "hand.raised")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote)
                        }
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 52)
                        .background(card, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .accessibilityIdentifier("today-help-requests")
                }
                if typeSize.isAccessibilitySize {
                    if !loading && error == nil { todayStatus }
                    dashboardHeader
                }
            }
            .padding(16)
        }
        .accessibilityIdentifier(isOrganizer ? "organizer-dashboard" : "caregiver-dashboard")
    }

    private func receiverHome(circle: CareCircle) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                receiverHeader

                if loading {
                    homeShell {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .padding(.vertical, 30)
                    }
                } else if let task = nextReceiverTask {
                    nextTaskCard(task)
                    if !laterReceiverTasks.isEmpty {
                        receiverTimelineSection
                    }
                } else if error != nil {
                    retryTasks
                } else {
                    receiverEmptyState
                }

                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(warning)
                }
                Spacer(minLength: 32)
            }
            .padding(18)
        }
        .accessibilityIdentifier("care-receiver-home")
    }

    private var dashboardHeader: some View {
        rowLayout {
            HStack(spacing: 6) {
                Image(systemName: roleIcon).accessibilityHidden(true)
                Text(isOrganizer ? "Care Circle dashboard" : "Your caregiver dashboard")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(teal)
            if typeSize < .xxLarge { Spacer(minLength: 0) }
            let count = activeRecipients.count
            let description = count == 1 ? "1 active care receiver" : "\(count) active care receivers"
            ViewThatFits(in: .horizontal) {
                Text(description).fixedSize(horizontal: true, vertical: false)
                Text(count == 1 ? "1 active receiver" : "\(count) active receivers")
            }
            .font(.footnote)
            .foregroundStyle(mid)
            .accessibilityLabel(description)
        }
    }

    private var todayStatus: some View {
        let open = PlannerOrder.open(tasks)
        return rowLayout {
            statusMetric("Open", value: open.count, tint: dark)
            statusMetric("Due today", value: CircleHomePolicy.dueTodayCount(in: open), tint: teal)
            statusMetric("Overdue", value: overdueCount, tint: overdueCount > 0 ? warning : mid)
        }
        .padding(12)
        .background(card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityIdentifier("today-task-summary")
    }

    private func statusMetric(_ title: String, value: Int, tint: Color) -> some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(HStackLayout(spacing: 10))
            : AnyLayout(VStackLayout(spacing: 2))
        return layout {
            Text("\(value)").font(.title3.bold()).monospacedDigit().foregroundStyle(tint)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(mid)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: typeSize >= .xxLarge ? .leading : .center)
        .accessibilityElement(children: .combine)
    }

    private var receiverHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(role.displayLabel, systemImage: roleIcon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(teal)
                if let receiverProfile {
                    premiumStatusIcon(for: receiverProfile, accessibilityIdentifier: "receiver-home-plan-badge")
                }
            }
            sectionHeader("Your care plan for right now")
        }
    }

    private var statsRow: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            if isOrganizer {
                statCard("Open tasks", value: "\(openTaskCount)", icon: "checklist", tint: teal)
                statCard("Overdue", value: "\(overdueCount)", icon: "exclamationmark.circle.fill", tint: overdueCount > 0 ? warning : mid)
                statCard("Completed", value: "\(completedTaskCount)", icon: "checkmark.circle.fill", tint: teal)
                statCard("Receivers", value: "\(activeRecipients.count)", icon: "heart.fill", tint: teal)
            } else {
                statCard("Due today", value: "\(CircleHomePolicy.dueTodayCount(in: tasks))", icon: "sun.max.fill", tint: teal)
                statCard("Assigned to me", value: "\(myAssignedCount)", icon: "person.badge.clock.fill", tint: teal)
                statCard("Overdue", value: "\(overdueCount)", icon: "exclamationmark.circle.fill", tint: overdueCount > 0 ? warning : mid)
                statCard("My receivers", value: "\(activeRecipients.count)", icon: "heart.fill", tint: teal)
            }
        }
    }

    private func statCard(_ title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(value, systemImage: icon)
                .font(.title3.bold())
                .foregroundStyle(tint)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(mid)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var receiverSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("Care Receivers")

            if receiverSummaries.isEmpty {
                homeShell {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No active care receivers yet")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(dark)
                        Text("A care receiver needs to be active before daily coordination can begin.")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(mid)
                    }
                    .padding(18)
                }
            } else {
                VStack(spacing: 12) {
                    ForEach(receiverSummaries) { summary in
                        receiverCard(summary)
                        if summary.recipient.isActiveForTasks {
                            NavigationLink {
                                PrepareCallView(receiver: summary.recipient)
                            } label: {
                                Label("Prepare for call · " + summary.recipient.name, systemImage: "phone")
                                    .frame(minHeight: 44)
                            }
                            .tint(teal)
                            .accessibilityIdentifier("prepare-call-" + summary.recipient.id)
                        }
                    }
                }
            }
        }
    }

    private func receiverCard(_ summary: ReceiverDashboardSummary) -> some View {
        NavigationLink {
            CirclesView(initialRecipientID: summary.recipient.id).environmentObject(appState)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(summary.recipient.name).font(.headline).foregroundStyle(dark)
                        if let relationship = summary.recipient.relationship, !relationship.isEmpty {
                            Text(relationship).font(.footnote).foregroundStyle(mid)
                        }
                    }
                    Spacer(minLength: 0)
                    premiumStatusIcon(for: summary.recipient, accessibilityIdentifier: "receiver-plan-badge-\(summary.recipient.id)")
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(mid)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(summary.recipient.isActiveForTasks ? (summary.nextTaskTitle ?? "No open tasks right now") : "Tasks unlock after activation")
                        .font(.subheadline)
                        .foregroundStyle(dark)
                    if let date = summary.nextDueAt, summary.recipient.isActiveForTasks {
                        Text(dueLabel(for: date))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(date < Date() ? warning : teal)
                    }
                }
                Divider()
                rowLayout {
                    Text("\(summary.openCount + summary.overdueCount) open").foregroundStyle(teal)
                    if summary.overdueCount > 0 {
                        Text("\(summary.overdueCount) overdue").foregroundStyle(warning)
                    }
                    // The dashboard summary includes both done and skipped work.
                    Text("\(summary.completedCount) closed")
                    Text("Support team: \(summary.supportingCaregiverCount)")
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(mid)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
            .padding(16)
            .background(card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("receiver-summary-\(summary.recipient.id)")
    }

    private func premiumStatusIcon(for recipient: CareRecipient, accessibilityIdentifier: String) -> some View {
        Image(systemName: recipient.premiumStatusIconName)
            .font(.footnote.weight(.bold))
            .foregroundStyle(recipient.hasPremium ? teal : mid)
            .frame(minWidth: 28, minHeight: 28)
            .background(
                Circle()
                    .fill((recipient.hasPremium ? teal : mid).opacity(0.11))
            )
            .accessibilityLabel(recipient.premiumStatusAccessibilityLabel)
            .accessibilityIdentifier(accessibilityIdentifier)
    }

    private func peopleShortcut(_ title: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).font(.title3).foregroundStyle(teal).accessibilityHidden(true)
            Text(title).font(.subheadline.bold()).foregroundStyle(dark)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .padding(12)
        .background(card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func peopleActions(circle: CareCircle) -> some View {
        if isOrganizer {
            rowLayout {
                NavigationLink { RecipientManagementView() } label: {
                    peopleShortcut("Receivers", icon: "heart.text.square.fill")
                }
                .accessibilityHint("Manage receiver profiles")
                .accessibilityIdentifier("quick-action-care-receivers")
                NavigationLink { MemberListView() } label: {
                    peopleShortcut("People & Access", icon: "person.2.fill")
                }
                .accessibilityHint("Invite people and manage access")
                .accessibilityIdentifier("quick-action-people-access")
            }
            .buttonStyle(.plain)
        } else {
            secondaryActionLink(title: "Care Circle", icon: "person.2.fill", tint: teal, subtitle: "See your support team", accessibilityIdentifier: "quick-action-care-circle") {
                MemberListView()
            }
            ShareLink(item: "Join \(circle.name) on CareLoop!\nCare Circle code: \(circle.id)", subject: Text("Join my Care Circle")) {
                secondaryCard(title: "Share", icon: "square.and.arrow.up", tint: teal, subtitle: "Invite by message or link")
            }
        }
    }

    @ViewBuilder
    private var moreActions: some View {
        secondaryActionLink(title: "Settings", icon: "gearshape.fill", tint: teal, subtitle: "Circle preferences and widgets", accessibilityIdentifier: "quick-action-settings") {
            SettingsView()
        }
        secondaryActionLink(title: isOrganizer ? "Activity" : "Receiver Progress", icon: "clock.fill", tint: teal, subtitle: isOrganizer ? "Review care timeline" : "Counts and updates without private assignments", accessibilityIdentifier: "quick-action-activity") {
            ActivityFeedView()
        }
        if isOrganizer {
            secondaryActionLink(title: "Insights", icon: "chart.bar.fill", tint: teal, subtitle: "See completion patterns", accessibilityIdentifier: "quick-action-insights") {
                AdminInsightsView()
            }
            if let upgradeRecipient {
                secondaryActionButton(title: "Unlock Premium", icon: "crown.fill", tint: teal, subtitle: "Upgrade \(upgradeRecipient.name)'s workflow", accessibilityIdentifier: "quick-action-upgrade-premium") {
                    paywallRecipient = upgradeRecipient
                }
            }
        }
    }

    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                sectionHeader("Next Up")
                Spacer(minLength: 0)
                Button { section = .plan } label: {
                    if typeSize.isAccessibilitySize {
                        Image(systemName: "list.bullet")
                            .frame(minWidth: 44, minHeight: 44)
                    } else {
                        Text(loading || error != nil ? "Open Plan" : "View all (\(openTaskCount))")
                            .font(.subheadline.bold())
                            .frame(minHeight: 44)
                    }
                }
                .accessibilityLabel(loading || error != nil ? "Open Plan" : "View all \(openTaskCount) open tasks")
                .accessibilityIdentifier("open-task-board-button")
            }

            if loading {
                homeShell {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .padding(.vertical, 18)
                }
            } else if error != nil {
                retryTasks
            } else if previewTasks.isEmpty {
                homeShell {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No upcoming tasks")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(dark)
                        Text("Use the task board to add the next step for this care circle.")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(mid)
                    }
                    .padding(18)
                }
            } else {
                let preview = previewTasks
                if isCaregiver {
                    Text(myAssignedCount == 0 ? "Other visible tasks" : "Assigned to me")
                        .font(.subheadline.bold())
                }
                homeShell {
                    VStack(spacing: 0) {
                        ForEach(Array(preview.enumerated()), id: \.element.id) { index, task in
                            NavigationLink {
                                TaskDetailView(task: task, onUpdate: applyTaskUpdate, onDelete: {
                                    guard task.circleId == activeCircle?.id else { return }
                                    tasks.removeAll { $0.id == task.id }
                                    persistTaskUpdates()
                                })
                                .environmentObject(appState)
                            } label: {
                                previewRow(task, priority: index == 0)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("next-up-\(task.id)")
                            if index < preview.count - 1 {
                                Divider().padding(.leading, 54)
                            }
                        }
                    }
                }
            }
        }
    }

    private func nextTaskCard(_ task: CareTask) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            rowLayout {
                labelChip("Next due task", icon: "clock.fill", tint: teal, fill: teal.opacity(0.10))
                if task.isOverdue {
                    labelChip("Overdue", icon: "exclamationmark.triangle.fill", tint: warning, fill: warning.opacity(0.10))
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text(task.title)
                    .font(.title.weight(.bold))
                    .foregroundStyle(dark)
                if let dueAt = task.dueAt {
                    Text(dueLabel(for: dueAt))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(task.isOverdue ? warning : teal)
                }
                if let notes = task.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.body)
                        .foregroundStyle(mid)
                }
            }

            VStack(spacing: 10) {
                Button {
                    Task { await markReceiverTaskDone(task) }
                } label: {
                    HStack {
                        if isCompletingNextTask {
                            ProgressView()
                                .progressViewStyle(.circular)
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                        }
                        Text(task.canToggleCompletion ? "Mark Complete" : "Open My Tasks")
                    }
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(actionFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .disabled(isCompletingNextTask)
                .accessibilityIdentifier("receiver-next-task-primary")

                Button {
                    deepLinkToTaskBoard = true
                } label: {
                    Text("View All My Tasks")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(teal)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .accessibilityIdentifier("receiver-open-all-tasks")
            }
        }
        .padding(22)
        .background(card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var receiverTimelineSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader("Coming up")

            homeShell {
                VStack(spacing: 0) {
                    ForEach(Array(laterReceiverTasks.enumerated()), id: \.element.id) { index, task in
                        previewRow(task)
                        if index < laterReceiverTasks.count - 1 {
                            Divider().padding(.leading, 54)
                        }
                    }
                }
            }
        }
    }

    private var receiverEmptyState: some View {
        homeShell {
            VStack(alignment: .leading, spacing: 12) {
                Text("Nothing is due right now")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(dark)
                Text("When your care team schedules the next task, it will appear here first.")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(mid)
                Button {
                    deepLinkToTaskBoard = true
                } label: {
                    Text("Open My Task List")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(teal)
                        .frame(minHeight: 44)
                }
            }
            .padding(22)
        }
    }

    private var retryTasks: some View {
        VStack(alignment: .leading) {
            Text("Tasks unavailable. Check your connection and try again.")
                .font(.subheadline)
            Button("Retry") { Task { await loadTasks() } }
                .frame(minHeight: 44)
        }
    }

    private var previewTasks: [CareTask] {
        let openTasks = PlannerOrder.open(tasks)
        if isCaregiver, let userID = appState.currentUser?.id {
            let assigned = openTasks.filter { $0.assigneeId == userID }
            if !assigned.isEmpty { return Array(assigned.prefix(3)) }
        }
        return Array(openTasks.prefix(3))
    }

    private func previewOwner(_ task: CareTask) -> String {
        guard let owner = task.assigneeId else { return "Unassigned" }
        if owner == appState.currentUser?.id { return "You" }
        return task.assignee?.name ?? activeCircle?.members?.first(where: { $0.userId == owner })?.user?.name ?? "Name unavailable"
    }

    private func previewRow(_ task: CareTask, priority: Bool = false) -> some View {
        let receiver = task.recipient?.name ?? activeRecipients.first(where: { $0.id == task.recipientId })?.name
        let owner = previewOwner(task)
        let tint = task.isOverdue ? warning : teal
        return HStack(alignment: .top, spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: task.isOverdue ? "exclamationmark.triangle.fill" : previewRowIcon)
                    .font(.headline)
                    .foregroundStyle(tint)
                    .frame(width: 36, height: 36)
                    .background(tint.opacity(0.09), in: Circle())
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                if priority && !typeSize.isAccessibilitySize {
                    Text(task.dueAt.map { dueLabel(for: $0) } ?? "Anytime")
                        .font(.subheadline.bold()).foregroundStyle(tint)
                }
                Text(task.title).font(priority ? .title2.bold() : .headline).foregroundStyle(dark)
                if !priority || typeSize.isAccessibilitySize {
                    Text(task.dueAt.map { dueLabel(for: $0) } ?? "Anytime")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(tint)
                }
                Text([receiver.map { "For \($0)" }, task.assigneeId == nil ? "Unassigned" : "Owner: \(owner)"]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(mid)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isReceiver && !typeSize.isAccessibilitySize {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(mid)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, priority ? 18 : 10)
        .padding(.horizontal, 16)
        .background(tint.opacity(priority ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 20))
        .contentShape(Rectangle())
    }

    private func secondaryActionLink<Destination: View>(
        title: String,
        icon: String,
        tint: Color,
        subtitle: String,
        accessibilityIdentifier: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            secondaryCard(title: title, icon: icon, tint: tint, subtitle: subtitle)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private func secondaryActionButton(
        title: String,
        icon: String,
        tint: Color,
        subtitle: String,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            secondaryCard(title: title, icon: icon, tint: tint, subtitle: subtitle)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private func secondaryCard(title: String, icon: String, tint: Color, subtitle: String) -> some View {
        HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 40, height: 40)
                    .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.bold()).foregroundStyle(dark)
                Text(subtitle).font(.footnote).foregroundStyle(mid)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(mid).accessibilityHidden(true)
        }
        .padding(14)
        .background(card, in: RoundedRectangle(cornerRadius: 16))
    }

    private func homeShell<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .background(card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .accessibilityAddTraits(.isHeader)
            .font(.title3.weight(.bold))
            .foregroundStyle(dark)
    }

    private var roleIcon: String {
        switch role {
        case .admin: return "star.fill"
        case .member: return "hands.and.sparkles.fill"
        case .recipient: return "heart.fill"
        }
    }

    private func labelChip(_ title: String, icon: String, tint: Color, fill: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.footnote.weight(.bold))
            Text(title).font(.footnote.weight(.bold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(fill, in: Capsule())
    }

    private var previewRowIcon: String {
        isCaregiver ? "person.badge.clock.fill" : "checklist"
    }

    private var openTaskCount: Int {
        PlannerOrder.open(tasks).count
    }

    private var overdueCount: Int {
        PlannerOrder.open(tasks).filter(\.isOverdue).count
    }

    private var completedTaskCount: Int {
        tasks.filter { $0.status == .done }.count
    }

    private var myAssignedCount: Int {
        let myId = appState.currentUser?.id ?? ""
        return tasks.filter { $0.assigneeId == myId && $0.status != .done && $0.status != .skipped }.count
    }

    private func dueLabel(for date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            let prefix = date < Date() ? "Overdue today" : "Today"
            return "\(prefix) · \(date.formatted(date: .omitted, time: .shortened))"
        }
        if date < Date() { return "Overdue · \(date.formatted(date: .abbreviated, time: .shortened))" }
        if Calendar.current.isDateInTomorrow(date) { return "Tomorrow · \(date.formatted(date: .omitted, time: .shortened))" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func markReceiverTaskDone(_ task: CareTask) async {
        guard task.canToggleCompletion else {
            deepLinkToTaskBoard = true
            return
        }
        guard let circleId = appState.activeCircle?.id else { return }

        isCompletingNextTask = true
        defer { isCompletingNextTask = false }

        do {
            let updatedTask: CareTask
            if UITestScenario.current != nil {
                updatedTask = task.withUpdatedStatus(.done, completedAt: Date(), completedBy: appState.currentUser)
            } else {
                updatedTask = try await APIClient.shared.updateTaskStatus(circleId: circleId, taskId: task.id, status: .done)
            }
            guard appState.activeCircle?.id == circleId else { return }
            applyTaskUpdate(updatedTask)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func applyTaskUpdate(_ updatedTask: CareTask) {
        guard updatedTask.circleId == activeCircle?.id else { return }
        tasks = tasks.map { existing in
            existing.id == updatedTask.id ? updatedTask : existing
        }

        persistTaskUpdates()
    }

    private func persistTaskUpdates() {
        if var circle = appState.activeCircle {
            circle.tasks = tasks
            appState.attachCircle(circle)
        }
    }

    @MainActor
    private func loadTasks() async {
        let id = UUID()
        requestID = id
        if let seededTasks = appState.activeCircle?.tasks, UITestScenario.current != nil {
            tasks = seededTasks
            loading = false
            error = nil
            return
        }

        guard let circleId = appState.activeCircle?.id else {
            tasks = []
            loading = false
            return
        }

        loading = true
        error = nil
        do {
            let fetched = try await APIClient.shared.fetchTasks(circleId: circleId)
            guard requestID == id, circleId == activeCircle?.id else { return }
            if tasks == fetched, let user = appState.currentUser {
                Task { await PlannerActions.refresh(user.id, circleId, role, tasks: fetched) }
            }
            tasks = fetched
        } catch {
            guard requestID == id, circleId == activeCircle?.id else { return }
            tasks = []
            self.error = error.localizedDescription
            PlannerActions.clear()
        }
        loading = false
    }

    private func syncPendingTaskNavigation() {
        guard appState.pendingTaskId != nil,
              appState.pendingTaskCircleId == nil || appState.pendingTaskCircleId == appState.activeCircle?.id,
              !deepLinkToTaskBoard
        else { return }
        if isReceiver { deepLinkToTaskBoard = true }
        else { section = .plan }
    }
}
