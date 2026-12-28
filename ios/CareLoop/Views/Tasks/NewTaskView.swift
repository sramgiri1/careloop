import SwiftUI

struct NewTaskView: View {
    let plannerReview: Bool
    @State private var command = UUID().uuidString
    @State private var review: TaskReview?
    let circleId:   String
    let creatorId:  String
    let members:    [CircleMember]
    let recipients: [CareRecipient]
    let isAdmin:    Bool
    let onCreated:  (CareTask) -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    // MARK: – Shared fields
    @State private var title       = ""
    @State private var notes       = ""
    @State private var priority    = TaskPriority.normal
    @State private var assigneeId: String?
    @State private var recipientId: String

    // MARK: – Task mode
    @State private var taskMode: TaskScheduleMode = .once

    // MARK: – One-time due
    @State private var hasDue            = false
    @State private var dueDate           = Calendar.current.startOfDay(for: Date())
    @State private var dueTime           = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()

    // MARK: – Repeating schedule
    @State private var freq            = TaskRecurrenceFrequency.daily
    @State private var customInterval  = 2
    @State private var weekdays        = Set<TaskWeekday>()
    @State private var recurrenceHasEnd = false
    @State private var endsAt          = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()

    // MARK: – Repeating start + time
    @State private var startDate           = Calendar.current.startOfDay(for: Date())
    @State private var startTime           = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()

    @State private var loading = false
    @State private var error:  String?
    @State private var paywallRecipient: CareRecipient?
    @State private var upgradeRequestRecipientIds = Set<String>()

    init(circleId: String, creatorId: String, members: [CircleMember], recipients: [CareRecipient], isAdmin: Bool, plannerReview: Bool = false, onCreated: @escaping (CareTask) -> Void) {
        self.plannerReview = plannerReview
        self.circleId   = circleId
        self.creatorId  = creatorId
        self.members    = members
        self.recipients = recipients
        self.isAdmin    = isAdmin
        self.onCreated  = onCreated
        let activeRecipients = TaskWorkflowPolicy.activeRecipients(recipients)
        let initialRecipient = activeRecipients.first ?? recipients.first
        _recipientId = State(initialValue: initialRecipient?.id ?? "")
        _assigneeId = State(initialValue: TaskWorkflowPolicy.defaultAssigneeId(
            for: initialRecipient,
            members: members,
            isOrganizer: isAdmin,
            currentUserId: creatorId
        ))
    }

    // MARK: – Design tokens
    private let teal = CareTheme.accent
    private let bg   = CareTheme.background
    private let card = CareTheme.card

    // MARK: – Body

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    titleCard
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

