import SwiftUI
import Combine

enum BoardWeek {
    static func days(containing date: Date, calendar: Calendar) -> [Date] {
        guard let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
            .map { calendar.startOfDay(for: $0) }
    }

    static func agenda(_ tasks: [CareTask], days: [Date], now: Date, calendar: Calendar) -> [Date: [CareTask]] {
        let included = Set(days)
        var result: [Date: [CareTask]] = [:]
        for task in PlannerOrder.open(tasks) {
            guard let due = task.dueAt, due >= now else { continue }
            let day = calendar.startOfDay(for: due)
            if included.contains(day) { result[day, default: []].append(task) }
        }
        return result
    }
}


struct CirclesView: View {
    @EnvironmentObject var appState: AppState
    @AppStorage("askedForPush") private var askedForPush = false

    @State private var tasks:              [CareTask] = []
    @State private var loading             = true
    @State private var error:              String?
    @State private var showMembers         = false
    @State private var showSettings        = false
    @State private var showPermissionSheet = false
    @State private var selectedTask:       CareTask?
    @State private var highlightedTaskId:  String?
    @State private var selectedRecipient   = "all"

    @Environment(\.scenePhase) private var scenePhase
    @State private var weekMode = false
    @State private var weekOffset = 0
    @State private var focusedDay: Date?
    @State private var now = Date()
    @State private var loadToken = UUID()
    @State private var chooseRecipient = false
    @State private var creationReceiver: CareRecipient?
    private let minute = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    init(initialRecipientID: String? = nil) {
        _selectedRecipient = State(initialValue: initialRecipientID ?? "all")
    }

    private var context: [String] { [userId, appState.activeCircle?.id ?? ""] }
    private var receivers: [CareRecipient] { appState.activeCircle?.recipients ?? [] }
    private var eligibleReceivers: [CareRecipient] { TaskWorkflowPolicy.activeRecipients(receivers) }

    private func beginNewTask() {
        if selectedRecipient != "all" {
            creationReceiver = receivers.first { $0.id == selectedRecipient }
        } else if eligibleReceivers.count > 1 {
            chooseRecipient = true
            return
        } else {
            creationReceiver = eligibleReceivers.first ?? receivers.first
        }
    }

    // MARK: – Design tokens
    private let teal  = Color(red: 0.16, green: 0.80, blue: 0.72)
    private let blue  = Color(red: 0.13, green: 0.56, blue: 0.87)
    private let dark  = Color(red: 0.10, green: 0.16, blue: 0.24)
    private let bg    = Color(red: 0.95, green: 0.96, blue: 0.99)
    private let green = Color(red: 0.12, green: 0.68, blue: 0.49)

    var body: some View {
        if appState.userRole == .recipient {
            RecipientBoardView()
                .environmentObject(appState)
                .careLoopBrandBanner()
        } else {
            mainBoard
        }
    }

    // MARK: – Main board (admin + member)

