import SwiftUI

struct SoloHomeView: View {
    @EnvironmentObject private var workspace: SoloWorkspace
    let openSettings: () -> Void
    @State private var capturing = false
    @State private var addingPerson = false

    var body: some View {
        TabView {
            NavigationStack {
                today.navigationTitle("Today")
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button(action: openSettings) {
                                Label("Settings", systemImage: "gearshape")
                            }.accessibilityIdentifier("workspace.settings")
                        }
                        ToolbarItem(placement: .navigationBarTrailing) { captureButton }
                    }
            }
            .tabItem { Label("Today", systemImage: "sun.max") }
            NavigationStack {
                people.navigationTitle("People")
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("Add person") { addingPerson = true }
                        }
                        ToolbarItem(placement: .navigationBarTrailing) { captureButton }
                    }
            }
            .tabItem { Label("People", systemImage: "person.2") }
        }
        .sheet(isPresented: $capturing) { SoloCaptureView() }
        .sheet(isPresented: $addingPerson) { SoloAddPersonView() }
    }

    init(openSettings: @escaping () -> Void) { self.openSettings = openSettings }

    private var captureButton: some View {
        Button { capturing = true } label: { Label("Capture", systemImage: "square.and.pencil") }
    }
}

extension SoloHomeView {
    private var today: some View {
        let snapshot = workspace.snapshot
        let open = snapshot.items.filter { $0.status != .completed }
        return List {
            SoloItemSection(title: "Uncovered", items: open.filter { $0.status == .uncovered })
            ForEach(DueGroup.allCases, id: \.self) { group in
                SoloItemSection(title: group.rawValue, items: ordered(open.filter {
                    $0.kind == .promise && $0.status != .uncovered && dueGroup($0.deadline) == group
                }))
            }
            SoloItemSection(title: "Questions", items: open.filter { $0.kind == .question && $0.status != .uncovered })
            SoloItemSection(title: "Upcoming calls", items: ordered(open.filter { $0.kind == .call && $0.status != .uncovered }))
            if open.isEmpty { Text("No open items in your saved notes") }
            if !snapshot.people.isEmpty {
                Section("Prepare for call") {
                    ForEach(snapshot.people.filter { !$0.archived }) { p in
                        NavigationLink(snapshot.displayName(p.id)) { SoloPersonScreen(personID: p.id, briefing: true) }
                    }
                }
            }
            SoloNotesSection(notes: snapshot.notes.filter { !$0.reviewed || $0.personIDs.isEmpty })
        }
    }
    private var people: some View {
        List(workspace.snapshot.people) { p in
            NavigationLink {
                SoloPersonScreen(personID: p.id, briefing: false)
            } label: {
                VStack(alignment: .leading) {
                    Text(workspace.snapshot.displayName(p.id))
                    if p.archived { Text("Archived").font(.caption) }
                    ForEach([SoloKind.call, .promise], id: \.self) { kind in
                        if let item = ordered(workspace.snapshot.items.filter { $0.personID == p.id && $0.kind == kind && $0.status != .completed }).first {
                            Text(item.action).font(.subheadline)
                        }
                    }
                }
            }
        }
    }
}

private enum DueGroup: String, CaseIterable {
    case overdue = "Overdue", today = "Due today", upcoming = "Upcoming promises", undated = "Undated promises"
}

private func dueGroup(_ time: SoloTime?) -> DueGroup {
    guard let time, let zone = TimeZone(identifier: time.zoneID) else { return .undated }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let today = calendar.dateComponents([.year, .month, .day], from: Date())
    let local = (time.year, time.month, time.day)
    let current = (today.year!, today.month!, today.day!)
    if local < current || (time.instant.map { $0 < Date() } ?? false) { return .overdue }
    return local == current ? .today : .upcoming
}

private func sortDate(_ time: SoloTime?) -> Date {
    guard let time else { return .distantFuture }
    if let instant = time.instant { return instant }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: time.zoneID) ?? .current
    return calendar.date(from: DateComponents(year: time.year, month: time.month, day: time.day)) ?? .distantFuture
}

private func ordered(_ items: [SoloItem]) -> [SoloItem] {
    items.sorted {
        (sortDate($0.deadline ?? $0.eventTime), $0.action) <
        (sortDate($1.deadline ?? $1.eventTime), $1.action)
    }
}

struct SoloItemSection: View {
    @EnvironmentObject private var workspace: SoloWorkspace
    let title: String
    let items: [SoloItem]
    var compact = false
    @State private var expanded = false
    init(title: String, items: [SoloItem], compact: Bool = false) {
        self.title = title
        self.items = items
        self.compact = compact
    }
    var body: some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(Array(items.prefix(compact && !expanded ? 3 : items.count))) { item in
                    NavigationLink { SoloDetailView(itemID: item.id) } label: {
                        VStack(alignment: .leading) {
                            Text(item.action)
                            Text(workspace.snapshot.displayName(item.personID) + " · " + item.status.rawValue.capitalized)
                                .font(.caption)
                            if let time = item.deadline ?? item.eventTime {
                                Text(time.display(in: .current)).font(.caption)
                            }
                        }
                    }
                }
                if compact && items.count > 3 {
                    Button(expanded ? "Show fewer" : "Show \(items.count - 3) more") { expanded.toggle() }
                }
            }
        }
    }
}

