import SwiftUI

struct TaskRowView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let task: CareTask
    let onToggle: () -> Void
    let onOpen: () -> Void

    private var closed: Bool { task.status == .done || task.status == .skipped }
    private let accent = CareTheme.accent
    private let warning = CareTheme.warning

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Button(action: onToggle) {
                Image(systemName: checkboxIcon)
                    .font(.title2)
                    .foregroundStyle(task.isOverdue && !closed ? warning : accent)
                    // Leave room for fractional-point rounding in the accessibility frame.
                    .frame(minWidth: 46, minHeight: 46)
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
                    if closed {
                        Text(task.status.rowDescription(completedBy: task.completedBy?.name))
                            .foregroundStyle(task.status == .done ? accent : Color.secondary)
                    } else {
                        if let due = task.dueAt {
                            Text(dueLabel(due))
                                .foregroundStyle(task.isOverdue ? warning : Color.primary)
                        }
                        Text(metaLine)
                            .foregroundStyle(.secondary)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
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
        .background(CareTheme.card,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var metaLine: String {
        Self.metadata(receiver: task.recipient?.name, assignee: task.assignee?.name,
                      assigned: task.assigneeId != nil)
    }

    static func metadata(receiver: String?, assignee: String?, assigned: Bool) -> String {
        let owner = assignee.map { "Assigned to \($0)" } ?? (assigned ? "Assigned" : "Unassigned")
        guard let receiver, !receiver.isEmpty else { return owner }
        return "For \(receiver) · \(owner)"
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