    private var mainBoard: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    boardScrollView
                }
            }
            .background(bg.ignoresSafeArea())
            .navigationTitle(appState.activeCircle?.name ?? "Care Tasks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { boardToolbar }
            .navigationDestination(isPresented: Binding(
                get: { selectedTask != nil },
                set: { if !$0 { selectedTask = nil } }
            )) {
                if let task = selectedTask {
                    TaskDetailView(
                        task:     task,
                        onUpdate: { updateInList($0) },
                        onDelete: { removeFromList(task) }
                    )
                    .environmentObject(appState)
                }
            }
            .confirmationDialog("Choose a care receiver", isPresented: $chooseRecipient, titleVisibility: .visible) {
                ForEach(eligibleReceivers) { recipient in
                    Button(recipient.name) {
                        creationReceiver = recipient
                                    }
                    .accessibilityIdentifier("board-create-for-\(recipient.id)")
                }
            }
            .sheet(item: $creationReceiver, onDismiss: { Task { await loadTasks() } }) { chosen in
                if let circle = appState.activeCircle, let user = appState.currentUser {
                    NewTaskView(
                        circleId:   circle.id,
                        creatorId:  user.id,
                        members:    circle.members ?? [],
                        recipients: [chosen],
                        isAdmin:    appState.userRole == .admin,
                        onCreated:  { created in
                            guard created.circleId == appState.activeCircle?.id, user.id == userId else { return }
                            tasks.insert(created, at: 0)
                            if created.dueAt != nil && !askedForPush && UITestScenario.current == nil {
                                showPermissionSheet = true
                            }
                        }
                    )
                    .environmentObject(appState)
                }
            }
            .sheet(isPresented: $showMembers) {
                MemberListView().environmentObject(appState)
            }
            .sheet(isPresented: $showSettings) {
                if let circle = appState.activeCircle {
                    CircleSettingsView(circle: circle).environmentObject(appState)
                }
            }
            .sheet(isPresented: $showPermissionSheet) {
                NotificationPermissionView { _ in askedForPush = true }
            }
        }
        .careLoopBrandBanner()
        .task { await loadTasks() }
        .onAppear {
            if appState.shouldPromptNewTask {
                beginNewTask()
                appState.consumeNewTaskPrompt()
            }
        }
        .onChange(of: appState.shouldPromptNewTask) { shouldPrompt in
            if shouldPrompt { beginNewTask(); appState.consumeNewTaskPrompt() }
        }
        .onChange(of: appState.pendingTaskId) { _ in syncDeepLink() }
        .onChange(of: tasks) { _ in syncDeepLink() }
        .onReceive(minute) { tick in updateClock(tick) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            updateClock(Date())
            focusedDay = nil
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            updateClock(Date())
            Task { await loadTasks() }
        }
        .onChange(of: context) { _ in
            selectedRecipient = "all"
            selectedTask = nil
            tasks = []
            weekMode = false
            weekOffset = 0
            focusedDay = nil
            chooseRecipient = false
            creationReceiver = nil
            showSettings = false
            showMembers = false
            highlightedTaskId = nil
            loading = true
            Task { await loadTasks() }
        }
    }

    private func updateClock(_ tick: Date) {
        if !Calendar.current.isDate(now, inSameDayAs: tick) { focusedDay = nil }
        now = tick
    }

    // MARK: – Toolbar

    @ToolbarContentBuilder
    private var boardToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            HStack(spacing: 16) {
                Button { showMembers = true } label: {
                    Image(systemName: "person.2")
                }
                .accessibilityIdentifier("task-board-people-access-button")
                if appState.userRole == .admin {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityIdentifier("task-board-settings-button")
                }
                Button { appState.clearActiveCircleSelection() } label: {
                    Image(systemName: "square.grid.2x2")
                }
                .accessibilityIdentifier("task-board-back-to-dashboard-button")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Button { beginNewTask() } label: {
                Image(systemName: "plus")
            }
            .accessibilityIdentifier("add-task-button")
        }
    }

    // MARK: – Board scroll view

    private var boardScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 20) {
                    circleHeaderCard
                        .padding(.horizontal, 16)

                    if multipleRecipients {
                        recipientFilterRow
                            .padding(.horizontal, 16)
                    }

                    Picker("Task board view", selection: $weekMode) {
                        Text("List").tag(false)
                        Text("Week").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("task-board-mode")
                    .padding(.horizontal, 16)

                    if let err = error {
                        VStack(alignment: .leading) {
                            Text(err).font(.footnote).foregroundStyle(.red)
                            Button("Retry") { Task { await loadTasks() } }.frame(minHeight: 44)
                        }.padding(.horizontal, 16)
                    } else {
                        if weekMode { weekAgenda }
                        HStack {
                            NavigationLink {
                                AppointmentView(tasks: filteredTasks, receiverID: selectedRecipient == "all" ? nil : selectedRecipient)
                            } label: { Label("Appointments", systemImage: "calendar") }
                            Spacer()
                            NavigationLink {
                                HandoffInbox(tasks: tasks, onChange: { Task { await loadTasks() } })
                            } label: { Label("Help requests", systemImage: "person.2") }
                        }
                        .font(.subheadline).frame(minHeight: 44).padding(.horizontal, 16)

                        boardSection("Overdue", tasks: overdueSection, color: .red)
                        if !weekMode {
                            boardSection("Today", tasks: todaySection, color: teal)
                            boardSection("Upcoming", tasks: upcomingSection, color: blue)
                        }
                        boardSection("Anytime", tasks: noDateSection, color: .secondary)
                        boardSection("Completed", tasks: completedSection, color: green)

                        if filteredTasks.isEmpty && !weekMode {
                            emptyStateView.padding(.horizontal, 16)
                        }
                    }

                    Spacer(minLength: 32)
                }
                .padding(.top, 14)
                .padding(.bottom, 20)
            }
            .accessibilityIdentifier("task-board-screen")
            .refreshable { await loadTasks() }
            .onChange(of: highlightedTaskId) { id in
                guard let id else { return }
                withAnimation { proxy.scrollTo(id, anchor: .center) }
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    highlightedTaskId = nil
                }
            }
        }
    }

    private var days: [Date] {
        let calendar = Calendar.current
        let anchor = calendar.date(byAdding: .weekOfYear, value: weekOffset, to: now) ?? now
        return BoardWeek.days(containing: anchor, calendar: calendar)
    }

    private func moveWeek(_ delta: Int) {
        weekOffset += delta
        focusedDay = nil
    }

    private var weekAgenda: some View {
        let dates = days
        let rows = BoardWeek.agenda(filteredTasks, days: dates, now: now, calendar: .current)
        let visible = dates.filter { focusedDay == nil || $0 == focusedDay }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { moveWeek(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }.accessibilityLabel("Previous week").accessibilityIdentifier("board-week-previous")
                Spacer()
                Button("This week") { weekOffset = 0; focusedDay = nil }.frame(minHeight: 44)
                Spacer()
                Button { moveWeek(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }.accessibilityLabel("Next week").accessibilityIdentifier("board-week-next")
            }.padding(.horizontal, 16)

            if let first = dates.first, let last = dates.last {
                Text("\(first.formatted(date: .abbreviated, time: .omitted)) – \(last.formatted(date: .abbreviated, time: .omitted))")
                    .font(.headline).padding(.horizontal, 16)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(dates, id: \.self) { day in
                        dayButton(day, count: rows[day]?.count ?? 0)
                    }
                }.padding(.horizontal, 16)
            }.accessibilityIdentifier("board-week-agenda")

            if visible.allSatisfy({ rows[$0] == nil }) {
                Text(focusedDay == nil ? "No upcoming tasks this week." : "No upcoming tasks this day.")
                    .foregroundStyle(.secondary).padding(.horizontal, 16)
            }
            ForEach(visible, id: \.self) { day in
                boardSection(day.formatted(date: .complete, time: .omitted), tasks: rows[day] ?? [], color: blue)
            }
            Button("Show all dates") { focusedDay = nil; weekMode = false }
                .frame(minHeight: 44).padding(.horizontal, 16)
                .accessibilityIdentifier("board-all-dates")
        }
    }

    private func dayButton(_ day: Date, count: Int) -> some View {
        let selected = day == focusedDay
        return Button { focusedDay = selected ? nil : day } label: {
            VStack {
                Text(day.formatted(.dateTime.weekday(.abbreviated)))
                Text(day.formatted(.dateTime.day())).bold()
                Text("\(count)").font(.caption)
            }
            .frame(minWidth: 44, minHeight: 64)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? Color.indigo : Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityValue("\(count) upcoming")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: – Circle header card

    private var circleHeaderCard: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(
                        colors: [teal, blue],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                Image("CareLoopIcon")
                    .resizable().scaledToFit().padding(10)
            }
            .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 3) {
                Text(appState.activeCircle?.name ?? "Care Circle")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(dark)
                if let subtitle = circleSubtitle {
                    Text(subtitle)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            let role = appState.userRole
            Text(role.displayLabel)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(role == .admin ? blue : Color(red: 0.23, green: 0.33, blue: 0.44))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(
                    Capsule().fill(role == .admin
                        ? Color(red: 0.88, green: 0.95, blue: 1.0)
                        : Color(red: 0.93, green: 0.95, blue: 0.98))
                )
        }
        .padding(16)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.04), radius: 6, x: 0, y: 2)
    }

    private var circleSubtitle: String? {
        guard let circle = appState.activeCircle else { return nil }
        let names = circle.recipientNames
        switch names.count {
        case 0: return nil
        case 1: return "Caring for \(names[0])"
        case 2: return "Caring for \(names[0]) and \(names[1])"
        default: return "Caring for \(names[0]) + \(names.count - 1) more"
        }
    }

    // MARK: – Recipient filter row

    private var multipleRecipients: Bool {
        (appState.activeCircle?.recipients ?? []).count > 1
    }

    private var recipientFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(id: "all", label: "All")
                ForEach(appState.activeCircle?.recipients ?? []) { r in
                    filterChip(id: r.id, label: r.name)
                }
            }
        }
    }

    private func filterChip(id: String, label: String) -> some View {
        let active = selectedRecipient == id
        return Button { selectedRecipient = id } label: {
            Text(label)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(active ? .white : Color(red: 0.23, green: 0.33, blue: 0.44))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(
                    Group {
                        if active {
                            LinearGradient(colors: [teal, blue], startPoint: .leading, endPoint: .trailing)
                        } else {
                            Color.white
                        }
                    }
                )
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color(red: 0.84, green: 0.89, blue: 0.95), lineWidth: active ? 0 : 1.5))
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .accessibilityIdentifier("board-receiver-\(id)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: – Board sections

    @ViewBuilder
    private func boardSection(_ title: String, tasks: [CareTask], color: Color) -> some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(title, count: tasks.count, color: color)
                    .padding(.horizontal, 16)
                ForEach(tasks) { task in
                    taskCard(task)
                        .padding(.horizontal, 16)
                }
            }
        }
    }

    private func sectionHeader(_ title: String, count: Int, color: Color) -> some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title.uppercased())
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .tracking(0.7)
            Text("· \(count)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(color.opacity(0.65))
            Spacer()
        }
    }

    // MARK: – Task card

    private func taskCard(_ task: CareTask) -> some View {
        Button { selectedTask = task } label: {
            TaskRowView(task: task, onToggle: { Task { await toggle(task) } })
        }
        .buttonStyle(.plain)
        .id(task.id)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color(red: 0.85, green: 0.30, blue: 0.50), lineWidth: 2)
                .opacity(highlightedTaskId == task.id ? 1 : 0)
                .animation(.easeOut(duration: 0.3), value: highlightedTaskId)
        )
        .contextMenu { contextMenuItems(for: task) }
        .accessibilityIdentifier("task-card-\(task.id)")
        .accessibilityValue(task.status.label)
    }

    @ViewBuilder
    private func contextMenuItems(for task: CareTask) -> some View {
        Button { selectedTask = task } label: {
            Label(canEdit(task) ? "Edit task" : "View task",
                  systemImage: canEdit(task) ? "pencil" : "eye")
        }

        if canSkip(task) {
            Button { Task { await setStatus(task, .skipped) } } label: {
                Label("Skip task", systemImage: "forward.fill")
            }
        }

        if task.status == .done || task.status == .skipped {
            Button { Task { await setStatus(task, .pending) } } label: {
                Label("Mark as pending", systemImage: "arrow.uturn.backward")
            }
        }

        if canAssign(task) && task.assigneeId != nil {
            Button { selectedTask = task } label: {
                Label("Reassign", systemImage: "person.2.badge.gearshape")
            }
        }

        if canDelete(task) {
            Divider()
            Button(role: .destructive) { Task { await deleteTask(task) } } label: {
                Label("Delete task", systemImage: "trash")
            }
        }
    }

    // MARK: – Empty state

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.trianglebadge.exclamationmark")
                .font(.system(size: 40))
                .foregroundStyle(teal.opacity(0.5))
            Text("No tasks yet")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(dark)
            Text("Tap + to add a task.")
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.04), radius: 6, x: 0, y: 2)
    }

    // MARK: – Task data sections

    private var filteredTasks: [CareTask] {
        guard selectedRecipient != "all" else { return tasks }
        return tasks.filter { $0.recipientId == selectedRecipient }
    }

    private var activeTasks: [CareTask] {
        PlannerOrder.open(filteredTasks)
    }

    private var overdueSection: [CareTask] {
        activeTasks.filter { ($0.dueAt ?? .distantFuture) < now }
    }

    private var todaySection: [CareTask] {
        activeTasks.filter { task in
            guard let due = task.dueAt else { return false }
            return due >= now && Calendar.current.isDate(due, inSameDayAs: now)
        }
    }

    private var upcomingSection: [CareTask] {
        activeTasks.filter { task in
            guard let due = task.dueAt else { return false }
            return due >= now && !Calendar.current.isDate(due, inSameDayAs: now)
        }
    }

    private var noDateSection: [CareTask] {
        activeTasks
            .filter { $0.dueAt == nil }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private var completedSection: [CareTask] {
        filteredTasks
            .filter { $0.status == .done || $0.status == .skipped }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    // MARK: – Role-based permissions

    private var userId:  String { appState.currentUser?.id ?? "" }
    private var isAdmin: Bool   { appState.userRole == .admin }

    private func canEdit(_ task: CareTask) -> Bool {
        detailPresentation(for: task).permissions.canEdit
    }

    private func canSkip(_ task: CareTask) -> Bool {
        detailPresentation(for: task).permissions.canSkip
    }

    private func canAssign(_ task: CareTask) -> Bool {
        detailPresentation(for: task).permissions.canAssign
    }

    private func canDelete(_ task: CareTask) -> Bool {
        detailPresentation(for: task).permissions.canDelete
    }

    private func detailPresentation(for task: CareTask) -> TaskDetailPresentation {
        TaskWorkflowPolicy.detailPresentation(
            for: task,
            currentUserId: userId,
            role: appState.userRole,
            selectedRecipient: taskRecipient(for: task)
        )
    }

    private func taskRecipient(for task: CareTask) -> CareRecipient? {
        if let recipient = task.recipient { return recipient }
        return appState.activeCircle?.recipients?.first(where: { $0.id == task.recipientId })
    }

    // MARK: – Data operations

    @MainActor
    private func loadTasks() async {
        let scope = context
        let token = UUID()
        loadToken = token
        loading = true
        error = nil
        guard let circle = appState.activeCircle else {
            tasks = []; loading = false; return
        }
        do {
            let result: [CareTask]
            if let seeded = circle.tasks, UITestScenario.current != nil {
                result = seeded
            } else {
                result = try await APIClient.shared.fetchTasks(circleId: circle.id)
            }
            guard context == scope, loadToken == token else { return }
            tasks = result.filter { $0.circleId == circle.id }
            if let selected = selectedTask, !tasks.contains(where: { $0.id == selected.id }) {
                selectedTask = nil
            }
            if selectedRecipient != "all", !receivers.contains(where: { $0.id == selectedRecipient }) {
                selectedRecipient = "all"
            }
        } catch {
            guard context == scope, loadToken == token else { return }
            tasks = []
            selectedTask = nil
            self.error = "Couldn’t refresh the task board."
        }
        loading = false
        syncDeepLink()
    }

    private func toggle(_ task: CareTask) async {
        guard let circleId = appState.activeCircle?.id else { return }
        guard task.canToggleCompletion else { return }
        let next: TaskStatus = task.status == .done ? .pending : .done
        if UITestScenario.current != nil {
            applyUITestTaskStatus(task, next)
            return
        }
        if let updated = try? await APIClient.shared.updateTaskStatus(
            circleId: circleId, taskId: task.id, status: next
        ) { updateInList(updated) }
    }

    private func setStatus(_ task: CareTask, _ status: TaskStatus) async {
        guard let circleId = appState.activeCircle?.id else { return }
        if let updated = try? await APIClient.shared.updateTaskStatus(
            circleId: circleId, taskId: task.id, status: status
        ) { updateInList(updated) }
    }

    private func deleteTask(_ task: CareTask) async {
        guard let circleId = appState.activeCircle?.id else { return }
        do {
            try await APIClient.shared.deleteTask(circleId: circleId, taskId: task.id)
            removeFromList(task)
        } catch {
            if circleId == appState.activeCircle?.id { await loadTasks() }
        }
    }

    private func updateInList(_ task: CareTask) {
        tasks = tasks.map { $0.id == task.id ? task : $0 }
    }

    private func applyUITestTaskStatus(_ task: CareTask, _ status: TaskStatus) {
        let updated = task.withUpdatedStatus(
            status,
            completedAt: status == .done ? Date() : nil,
            completedBy: status == .done ? appState.currentUser : nil
        )
        tasks = tasks.map { $0.id == task.id ? updated : $0 }

        if status == .done, let nextOccurrence = makeNextUITestOccurrence(after: updated) {
            tasks.insert(nextOccurrence, at: 0)
        }

        if var circle = appState.activeCircle {
            circle.tasks = tasks
            appState.activeCircle = circle
        }
    }

    private func makeNextUITestOccurrence(after task: CareTask) -> CareTask? {
        guard let recurrence = task.recurrence,
              let dueAt = task.dueAt,
              let nextDueAt = nextDueDate(after: dueAt, recurrence: recurrence)
        else { return nil }

        return CareTask(
            id: "ui-task-\(UUID().uuidString)",
            title: task.title,
            notes: task.notes,
            dueAt: nextDueAt,
            status: .pending,
            priority: task.priority,
            recurrenceFrequency: task.recurrenceFrequency,
            recurrenceInterval: task.recurrenceInterval,
            recurrenceWeekdays: task.recurrenceWeekdays,
            recurrenceEndsAt: task.recurrenceEndsAt,
            seriesId: task.seriesId ?? "ui-series-\(UUID().uuidString)",
            completedAt: nil,
            archivedAt: nil,
            circleId: task.circleId,
            recipientId: task.recipientId,
            recipient: task.recipient,
            creatorId: task.creatorId,
            assigneeId: task.assigneeId,
            assignee: task.assignee,
            capabilities: task.capabilities
        )
    }

    private func nextDueDate(after date: Date, recurrence: TaskRecurrence) -> Date? {
        let calendar = Calendar.current
        let interval = max(1, recurrence.interval ?? 1)
        switch recurrence.frequency {
        case .daily, .custom:
            return calendar.date(byAdding: .day, value: interval, to: date)
        case .weekly:
            return calendar.date(byAdding: .weekOfYear, value: interval, to: date)
        case .monthly:
            return calendar.date(byAdding: .month, value: interval, to: date)
        case .none:
            return nil
        }
    }

    private func removeFromList(_ task: CareTask) {
        tasks.removeAll { $0.id == task.id }
    }

    private func syncDeepLink() {
        guard !loading, error == nil, let id = appState.pendingTaskId,
              appState.pendingTaskCircleId == nil || appState.pendingTaskCircleId == appState.activeCircle?.id,
              let task = tasks.first(where: { $0.id == id }) else { return }
        guard task.circleId == appState.activeCircle?.id else { return }
        weekMode = false
        focusedDay = nil
        selectedRecipient = multipleRecipients ? task.recipientId ?? "all" : "all"
        highlightedTaskId = task.id
        appState.consumePendingTask()
    }
}