private struct SoloNotesSection: View {
    let notes: [SoloNote]
    @State private var selected: SoloNote?
    init(notes: [SoloNote]) { self.notes = notes }
    var body: some View {
        if !notes.isEmpty {
            Section("Saved recaps (\(notes.count))") {
                ForEach(notes.sorted { $0.capturedAt > $1.capturedAt }) { note in
                    Button { selected = note } label: {
                        VStack(alignment: .leading) {
                            Text(note.text).lineLimit(2)
                            Text((note.reviewed ? "Reviewed" : "Unreviewed") + (note.personIDs.isEmpty ? " · Unassigned" : "") + " · " + note.capturedAt.formatted()).font(.caption)
                        }
                    }
                }
            }.sheet(item: $selected) { SoloCaptureView(noteID: $0.id) }
        }
    }
}

private struct SoloPersonScreen: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var workspace: SoloWorkspace
    @State var personID: UUID
    let briefing: Bool
    @State private var capture = false
    @State private var editingPerson: SoloPerson?
    init(personID: UUID, briefing: Bool) { _personID = State(initialValue: personID); self.briefing = briefing }
    var body: some View {
        let s = workspace.snapshot
        let records = ordered(s.items.filter { $0.personID == personID })
        let open = records.filter { $0.status != .completed }
        let notes = s.notes.filter { $0.personIDs.contains(personID) }
        List {
            if briefing {
                Picker("Person", selection: $personID) {
                    ForEach(s.people.filter { !$0.archived || $0.id == personID }) { p in Text(s.displayName(p.id)).tag(p.id) }
                }
                if dynamicTypeSize.isAccessibilitySize {
                    Text(s.displayName(personID))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Selected person: " + s.displayName(personID))
                        .accessibilityIdentifier("solo.briefingSelectedPerson")
                }
            } else {
                NavigationLink("Prepare for call") { SoloPersonScreen(personID: personID, briefing: true) }
                if let person = s.people.first(where: { $0.id == personID }) {
                    Button("Edit person") { editingPerson = person }
                }
            }
            Section("Source coverage") {
                Text("\(notes.count) saved recaps · \(notes.filter { !$0.reviewed }.count) unreviewed")
                if let last = notes.map(\.capturedAt).max() { Text("Latest recap \(last.formatted())") }
            }
            if open.isEmpty { Text("No open items in your saved notes") }
            SoloItemSection(title: "Uncovered", items: open.filter { $0.status == .uncovered })
            ForEach(SoloKind.allCases, id: \.self) { kind in
                SoloItemSection(title: kind.rawValue.capitalized + "s", items: open.filter { $0.kind == kind && $0.status != .uncovered }, compact: briefing)
            }
            if briefing {
                Section(s.checkpoints[personID] == nil ? "Baseline before first marked call" : "Changes since last marked call") {
                    let changes = s.changes(personID)
                    if changes.isEmpty { Text("No recorded changes") }
                    ForEach(changes) { event in
                        if let item = records.first(where: { $0.id == event.itemID }) {
                            NavigationLink("\(event.change.rawValue.capitalized) · \(item.action) · \(item.status.rawValue)") { SoloDetailView(itemID: item.id) }
                        }
                    }
                    Button("Mark call as completed") { workspace.update { $0.markCall(personID) } }
                }
            } else {
                SoloItemSection(title: "Completed", items: records.filter { $0.status == .completed })
            }
            SoloNotesSection(notes: notes)
            Button("Start a recap") { capture = true }
        }
        .navigationTitle(briefing ? "Prepare for call" : s.displayName(personID))
        .sheet(isPresented: $capture) { SoloCaptureView(personID: personID) }
        .sheet(item: $editingPerson) { SoloEditPerson(person: $0) }
    }
}

private struct SoloEditPerson: View {
    @EnvironmentObject private var workspace: SoloWorkspace
    @Environment(\.dismiss) private var dismiss
    @State var person: SoloPerson
    @State private var rejected = false
    init(person: SoloPerson) { _person = State(initialValue: person) }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Nickname", text: $person.nickname)
                TextField("Distinct display name", text: $person.label)
                Picker("Time zone", selection: $person.zoneID) {
                    ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0) }
                }.pickerStyle(.navigationLink)
                Toggle("Archived", isOn: $person.archived)
                    .disabled(!person.archived && workspace.snapshot.items.contains { $0.personID == person.id && $0.status != .completed })
                if rejected { Text("Choose a distinct display name.") }
            }
            .navigationTitle("Edit person")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var valid = false
                        if workspace.update({ valid = $0.save(person) }), valid { dismiss() }
                        else { rejected = !valid }
                    }.disabled(person.nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
