import SwiftUI

struct TaskRowView: View {
    let task: CareTask
    let onToggle: () -> Void
    let onOpen: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var closed: Bool { task.status == .done || task.status == .skipped }
    private var accent: Color {
        scheme == .dark ? Color(red: 0.40, green: 0.89, blue: 0.82) : Color(red: 0.02, green: 0.39, blue: 0.37)
    }
    private var warning: Color {
        scheme == .dark ? Color(red: 1, green: 0.65, blue: 0.56) : Color(red: 0.64, green: 0.17, blue: 0.09)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Button(action: onToggle) {
                Image(systemName: checkboxIcon)
                    .font(.title2)
                    .foregroundStyle(task.isOverdue && !closed ? warning : accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .disabled(!task.canToggleCompletion)
            .accessibilityLabel(closed ? "Reopen \(task.title)" : "Mark \(task.title) done")
            .accessibilityValue(task.status.label)
            .accessibilityIdentifier("task-toggle-\(task.id)")

            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(task.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .strikethrough(task.status == .done)
                    if let name = task.recipient?.name {
                        Text("For \(name)").font(.subheadline.weight(.medium))
                    }
                    if closed {
                        Text(task.status.rowDescription(completedBy: task.completedBy?.name))
                            .foregroundStyle(task.status == .done ? accent : Color.secondary)
                    } else {
                        if let due = task.dueAt {
                            Text(dueLabel(due))
                                .foregroundStyle(task.isOverdue ? warning : Color.primary)
                        }
                        Text(owner).foregroundStyle(.secondary)
                        if task.status == .inProgress {
                            Text(task.status.label).foregroundStyle(accent)
                        }
                        if task.priority == .urgent || task.priority == .high {
                            Text(task.priority == .urgent ? "Urgent" : "High priority")
                                .fontWeight(.semibold).foregroundStyle(warning)
                        }
                    }
                }
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityValue(task.status.label)
            .accessibilityIdentifier("task-card-\(task.id)")
        }
        .buttonStyle(.plain)
        .padding(.leading, 6)
        .padding(.trailing, 14)
        .padding(.vertical, 4)
        .background(Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var owner: String {
        if let name = task.assignee?.name { return "Assigned to \(name)" }
        return task.assigneeId == nil ? "Unassigned" : "Assigned"
    }

    private var checkboxIcon: String {
        switch task.status {
        case .done: return "checkmark.circle.fill"
        case .skipped: return "forward.circle.fill"
        case .inProgress: return "circle.dotted"
        case .pending: return task.isOverdue ? "exclamationmark.circle" : "circle"
        }
    }

    private func dueLabel(_ date: Date) -> String {
        let day: String
        if Calendar.current.isDateInToday(date) { day = "Today" }
        else if Calendar.current.isDateInTomorrow(date) { day = "Tomorrow" }
        else { day = date.formatted(date: .abbreviated, time: .omitted) }
        let time = date.formatted(date: .omitted, time: .shortened)
        return (task.isOverdue ? "Overdue · " : "") + day + " · " + time
    }
}

extension TaskStatus {
    func rowDescription(completedBy name: String?) -> String {
        guard self == .done, let name, !name.isEmpty else { return label }
        return "Done by \(name)"
    }
}
