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
    private enum Mode: Hashable { case list, week, visits }
    @Environment(\.dynamicTypeSize) private var typeSize
    private let isPlanTab: Bool
    @State private var mode: Mode = .list
    @State private var weekOffset = 0
    @State private var focusedDay: Date?
    @State private var now = Date()
    @State private var loadToken = UUID()
    @State private var chooseRecipient = false
    @State private var creationReceiver: CareRecipient?
    private let minute = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    @State private var launchNewTask = false

    init(initialRecipientID: String? = nil, launch: PlannerLink? = nil, isPlanTab: Bool = false) {
        self.isPlanTab = isPlanTab
        _mode = State(initialValue: (launch == .week || launch == .today) ? .week : .list)
        _focusedDay = State(initialValue: launch == .today ? Calendar.current.startOfDay(for: Date()) : nil)
        _launchNewTask = State(initialValue: launch == .newTask)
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
            VStack(spacing: 8) {
                boardControls
                if mode == .visits {
                    // Visits owns its list and editor. Keep them mounted during task refreshes.
                    AppointmentView(tasks: filteredTasks, receiverID: selectedRecipient == "all" ? nil : selectedRecipient)
                        .scrollContentBackground(.hidden)
                } else if loading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    boardScrollView
                        .id(mode) // Start the week at its calendar, regardless of list position.
                }
            }
            .background(CareTheme.background.ignoresSafeArea())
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
        .onReceive(NotificationCenter.default.publisher(for: PlannerActions.changed)) { note in
            if note.object as? String == appState.activeCircle?.id { Task { await loadTasks() } }
        }
        .onChange(of: tasks) { rows in
            syncDeepLink()
            guard let user = appState.currentUser, let circle = appState.activeCircle, error == nil else { return }
            Task { await PlannerActions.refresh(user.id, circle.id, appState.userRole, tasks: rows) }
        }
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
            mode = .list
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
        ToolbarItemGroup(placement: .topBarLeading) {
            if !isPlanTab {
                Button { appState.clearActiveCircleSelection() } label: {
                    Label("Choose a circle", systemImage: "square.grid.2x2")
                }
                .accessibilityIdentifier("task-board-back-to-dashboard-button")
            }
            Menu {
                Button { showMembers = true } label: {
                    Label("People and access", systemImage: "person.2")
                }
                .accessibilityIdentifier("task-board-people-access-button")
                if isAdmin {
                    Button { showSettings = true } label: {
                        Label("Circle settings", systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("task-board-settings-button")
                }
            } label: {
                Label("Circle options", systemImage: "ellipsis.circle")
            }
            .accessibilityIdentifier("task-board-options")
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            NavigationLink {
                HandoffInbox(tasks: tasks, onChange: { Task { await loadTasks() } })
            } label: {
                Label("Help requests", systemImage: "hand.raised")
            }
            .accessibilityLabel("Help requests")
            .disabled(loading || error != nil)
            if mode != .visits {
                Button { beginNewTask() } label: {
                    Label("Add task", systemImage: "plus")
                }
                .accessibilityIdentifier("add-task-button")
            }
        }
    }

    private var boardControls: some View {
        VStack(spacing: 6) {
            Picker("Task board view", selection: $mode) {
                Text("List").tag(Mode.list)
                Text("Week").tag(Mode.week)
                Text("Visits").tag(Mode.visits)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("task-board-mode")

            if multipleRecipients {
                if typeSize.isAccessibilitySize {
                    Menu {
                        Picker("Care receiver", selection: $selectedRecipient) {
                            Text("All").tag("all")
                            ForEach(receivers) { receiver in
                                Text(receiver.name).tag(receiver.id)
                            }
                        }
                    } label: {
                        let selected = receivers.first { $0.id == selectedRecipient }
                        Label(selected?.name ?? "All", systemImage: "person.2")
                            .padding(.trailing, 46)
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .overlay(alignment: .trailing) {
                                Image(systemName: "chevron.down").accessibilityHidden(true)
                            }
                    }
                    .accessibilityHint("Filter by care receiver")
                    .accessibilityIdentifier("board-receiver-menu")
                    .tint(CareTheme.accent)
                } else {
                    recipientFilterRow
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    // MARK: – Board scroll view

    private var boardScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if let err = error {
                        VStack(alignment: .leading) {
                            Text(err).font(.footnote).foregroundStyle(CareTheme.warning)
                            Button("Retry") { Task { await loadTasks() } }.frame(minHeight: 44)
                        }.padding(.horizontal, 16)
                    } else if mode == .week {
                        weekAgenda
                    } else if filteredTasks.isEmpty {
                        emptyStateView.padding(.horizontal, 16)
                    } else {
                        boardSection("Overdue", tasks: overdueSection, color: CareTheme.warning)
                        boardSection("Today", tasks: todaySection, color: CareTheme.accent)
                        boardSection("Upcoming", tasks: upcomingSection, color: CareTheme.accent)
                        boardSection("Anytime", tasks: noDateSection, color: .secondary)
                        boardSection("Done and skipped", tasks: completedSection, color: .secondary)
                    }
                }
                .padding(.vertical, 8)
            }
            .accessibilityIdentifier("task-board-screen")
            .refreshable { await loadTasks() }
            .task(id: highlightedTaskId) {
                guard let id = highlightedTaskId else { return }
                withAnimation { proxy.scrollTo(id, anchor: .center) }
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled && highlightedTaskId == id { highlightedTaskId = nil }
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
        let overdue = overdueSection.count
        return VStack(alignment: .leading, spacing: 6) {
            weekNavigator(dates)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(dates.indices, id: \.self) { index in
                        let day = dates[index]
                        dayButton(day, count: rows[day]?.count ?? 0)
                            .accessibilityIdentifier("board-week-day-\(index)")
                    }
                }
                .padding(.horizontal, 16)
            }
            .accessibilityIdentifier("board-week-agenda")

            if overdue > 0 {
                Button {
                    focusedDay = nil
                    mode = .list
                } label: {
                    Label("\(overdue) overdue · View in List", systemImage: "exclamationmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .tint(CareTheme.warning)
                .padding(.horizontal, 16)
                .accessibilityIdentifier("board-overdue-list")
            }
            if visible.allSatisfy({ rows[$0] == nil }) {
                Text(focusedDay == nil ? "No upcoming tasks this week." : "No upcoming tasks this day.")
                    .foregroundStyle(.secondary).padding(.horizontal, 16)
            }
            ForEach(visible, id: \.self) { day in
                boardSection(dayTitle(day), tasks: rows[day] ?? [], color: CareTheme.accent)
            }
        }
    }

    private func dayTitle(_ day: Date) -> String {
        let today = Calendar.current.isDate(day, inSameDayAs: now)
        if typeSize.isAccessibilitySize {
            return today ? "Today" : day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        let date = day.formatted(date: .complete, time: .omitted)
        return today ? "Today · \(date)" : date
    }

    private func weekTitle(from first: Date, through last: Date) -> String {
        let formatter = DateIntervalFormatter()
        formatter.dateStyle = typeSize.isAccessibilitySize ? .short : .medium
        formatter.timeStyle = .none
        return formatter.string(from: first, to: last)
    }

    private func weekNavigator(_ dates: [Date]) -> some View {
        HStack {
            Button { moveWeek(-1) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Previous week").accessibilityIdentifier("board-week-previous")
            Spacer(minLength: 4)
            Button { weekOffset = 0; focusedDay = nil } label: {
                if let first = dates.first, let last = dates.last {
                    Text(weekTitle(from: first, through: last))
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .accessibilityHint("Show this week")
            .accessibilityIdentifier("board-all-dates")
            Spacer(minLength: 4)
            Button { moveWeek(1) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(Rectangle())
            }.accessibilityLabel("Next week").accessibilityIdentifier("board-week-next")
        }
        .tint(CareTheme.accent)
        .padding(.horizontal, 16)
    }

    private func dayButton(_ day: Date, count: Int) -> some View {
        let selected = day == focusedDay
        let today = Calendar.current.isDate(day, inSameDayAs: now)
        return Button { focusedDay = selected ? nil : day } label: {
            VStack(spacing: 4) {
                Text(today ? "Today" : day.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.caption.weight(.semibold))
                Text(day.formatted(.dateTime.day()))
                    .font(.title3.bold())
                HStack(spacing: 3) {
                    if selected { Image(systemName: "checkmark") }
                    Text("\(count)")
                }
                .font(.caption.weight(.semibold))
            }
            .monospacedDigit()
            .padding(.horizontal, 4)
            .padding(.vertical, 8)
            .frame(minWidth: 44, minHeight: 64)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .background(selected ? CareTheme.fill : CareTheme.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                if today {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(CareTheme.accent, lineWidth: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityValue("\(count) upcoming")
        .accessibilityHint(selected ? "Show the whole week" : "Show this day")
        .accessibilityAddTraits(selected ? .isSelected : [])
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
            HStack(spacing: 6) {
                if active { Image(systemName: "checkmark") }
                Text(label)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(active ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minWidth: 44, minHeight: 44)
            .background(active ? CareTheme.fill : CareTheme.card, in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("board-receiver-\(id)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: – Board sections

    @ViewBuilder
    private func boardSection(_ title: String, tasks: [CareTask], color: Color) -> some View {
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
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
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(count)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) {
            Capsule().fill(color).frame(width: 4)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: – Task card

    private func taskCard(_ task: CareTask) -> some View {
        TaskRowView(task: task, onToggle: { Task { await toggle(task) } }, onOpen: { selectedTask = task })
            .id(task.id)
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(CareTheme.accent, lineWidth: 2)
                    .opacity(highlightedTaskId == task.id ? 1 : 0)
                    .animation(.easeOut(duration: 0.3), value: highlightedTaskId)
                    .allowsHitTesting(false)
            )
            .contextMenu { contextMenuItems(for: task) }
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
            Image(systemName: "checklist")
                .font(.largeTitle)
                .foregroundStyle(CareTheme.accent)
            Text("No tasks yet")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text("Add the first task for this care circle. You can assign it after someone joins.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
        .background(CareTheme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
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
        if launchNewTask, error == nil, appState.userRole != .recipient {
            launchNewTask = false
            beginNewTask()
        }
        syncDeepLink()
    }

    private func toggle(_ task: CareTask) async {
        guard task.canToggleCompletion else { return }
        let closed = task.status == .done || task.status == .skipped
        await setStatus(task, closed ? .pending : .done)
    }

    private func setStatus(_ task: CareTask, _ status: TaskStatus) async {
        guard let circleId = appState.activeCircle?.id else { return }
        if UITestScenario.current != nil {
            applyUITestTaskStatus(task, status)
            return
        }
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
        mode = .list
        focusedDay = nil
        selectedRecipient = multipleRecipients ? task.recipientId ?? "all" : "all"
        highlightedTaskId = task.id
        appState.consumePendingTask()
    }
}
