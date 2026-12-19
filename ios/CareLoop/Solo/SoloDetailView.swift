import SwiftUI

struct SoloDetailView: View {
    @EnvironmentObject private var workspace: SoloWorkspace
    @Environment(\.dismiss) private var dismiss
    let itemID: UUID
    @State private var editing: SoloItem?
    @State private var source: SoloNote?
    @State private var confirmDelete = false
    init(itemID: UUID) { self.itemID = itemID }

    var body: some View {
        List {
            if let item = workspace.snapshot.items.first(where: { $0.id == itemID }) {
                Section {
                    Text(item.action).font(.title2)
                    LabeledContent("Person", value: workspace.snapshot.displayName(item.personID))
                    LabeledContent("Kind", value: item.kind.rawValue.capitalized)
                    LabeledContent("Status", value: item.status.rawValue.capitalized)
                    if item.kind == .promise {
                        LabeledContent("Owner", value: item.status == .uncovered ? "Uncovered" : item.status == .shared ? "Shared" : "You")
                    }
                    if let time = item.deadline { LabeledContent("Deadline", value: time.display(in: .current)) }
                    if let time = item.eventTime { LabeledContent("Event", value: time.display(in: .current)) }
                    if workspace.inAppOnly.contains(item.id) { Text("Reminder available in app only") }
                    if let series = workspace.snapshot.series.first(where: { $0.id == item.seriesID }) {
                        Text("Weekly · Scheduled through " + (series.scheduledThrough ?? "unknown"))
                    }
                    if item.unscheduled { Text("Unscheduled") }
                    if let event = workspace.snapshot.events.last(where: { $0.itemID == item.id }) {
                        Text("Last updated \(event.committedAt.formatted())")
                    }
                }
                if let note = workspace.snapshot.notes.first(where: { $0.id == item.noteID }) {
                    Button("Open private source") { source = note }
                }
                if item.sharedID == nil {
                    Button(item.status == .completed ? "Reopen" : "Complete") {
                        workspace.update { snapshot in
                            var changed = item
                            changed.status = item.status == .completed ? .open : .completed
                            snapshot.save(changed)
                        }
                    }
                    Button("Edit item") { editing = item }
                    if item.seriesID != nil && item.status == .open {
                        Button("Skip this occurrence") {
                            if workspace.update({ SoloSchedule.skip(item, in: &$0) }) { dismiss() }
                        }
                    } else if item.seriesID == nil {
                        Button("Delete item", role: .destructive) { confirmDelete = true }
                    }
                }
            } else { Text("This item was removed.") }
        }
        .navigationTitle("Task detail")
        .sheet(item: $editing) { SoloEditItem(item: $0) }
        .sheet(item: $source) { SoloCaptureView(noteID: $0.id) }
        .confirmationDialog("Delete this item and its change history?", isPresented: $confirmDelete) {
            Button("Delete item", role: .destructive) {
                if workspace.update({ $0.removeItem(itemID) }) { dismiss() }
            }.accessibilityIdentifier("solo.confirmDeleteItem")
        }
    }
}

private struct SoloEditItem: View {
    @EnvironmentObject private var workspace: SoloWorkspace
    @Environment(\.dismiss) private var dismiss
    @State var item: SoloItem
    @State private var valid = true
    @State private var future = false
    init(item: SoloItem) { _item = State(initialValue: item) }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Action", text: $item.action, axis: .vertical)
                    .accessibilityIdentifier("solo.editAction")
                Picker("Person", selection: $item.personID) {
                    ForEach(workspace.snapshot.people.filter { !$0.archived || $0.id == item.personID }) { p in
                        Text(workspace.snapshot.displayName(p.id)).tag(p.id)
                    }
                }
                SoloTimingFields(zoneID: workspace.snapshot.people.first { $0.id == item.personID }?.zoneID ?? TimeZone.current.identifier,
                                 kind: item.kind, deadline: $item.deadline, eventTime: $item.eventTime,
                                 reminder: $item.reminder, valid: $valid)
                if item.seriesID != nil && item.status == .open {
                    Toggle("Apply to this and future open occurrences", isOn: $future)
                }
            }
            .navigationTitle("Edit item")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        item.action = item.action.trimmingCharacters(in: .whitespacesAndNewlines)
                        if workspace.update({ snapshot in
                            if item.unscheduled, let series = snapshot.series.first(where: { $0.id == item.seriesID }) {
                                let needsDeadline = series.template.deadline != nil || (series.template.kind != .call && series.template.eventTime == nil)
                                let needsEvent = series.template.eventTime != nil || series.template.kind == .call
                                item.unscheduled = (needsDeadline && item.deadline == nil) || (needsEvent && item.eventTime == nil)
                            }
                            if future, let anchor = item.deadline ?? item.eventTime {
                                SoloSchedule.editFuture(from: item, template: item, anchor: anchor, in: &snapshot)
                            } else {
                                snapshot.save(item)
                            }
                        }) { dismiss() }
                    }.disabled(!valid || (future && item.deadline == nil && item.eventTime == nil) || item.action.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