                    if activeRecipients.count == 1, let chosen = activeRecipients.first {
                        LabeledContent("For", value: chosen.name)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 12)
                    } else {
                        recipientCard
                    }
                    if !activeRecipients.isEmpty && !availableAssignees.isEmpty { assigneeCard }
                    TaskExtraFields(priority: $priority, notes: $notes)
                    if let error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                    Spacer(minLength: 32)
                }
                .padding(.top, 14)
                .padding(.horizontal, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(bg.ignoresSafeArea())
            .navigationTitle("New Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if loading {
                        ProgressView().scaleEffect(0.8)
                    } else {
                        Button(plannerReview ? "Review" : "Add") {
                            Task { if plannerReview { await preview() } else { await save() } }
                        }
                            .fontWeight(.semibold)
                            .accessibilityIdentifier("new-task-submit-button")
                            .disabled(cannotSave)
                    }
                }
            }
            .alert(item: $review) { value in
                Alert(title: Text("Create circle task?"),
                      message: Text(title + "\n" + (selectedRecipientModel?.name ?? "") +
                        "\nTask and entered notes visible to " + value.audience.joined(separator: ", ") +
                        ". Access can change. The title may appear in circle activity and notifications. Your private question stays on this device."),
                      primaryButton: .default(Text("Create task")) {
                        Task { await save(revision: value.revision) }
                      }, secondaryButton: .cancel())
            }
            .onChange(of: freq)      { _ in seedWeekdayIfNeeded() }
            .onChange(of: startDate) { _ in seedWeekdayIfNeeded() }
            .onChange(of: recipientId) { _ in syncAssigneeSelection() }
            .sheet(item: $paywallRecipient) { recipient in
                PaywallView(circleId: circleId, recipient: recipient)
            }
        }
    }

    // MARK: – Title card

    private var titleCard: some View {
        TextField("Task title", text: $title)
            .font(.system(size: 18, weight: .semibold, design: .rounded))
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            .background(card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityIdentifier("new-task-title-field")
    }

    private var activeRecipients: [CareRecipient] {
        TaskWorkflowPolicy.activeRecipients(recipients)
    }

    private var selectedRecipientModel: CareRecipient? {
        recipients.first(where: { $0.id == recipientId }) ?? activeRecipients.first ?? recipients.first
    }

    private var selectedRecipientIsTaskable: Bool {
        selectedRecipientModel?.isActiveForTasks == true
    }

    private var availableAssignees: [CircleMember] {
        TaskWorkflowPolicy.eligibleAssigneeMembers(
            for: selectedRecipientModel,
            members: members,
            isOrganizer: isAdmin,
            currentUserId: creatorId
        )
    }

    private var recurrenceLocked: Bool {
        taskMode == .repeating && !ReceiverPremiumPolicy.supportsRecurringSchedules(for: selectedRecipientModel)
    }

    // MARK: – Care recipient card

    @ViewBuilder
    private var recipientCard: some View {
        if activeRecipients.isEmpty {
            TaskFormCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label(inactiveReceiverTitle, systemImage: "person.crop.circle.badge.exclamationmark")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(inactiveReceiverDetail)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    if isAdmin {
                        Text("Go to Care Receiver Management to send a direct invite or record proxy authorization.")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(teal)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .accessibilityIdentifier("new-task-inactive-receiver-block")
        } else {
            TaskFormCard {
                HStack {
                    Label("For", systemImage: "person.fill")
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                    Spacer()
                    Picker("Care receiver", selection: $recipientId) {
                        ForEach(activeRecipients) { r in
                            Text(r.name).tag(r.id)
                        }
                    }
                    .labelsHidden()
                    .tint(teal)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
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
                    .tint(CareTheme.accent)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                    .accessibilityIdentifier("task-recurring-upgrade-button")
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
        .accessibilityIdentifier("task-recurring-request-upgrade-button")
    }

    // MARK: – Assignee card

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
                .labelsHidden()
                .tint(teal)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
        }
    }

    // MARK: – Reusable sub-components

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .tracking(0.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)
    }

    // MARK: – Save logic

    private var cannotSave: Bool {
        title.trimmingCharacters(in: .whitespaces).isEmpty
            || loading
            || recipientId.isEmpty
            || !selectedRecipientIsTaskable
            || assigneeId == nil
            || recurrenceLocked
    }

    private var computedDueAt: Date? {
        switch taskMode {
        case .once:
            guard hasDue else { return nil }
            return Calendar.current.date(
                bySettingHour:   Calendar.current.component(.hour,   from: dueTime),
                minute:          Calendar.current.component(.minute, from: dueTime),
                second:          0,
                of: dueDate
            )
        case .repeating:
            return Calendar.current.date(
                bySettingHour:   Calendar.current.component(.hour,   from: startTime),
                minute:          Calendar.current.component(.minute, from: startTime),
                second:          0,
                of: startDate
            )
        }
    }

    private var computedRecurrence: TaskRecurrence? {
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
        let currentIds = Set(availableAssignees.map(\.userId))
        if let assigneeId, currentIds.contains(assigneeId) {
            return
        }
        self.assigneeId = TaskWorkflowPolicy.defaultAssigneeId(
            for: selectedRecipientModel,
            members: members,
            isOrganizer: isAdmin,
            currentUserId: creatorId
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
            ?? "Select a premium care receiver to add repeating care routines."
    }

    private var inactiveReceiverTitle: String {
        if let recipient = selectedRecipientModel {
            return "Activate \(recipient.name) before creating tasks."
        }
        return "Activate a care receiver before creating tasks."
    }

    private var inactiveReceiverDetail: String {
        if let recipient = selectedRecipientModel {
            return "\(recipient.name) must accept a direct invite or be proxy-activated with recorded authorization before tasks can be created."
        }
        return "Tasks unlock after the care receiver accepts a direct invite or a Care Organizer records proxy authorization."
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

    private func preview() async {
        loading = true
        defer { loading = false }
        do {
            review = try await APIClient.shared.previewTask(circleId: circleId, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                notes: notes.isEmpty ? nil : notes, dueAt: computedDueAt, priority: priority,
                assigneeId: assigneeId, recipientId: recipientId, recurrence: computedRecurrence, command: command)
        } catch { self.error = error.localizedDescription }
    }

    private func save(revision: String? = nil) async {
        loading = true
        do {
            let created = try await createTask(revision: revision)
            onCreated(created)
            dismiss()
        } catch { self.error = error.localizedDescription }
        loading = false
    }

    private func createTask(revision: String?) async throws -> CareTask {
        if UITestScenario.current != nil {
            let created = makeUITestTask()
            appendUITestTask(created)
            return created
        }

        return try await APIClient.shared.createTask(
            circleId:    circleId,
            title:       title.trimmingCharacters(in: .whitespaces),
            notes:       notes.isEmpty ? nil : notes,
            dueAt:       computedDueAt,
            priority:    priority,
            assigneeId:  assigneeId,
            recipientId: recipientId.isEmpty ? nil : recipientId,
            recurrence:  computedRecurrence,
            reviewCommand: plannerReview ? command : nil, revision: revision
        )
    }

    private func makeUITestTask() -> CareTask {
        let recurrence = computedRecurrence
        let selectedAssignee = members.first { $0.userId == assigneeId }?.user
        return CareTask(
            id: "ui-task-\(UUID().uuidString)",
            title: title.trimmingCharacters(in: .whitespaces),
            notes: notes.isEmpty ? nil : notes,
            dueAt: computedDueAt,
            status: .pending,
            priority: priority,
            recurrenceFrequency: recurrence?.frequency ?? .none,
            recurrenceInterval: recurrence?.interval,
            recurrenceWeekdays: recurrence?.weekdays ?? [],
            recurrenceEndsAt: recurrence?.endsAt,
            seriesId: recurrence == nil ? nil : "ui-series-\(UUID().uuidString)",
            completedAt: nil,
            archivedAt: nil,
            circleId: circleId,
            recipientId: recipientId.isEmpty ? nil : recipientId,
            recipient: selectedRecipientModel,
            creatorId: creatorId,
            assigneeId: assigneeId,
            assignee: selectedAssignee,
            capabilities: CareTaskCapabilities(
                canEdit: isAdmin,
                canDelete: isAdmin,
                canAssign: isAdmin,
                canChangeRecipient: isAdmin,
                canChangeStatus: true,
                canMarkDone: true,
                canSkip: true,
                canComment: true
            )
        )
    }

    private func appendUITestTask(_ task: CareTask) {
        guard var circle = appState.activeCircle else { return }
        var updatedTasks = circle.tasks ?? []
        updatedTasks.insert(task, at: 0)
        circle.tasks = updatedTasks
        appState.activeCircle = circle
    }
}

// MARK: – TaskFormCard

struct TaskFormCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CareTheme.card,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: – Shared task editor controls

enum TaskScheduleMode { case once, repeating }

struct TaskChoiceRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    @ViewBuilder let content: Content

    var body: some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 4))
        layout { content }
    }
}

