import SwiftUI

struct TaskWeekdayPicker: View {
    @Binding var selection: Set<TaskWeekday>

    var body: some View {
        HStack(spacing: 8) {
            ForEach(TaskWeekday.allCases) { weekday in
                let isSelected = selection.contains(weekday)
                Button {
                    if isSelected {
                        selection.remove(weekday)
                    } else {
                        selection.insert(weekday)
                    }
                } label: {
                    Text(weekday.pillLabel)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(isSelected ? CareTheme.accent : Color.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(isSelected ? CareTheme.accent.opacity(0.1) : CareTheme.card)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(
                                    isSelected ? CareTheme.accent : Color.secondary.opacity(0.25),
                                    lineWidth: 1.5
                                )
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(weekday.fullLabel)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}
