import SwiftUI

struct TaskDetailView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var task: CareTask
    let onUpdate: (CareTask) -> Void
    let onDelete: () -> Void

    // MARK: – Shared fields (mirrors NewTaskView)
    @State private var title      = ""
    @State private var notes      = ""
    @State private var priority   = TaskPriority.normal
    @State private var assigneeId: String?
    @State private var recipientId = ""

    // MARK: – Task mode
    @State private var taskMode: TaskScheduleMode = .once

    // MARK: – One-time due
    @State private var hasDue            = false
    @State private var dueDate           = Calendar.current.startOfDay(for: Date())
    @State private var dueTime           = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()

    // MARK: – Repeating schedule
    @State private var freq             = TaskRecurrenceFrequency.daily
    @State private var customInterval   = 2
    @State private var weekdays         = Set<TaskWeekday>()
    @State private var recurrenceHasEnd = false
    @State private var endsAt           = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()

    // MARK: – Repeating start + time
    @State private var startDate           = Calendar.current.startOfDay(for: Date())
    @State private var startTime           = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()

    // MARK: – Status + meta
    @State private var status = TaskStatus.pending
    @State private var loading              = false
    @State private var error:               String?
    @State private var isEditing            = false
    @State private var showDeleteAlert      = false
    @State private var showSeriesScopeDialog = false
    @State private var paywallRecipient: CareRecipient?
    @State private var upgradeRequestRecipientIds = Set<String>()
    @State private var snoozingMinutes: Int?
    @State private var snoozeMessage: String?
    @State private var showComments = false

    init(task: CareTask, onUpdate: @escaping (CareTask) -> Void, onDelete: @escaping () -> Void) {
        _task       = State(initialValue: task)
        self.onUpdate = onUpdate
        self.onDelete = onDelete

        let existingDue = task.dueAt ?? Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
        let calDate     = Calendar.current.startOfDay(for: existingDue)
        let isRepeating = task.recurrence != nil
        let existingFreq = task.recurrence?.frequency ?? .daily
        let safeFreq    = existingFreq == .none ? .daily : existingFreq

        _title           = State(initialValue: task.title)
        _notes           = State(initialValue: task.notes ?? "")
        _priority        = State(initialValue: task.priority)
        _assigneeId      = State(initialValue: task.assigneeId)
        _recipientId     = State(initialValue: task.recipientId ?? "")
        _taskMode        = State(initialValue: isRepeating ? .repeating : .once)
        _status          = State(initialValue: task.status)

        // One-time
        _hasDue          = State(initialValue: task.dueAt != nil && !isRepeating)
        _dueDate         = State(initialValue: calDate)
        _dueTime         = State(initialValue: existingDue)

        // Repeating
        _freq            = State(initialValue: safeFreq)
        _customInterval  = State(initialValue: max(2, task.recurrence?.interval ?? 2))
        _weekdays        = State(initialValue: Set(task.recurrence?.normalizedWeekdays ?? []))
        _recurrenceHasEnd = State(initialValue: task.recurrence?.endsAt != nil)
        _endsAt          = State(initialValue: task.recurrence?.endsAt ?? Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date())
        _startDate       = State(initialValue: calDate)
        _startTime       = State(initialValue: existingDue)
    }

    // MARK: – Permissions
    private var userId:   String { appState.currentUser?.id ?? "" }
    private var circleId: String { appState.activeCircle?.id ?? "" }
    private var isAdmin:  Bool   { appState.userRole == .admin }
    private var detailPresentation: TaskDetailPresentation {
        TaskWorkflowPolicy.detailPresentation(
            for: task,
            currentUserId: userId,
            role: appState.userRole,
            selectedRecipient: selectedRecipientModel,
            statusOverride: status
        )
    }
    private var canEdit:  Bool   { detailPresentation.permissions.canEdit }
    private var canChangeStatus: Bool { detailPresentation.permissions.canChangeStatus }
    private var canAssign: Bool { detailPresentation.permissions.canAssign }
    private var canChangeRecipient: Bool { detailPresentation.permissions.canChangeRecipient }
    private var canDelete: Bool { detailPresentation.permissions.canDelete }
    private var canSkip: Bool { detailPresentation.permissions.canSkip }
    private var canSnoozeReminder: Bool { detailPresentation.permissions.canSnoozeReminder }

    private var activeRecipients: [CareRecipient] {
        TaskWorkflowPolicy.activeRecipients(appState.activeCircle?.recipients ?? [])
    }

    private var selectedRecipientModel: CareRecipient? {
        let recipients = appState.activeCircle?.recipients ?? []
        return recipients.first(where: { $0.id == recipientId })
            ?? task.recipient
            ?? activeRecipients.first
    }

    private var recurrenceLocked: Bool {
        taskMode == .repeating && !ReceiverPremiumPolicy.supportsRecurringSchedules(for: selectedRecipientModel)
    }

    private var availableAssignees: [CircleMember] {
        TaskWorkflowPolicy.eligibleAssigneeMembers(
            for: selectedRecipientModel,
            members: appState.activeCircle?.members ?? [],
            isOrganizer: isAdmin,
            currentUserId: userId
        )
    }

    // MARK: – Design tokens (mirrors NewTaskView)
    private let teal = CareTheme.accent
    private let bg   = CareTheme.background
    private let card = CareTheme.card

    // MARK: – Body

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 10) {
                if isEditing { titleCard } else { taskSummary }
                if isTaskBlocked {
                    blockedTaskCard
                } else if shouldShowUrgencyCard {
                    urgencyCard
                }
                if let error {
                    Text(error)
                        .font(.footnote).foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if canEditContent {
                    editingFields
                } else if !isTaskBlocked {
                    if canChangeStatus { statusCard }
                    if canSnoozeReminder && !hasStatusChange { snoozeCard }
                }

                if !isEditing && !hasStatusChange && !isTaskBlocked && appState.userRole != .recipient &&
                    task.recurrenceFrequency == .none && task.seriesId == nil &&
                    task.assigneeId != nil && task.status != .done && task.status != .skipped {
                    NavigationLink {
                        HandoffView(task: task) {
                            Task {
                                do {
                                    let rows = try await APIClient.shared.fetchTasks(circleId: task.circleId)
                                    guard let current = rows.first(where: { $0.id == task.id }) else {
                                        dismiss()
                                        return
                                    }
                                    status = current.status
                                    assigneeId = current.assigneeId
                                    task = current
                                    onUpdate(current)
                                } catch { dismiss() }
                            }
                        }
                    } label: {
                        Label("Help and coverage", systemImage: "person.2")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(card, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .tint(teal)
                    .accessibilityIdentifier("task-detail-handoff-link")
                }
                if !isEditing {
                    if !isTaskBlocked && detailPresentation.permissions.canComment { commentsLink }
                    if let notes = task.notes, !notes.isEmpty {
                        TaskFormCard {
                            Text(notes).font(.body).textSelection(.enabled).padding(14)
                        }
                    }
                    if recurrenceLocked && !isTaskBlocked { premiumLockCard }
                    if !isTaskBlocked && canDelete { deleteButton }
                }
                Spacer(minLength: 32)
            }
            .padding(.top, 14)
            .padding(.horizontal, 16)
        }
        .accessibilityIdentifier("task-detail-screen")
        .scrollDismissesKeyboard(.interactively)
        .background(bg.ignoresSafeArea())
        .navigationTitle(isEditing ? "Edit task" : "Task details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if loading {
                    ProgressView().scaleEffect(0.8)
                } else if isEditing || hasStatusChange {
                    Button("Save") { handleSaveTapped() }
                        .fontWeight(.semibold)
                        .disabled(cannotSave)
                        .accessibilityIdentifier("task-detail-save-button")
                } else if canEdit && !isTaskBlocked {
                    Button("Edit") { isEditing = true }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("task-detail-edit-button")
                } else {
                    EmptyView()
                }
            }
        }
        .onChange(of: freq)      { _ in seedWeekdayIfNeeded() }
        .onChange(of: startDate) { _ in seedWeekdayIfNeeded() }
        .onChange(of: recipientId) { _ in syncAssigneeSelection() }
        .sheet(item: $paywallRecipient) { recipient in
            PaywallView(circleId: circleId, recipient: recipient)
                .environmentObject(appState)
        }
        .sheet(isPresented: $showComments) {
            NavigationStack {
                TaskCommentsView(task: task).environmentObject(appState)
            }
        }
        .alert("Delete this task?", isPresented: $showDeleteAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { Task { await performDelete() } }
        } message: {
            Text("This removes the task from the care circle.")
        }
        .confirmationDialog(
            "Apply changes to",
            isPresented: $showSeriesScopeDialog,
            titleVisibility: .visible
        ) {
            Button("This occurrence only") { Task { await save(seriesScope: .occurrence) } }
            Button("Whole series")          { Task { await save(seriesScope: .series) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Update only this task occurrence, or apply changes to the whole recurring series.")
        }
    }

    // MARK: – Task summary and editor

    private var taskSummary: some View {
        TaskFormCard {
            VStack(alignment: .leading, spacing: 7) {
                Text(task.title)
                    .font(.title3.bold())
                    .accessibilityIdentifier("task-detail-title")
                if let due = task.dueAt {
                    Label(due.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                        .foregroundStyle(shouldShowUrgencyCard ? urgencyColor : teal)
                } else {
                    Label("No due date", systemImage: "calendar")
                }
                if let recurrence = task.recurrence {
                    Label(recurrence.summary, systemImage: "repeat")
                    if let end = recurrence.endsAt {
                        Text("Ends \(end.formatted(date: .abbreviated, time: .omitted))")
                    }
                }
                if let name = task.recipient?.name ?? activeRecipients.first(where: { $0.id == task.recipientId })?.name {
                    Label("For \(name)", systemImage: "person")
                }
                if let owner = task.assignee?.name ?? availableAssignees.first(where: { $0.userId == task.assigneeId })?.user?.name {
                    Label("Assigned to \(owner)", systemImage: "person.crop.circle.badge.checkmark")
                } else {
                    Label(task.assigneeId == nil ? "Unassigned" : "Assigned", systemImage: "person.crop.circle")
                }
                if !canChangeStatus || isTaskBlocked {
                    Text(status.label).fontWeight(.semibold)
                    if status == .done, let name = task.completedBy?.name {
                        Text("Completed by \(name)")
                    }
                }
                if task.priority != .normal {
                    Label("\(task.priority.label) priority", systemImage: "flag.fill")
                        .foregroundStyle(task.priority == .low ? teal : CareTheme.warning)
                }
            }
            .font(.subheadline)
            .padding(14)
        }
    }

    @ViewBuilder private var editingFields: some View {
        TaskModeControl(mode: $taskMode)
        if taskMode == .once {
            TaskDueFields(hasDue: $hasDue, day: $dueDate, time: $dueTime)
        } else if recurrenceLocked {
            premiumLockCard
        } else {
            TaskRepeatFields(
                frequency: $freq, interval: $customInterval, weekdays: $weekdays,
                start: $startDate, time: $startTime, hasEnd: $recurrenceHasEnd, end: $endsAt
            )
        }
        if activeRecipients.count != 1 { recipientCard.disabled(!canChangeRecipient) }
        if canAssign && !availableAssignees.isEmpty { assigneeCard }
        TaskExtraFields(priority: $priority, notes: $notes)
    }

    private var titleCard: some View {
        TextField("Task title", text: $title)
            .font(.system(size: 18, weight: .semibold, design: .rounded))
            .padding(.horizontal, 16).padding(.vertical, 15)
            .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .disabled(!canEditContent)
            .accessibilityIdentifier("task-detail-title-field")
    }

    private var blockedTaskCard: some View {
        TaskFormCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.trianglebadge.exclamationmark.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(CareTheme.warning)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Task actions are blocked")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text(detailPresentation.blockedReason ?? "This task cannot be changed right now.")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
        }
        .accessibilityIdentifier("task-detail-blocked-card")
    }

    private var urgencyCard: some View {
        TaskFormCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: urgencyIcon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(urgencyColor)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 5) {
                    Text(urgencyTitle)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text(urgencyMessage)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
        }
        .accessibilityIdentifier("task-detail-urgency-card")
    }

    private var snoozeCard: some View {
        TaskFormCard {
            HStack(spacing: 10) {
                Image(systemName: "bell.badge.clock.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(teal)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Need more time?")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text(snoozeMessage ?? "Snooze this reminder and delay escalation.")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("snooze-status-message")
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            HStack(spacing: 8) {
                snoozeButton(label: "15 min", minutes: 15)
                snoozeButton(label: "1 hour", minutes: 60)
                snoozeButton(label: "Tomorrow", minutes: 1440)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }

    private func snoozeButton(label: String, minutes: Int) -> some View {
        Button {
            Task { await snoozeReminder(minutes: minutes) }
        } label: {
            HStack(spacing: 6) {
                if snoozingMinutes == minutes {
                    ProgressView().scaleEffect(0.75)
                }
                Text(label)
            }
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .background(CareTheme.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .disabled(snoozingMinutes != nil)
        .accessibilityIdentifier("snooze-\(minutes)-button")
    }

    // MARK: – Status card (TaskDetailView-only)

    private var statusCard: some View {
        TaskFormCard {
            sectionLabel(hasStatusChange ? "Save to update status" : "Status")
            HStack(spacing: 4) {
                statusChip(.done, icon: "checkmark.circle.fill")
                statusChip(.inProgress, icon: "circle.dotted")
                statusChip(.pending, icon: "circle")
                if canSkip { statusChip(.skipped, icon: "forward.circle.fill") }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, status == .done && task.completedBy != nil ? 6 : 14)
            if status == .done, let doer = task.completedBy?.name {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Completed by \(doer)")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                }
                .foregroundStyle(teal)
                .padding(.bottom, 14)
            }
        }
    }

    private func statusChip(_ s: TaskStatus, icon: String) -> some View {
        let active = status == s
        return Button { withAnimation { status = s } } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                Text(s.label).font(.caption.weight(.semibold))
            }
                .multilineTextAlignment(.center)
                .foregroundStyle(active ? Color.white : teal)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(active ? CareTheme.fill : teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("task-detail-status-\(s.rawValue.lowercased())")
        .accessibilityValue(active ? "Selected" : "Not selected")
    }

    // MARK: – Recipient card

    @ViewBuilder
    private var recipientCard: some View {
        if !activeRecipients.isEmpty {
            TaskFormCard {
                HStack {
                    Label("For", systemImage: "person.fill")
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                    Spacer()
                    Picker("Care receiver", selection: $recipientId) {
                        ForEach(activeRecipients) { r in Text(r.name).tag(r.id) }
                    }
                    .labelsHidden().tint(teal)
                }
                .padding(.horizontal, 16).padding(.vertical, 7)
            }
        }
    }

    private var premiumLockCard: some View {
        TaskFormCard {
            VStack(alignment: .leading, spacing: 10) {
                sectionLabel("Repeating Schedules")
                VStack(alignment: .leading, spacing: 8) {
                    Text(lockedRecurringTitle)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                    Text(lockedRecurringDetail)
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, selectedRecipientModel != nil ? 0 : 14)

                if isAdmin, let recipient = selectedRecipientModel {
                    Button {
                        paywallRecipient = recipient
                    } label: {
                        Label("Unlock Premium for \(recipient.name)", systemImage: "crown.fill")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(red: 0.55, green: 0.22, blue: 0.97))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                    .accessibilityIdentifier("task-detail-recurring-upgrade-button")
                } else if let recipient = selectedRecipientModel {
                    caregiverUpgradeRequestButton(for: recipient)
                }
            }
        }
    }

    private func caregiverUpgradeRequestButton(for recipient: CareRecipient) -> some View {
        Button {
            Task { await requestUpgrade(for: recipient) }
        } label: {
            Label(upgradeRequestRecipientIds.contains(recipient.id) ? "Request sent" : "Ask organizer to upgrade", systemImage: "paperplane.fill")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
        }
        .buttonStyle(.bordered)
        .tint(teal)
        .disabled(upgradeRequestRecipientIds.contains(recipient.id))
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .accessibilityIdentifier("task-detail-recurring-request-upgrade-button")
    }

    // MARK: – Assignee card — mirrors NewTaskView

    private var assigneeCard: some View {
        TaskFormCard {
            HStack {
                Label("Assign to", systemImage: "person.2.fill")
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                Spacer()
                Picker("Assign to", selection: Binding(
                    get: { assigneeId ?? "" },
                    set: { assigneeId = $0.isEmpty ? nil : $0 }
                )) {
                    ForEach(availableAssignees) { m in
                        Text(m.role == .recipient
                             ? "\(m.user?.name ?? "Unknown") (Care Receiver)"
                             : m.user?.name ?? "Unknown")
                            .tag(m.userId)
                    }
                }
                .labelsHidden().tint(teal)
            }
            .padding(.horizontal, 16).padding(.vertical, 7)
        }
    }

    // MARK: – Comments link

    private var commentsLink: some View {
        Button {
            showComments = true
        } label: {
            HStack {
                Label("Comments", systemImage: "bubble.left.and.bubble.right")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(teal)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(CareTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.04), radius: 5, x: 0, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("task-detail-comments-link")
    }

    // MARK: – Delete button

    private var deleteButton: some View {
        Button {
            showDeleteAlert = true
        } label: {
            Label("Delete Task", systemImage: "trash")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(loading)
        .accessibilityIdentifier("task-detail-delete-button")
    }

    // MARK: – Reusable sub-components (matches NewTaskView)

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary).textCase(.uppercase).tracking(0.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
    }

    // MARK: – Save logic

    private var cannotSave: Bool {
        loading
        || isTaskBlocked
        || (isEditing && (
            title.trimmingCharacters(in: .whitespaces).isEmpty
            || recipientId.isEmpty
            || (canAssign && assigneeId == nil)
            || recurrenceLocked
        ))
    }

    private var computedDueAt: Date? {
        guard isEditing else { return task.dueAt }
        switch taskMode {
        case .once:
            guard hasDue else { return nil }
            return Calendar.current.date(
                bySettingHour:   Calendar.current.component(.hour,   from: dueTime),
                minute:          Calendar.current.component(.minute, from: dueTime),
                second:          0, of: dueDate
            )
        case .repeating:
            return Calendar.current.date(
                bySettingHour:   Calendar.current.component(.hour,   from: startTime),
                minute:          Calendar.current.component(.minute, from: startTime),
                second:          0, of: startDate
            )
        }
    }

    private var computedRecurrence: TaskRecurrence? {
        guard isEditing else { return task.recurrence }
        guard taskMode == .repeating else { return nil }
        let resolvedWeekdays = freq == .weekly ? normalizedWeekdays : []
        let resolvedInterval = freq == .custom  ? customInterval    : 1
        return TaskRecurrence(
            frequency: freq,
            interval:  resolvedInterval,
            weekdays:  resolvedWeekdays,
            endsAt:    recurrenceHasEnd ? endsAt : nil
        )
    }

    private var normalizedWeekdays: [String] {
        let sorted = weekdays.sorted { $0.sortOrder < $1.sortOrder }
        if !sorted.isEmpty { return sorted.map(\.rawValue) }
        return [TaskWeekday.from(date: startDate).rawValue]
    }

    private func seedWeekdayIfNeeded() {
        guard taskMode == .repeating, freq == .weekly, weekdays.isEmpty else { return }
        weekdays = [TaskWeekday.from(date: startDate)]
    }

    private func syncAssigneeSelection() {
        guard canAssign else { return }
        let currentIds = Set(availableAssignees.map(\.userId))
        if let assigneeId, currentIds.contains(assigneeId) {
            return
        }
        self.assigneeId = TaskWorkflowPolicy.defaultAssigneeId(
            for: selectedRecipientModel,
            members: appState.activeCircle?.members ?? [],
            isOrganizer: isAdmin,
            currentUserId: userId
        )
    }

    private var lockedRecurringTitle: String {
        if let recipient = selectedRecipientModel {
            return "Recurring schedules are premium for \(recipient.name)"
        }
        return "Recurring schedules require premium"
    }

    private var lockedRecurringDetail: String {
        selectedRecipientModel?.premiumStatusDetail
            ?? "Select a premium care receiver to keep repeating routines enabled."
    }

    private func requestUpgrade(for recipient: CareRecipient) async {
        if UITestScenario.current != nil {
            upgradeRequestRecipientIds.insert(recipient.id)
            return
        }
        do {
            _ = try await APIClient.shared.requestRecipientPremiumUpgrade(circleId: circleId, recipientId: recipient.id)
            upgradeRequestRecipientIds.insert(recipient.id)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var hasChanges: Bool {
        title != task.title
        || notes != (task.notes ?? "")
        || computedDueAt != task.dueAt
        || priority != task.priority
        || assigneeId != task.assigneeId
        || recipientId != (task.recipientId ?? "")
        || computedRecurrence != task.recurrence
    }

    private var hasStatusChange: Bool {
        status != task.status
    }

    private var canEditContent: Bool {
        canEdit && isEditing && !isTaskBlocked
    }

    private var isTaskBlocked: Bool {
        detailPresentation.blockedReason != nil
    }

    private var shouldShowUrgencyCard: Bool {
        detailPresentation.displayState == .overdue || detailPresentation.displayState == .escalated
    }

    private var urgencyIcon: String {
        detailPresentation.displayState == .escalated ? "exclamationmark.octagon.fill" : "clock.badge.exclamationmark.fill"
    }

    private var urgencyColor: Color {
        detailPresentation.displayState == .escalated ? .red : CareTheme.warning
    }

    private var urgencyTitle: String {
        detailPresentation.displayState == .escalated ? "Escalation active" : "Task is overdue"
    }

    private var urgencyMessage: String {
        switch detailPresentation.displayState {
        case .escalated:
            return "This task passed the escalation window. Mark it done, snooze it, or reassign it so the care team has a clear next step."
        case .overdue:
            return "This task is overdue but still inside the escalation window. Complete or snooze it before it escalates."
        default:
            return ""
        }
    }

    private var shouldPromptForSeriesScope: Bool {
        task.recurrence != nil && hasChanges && status == task.status
    }

    private func handleSaveTapped() {
        if shouldPromptForSeriesScope { showSeriesScopeDialog = true; return }
        Task { await save() }
    }

    private func save(seriesScope: TaskSeriesScope = .occurrence) async {
        loading = true; error = nil
        do {
            let updated = try await updateTask(seriesScope: seriesScope)
            task = updated; onUpdate(updated); dismiss()
        } catch { self.error = error.localizedDescription }
        loading = false
    }

    private func updateTask(seriesScope: TaskSeriesScope) async throws -> CareTask {
        if UITestScenario.current != nil {
            return updateUITestTask()
        }

        return try await APIClient.shared.updateTask(
            circleId:    circleId,
            taskId:      task.id,
            title:       title.trimmingCharacters(in: .whitespaces),
            notes:       notes.isEmpty ? nil : notes,
            dueAt:       computedDueAt,
            priority:    priority,
            status:      status,
            canAssign:   canAssign,
            assigneeId:  assigneeId,
            recipientId: recipientId.isEmpty ? nil : recipientId,
            recurrence:  computedRecurrence,
            seriesScope: seriesScope
        )
    }

    private func updateUITestTask() -> CareTask {
        var updated = CareTask(
            id: task.id,
            title: title.trimmingCharacters(in: .whitespaces),
            notes: notes.isEmpty ? nil : notes,
            dueAt: computedDueAt,
            status: status,
            priority: priority,
            recurrenceFrequency: computedRecurrence?.frequency ?? .none,
            recurrenceInterval: computedRecurrence?.interval,
            recurrenceWeekdays: computedRecurrence?.weekdays ?? [],
            recurrenceEndsAt: computedRecurrence?.endsAt,
            seriesId: computedRecurrence == nil ? nil : task.seriesId,
            completedAt: status == .done ? Date() : nil,
            completedById: status == .done ? appState.currentUser?.id : nil,
            completedBy: status == .done ? appState.currentUser : nil,
            archivedAt: task.archivedAt,
            circleId: task.circleId,
            recipientId: recipientId.isEmpty ? nil : recipientId,
            recipient: selectedRecipientModel,
            creatorId: task.creatorId,
            assigneeId: assigneeId,
            assignee: availableAssignees.first { $0.userId == assigneeId }?.user ?? task.assignee,
            capabilities: task.capabilities
        )

        if status != .done {
            updated = updated.withUpdatedStatus(status, completedAt: nil, completedBy: nil)
        }

        if var circle = appState.activeCircle {
            circle.tasks = (circle.tasks ?? []).map { $0.id == updated.id ? updated : $0 }
            appState.activeCircle = circle
        }

        return updated
    }

    private func snoozeReminder(minutes: Int) async {
        snoozingMinutes = minutes
        error = nil
        defer { snoozingMinutes = nil }

        if UITestScenario.current != nil {
            let until = Date().addingTimeInterval(TimeInterval(minutes * 60))
            snoozeMessage = snoozeStatusMessage(until: until)
            return
        }

        do {
            let result = try await APIClient.shared.snoozeReminder(circleId: circleId, taskId: task.id, minutes: minutes)
            if let until = result.snoozedUntil {
                snoozeMessage = snoozeStatusMessage(until: until)
            } else {
                snoozeMessage = "Snoozed for \(snoozeLabel(minutes: minutes))."
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func snoozeLabel(minutes: Int) -> String {
        switch minutes {
        case 15: return "15 minutes"
        case 60: return "1 hour"
        case 1440: return "tomorrow"
        default: return "\(minutes) minutes"
        }
    }

    private func snoozeStatusMessage(until: Date) -> String {
        "Reminder rescheduled until \(until.formatted(date: .omitted, time: .shortened)). Escalation is paused until then."
    }

    private func performDelete() async {
        loading = true
        do {
            if UITestScenario.current != nil {
                deleteUITestTask()
            } else {
                try await APIClient.shared.deleteTask(circleId: circleId, taskId: task.id)
            }
            onDelete(); dismiss()
        } catch { self.error = error.localizedDescription }
        loading = false
    }

    private func deleteUITestTask() {
        guard var circle = appState.activeCircle else { return }
        circle.tasks = (circle.tasks ?? []).filter { $0.id != task.id }
        appState.activeCircle = circle
    }
}