struct TaskModeControl: View {
    @Binding var mode: TaskScheduleMode

    var body: some View {
        TaskChoiceRow {
            choice(.once, "One-time", "calendar.badge.checkmark")
            choice(.repeating, "Repeating", "arrow.clockwise")
        }
        .padding(4)
        .background(CareTheme.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func choice(_ value: TaskScheduleMode, _ title: String, _ icon: String) -> some View {
        Button {
            mode = value
        } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(mode == value ? Color.white : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(mode == value ? CareTheme.fill : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(mode == value ? .isSelected : [])
        .accessibilityIdentifier(value == .once ? "task-mode-once-button" : "task-mode-repeating-button")
    }
}

struct TaskDueFields: View {
    @Binding var hasDue: Bool
    @Binding var day: Date
    @Binding var time: Date

    var body: some View {
        TaskFormCard {
            VStack(spacing: 6) {
                TaskChoiceRow {
                    choice("No date", selected: !hasDue) { hasDue = false }
                    choice("Today", selected: hasDue && Calendar.current.isDateInToday(day)) {
                        day = Calendar.current.startOfDay(for: Date())
                        hasDue = true
                    }
                    choice("Tomorrow", selected: hasDue && Calendar.current.isDateInTomorrow(day)) {
                        let today = Calendar.current.startOfDay(for: Date())
                        day = Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today
                        hasDue = true
                    }
                    if !hasDue {
                        choice("Custom", selected: false) { hasDue = true }
                    }
                }
                if hasDue {
                    TaskDateTimeRow(label: "Due", day: $day, time: $time)
                }
            }
            .padding(8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Due date")
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(selected ? Color.white : CareTheme.accent)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? CareTheme.fill : CareTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct TaskDateTimeRow: View {
    let label: String
    @Binding var day: Date
    @Binding var time: Date
    var earliest: Date = .distantPast

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(label)
                Spacer()
                dayPicker
                timePicker
            }
            VStack(alignment: .leading) {
                Text(label)
                dayPicker
                timePicker
            }
        }
        .font(.subheadline.weight(.medium))
        .datePickerStyle(.compact)
        .tint(CareTheme.accent)
    }

    private var dayPicker: some View {
        DatePicker("\(label) date", selection: $day, in: earliest..., displayedComponents: .date)
            .labelsHidden()
    }

    private var timePicker: some View {
        DatePicker("\(label) time", selection: $time, displayedComponents: .hourAndMinute)
            .labelsHidden()
    }
}

struct TaskRepeatFields: View {
    @Binding var frequency: TaskRecurrenceFrequency
    @Binding var interval: Int
    @Binding var weekdays: Set<TaskWeekday>
    @Binding var start: Date
    @Binding var time: Date
    @Binding var hasEnd: Bool
    @Binding var end: Date

    var body: some View {
        TaskFormCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Repeats")
                    Spacer()
                    Picker("Frequency", selection: $frequency) {
                        Text("Daily").tag(TaskRecurrenceFrequency.daily)
                        Text("Weekly").tag(TaskRecurrenceFrequency.weekly)
                        Text("Monthly").tag(TaskRecurrenceFrequency.monthly)
                        Text("Custom").tag(TaskRecurrenceFrequency.custom)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                if frequency == .weekly {
                    TaskWeekdayPicker(selection: $weekdays)
                } else if frequency == .custom {
                    Stepper("Every \(interval) days", value: $interval, in: 2...90)
                }
                Divider()
                TaskDateTimeRow(label: "Starts", day: $start, time: $time,
                                earliest: min(start, Calendar.current.startOfDay(for: Date())))
                Divider()
                Toggle("End on a date", isOn: $hasEnd)
                if hasEnd {
                    DatePicker("Ends", selection: $end, in: start..., displayedComponents: .date)
                        .datePickerStyle(.compact)
                }
            }
            .font(.subheadline.weight(.medium))
            .padding(12)
            .tint(CareTheme.accent)
        }
        .onChange(of: start) { day in
            if end < day { end = day }
        }
        .onChange(of: hasEnd) { enabled in
            if enabled && end < start { end = start }
        }
    }
}

struct TaskExtraFields: View {
    @Binding var priority: TaskPriority
    @Binding var notes: String
    @State private var expanded = false

    var body: some View {
        TaskFormCard {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Priority", selection: $priority) {
                        ForEach(TaskPriority.allCases, id: \.self) { value in
                            Text(value.label).tag(value)
                        }
                    }
                    .pickerStyle(.menu)
                    Divider()
                    TextField("Notes (optional)", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                    Text("Keep medical details out of shared notes. Use “Doctor appointment” instead of a diagnosis.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Priority and notes", systemImage: "flag")
                        .font(.subheadline.weight(.medium))
                    if !expanded && (priority != .normal || !notes.isEmpty) {
                        Text(notes.isEmpty ? priority.label : "\(priority.label) · Notes added")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("task-extra-fields")
            }
            .tint(CareTheme.accent)
            .padding(.horizontal, 14)
            .padding(.vertical, 3)
        }
    }
}
