import SwiftUI

// A wall time is entered in a fixed-offset picker. Matching candidate offsets
// explicitly prevents Foundation from silently moving a skipped hour forward.
enum AppointmentClock {
    static let utc = TimeZone(secondsFromGMT: 0)!

    static func wall(_ instant: Date, in zone: TimeZone) -> Date {
        instant.addingTimeInterval(TimeInterval(zone.secondsFromGMT(for: instant)))
    }

    static func matches(_ wall: Date, in zone: TimeZone) -> [Date] {
        let offsets = Set(stride(from: -36, through: 36, by: 6).map { hours in
            zone.secondsFromGMT(for: wall.addingTimeInterval(Double(hours * 3600)))
        })
        return offsets.map { wall.addingTimeInterval(-Double($0)) }
            .filter { self.wall($0, in: zone) == wall }
            .sorted()
    }

    static func label(_ instant: Date, in zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.setLocalizedDateFormatFromTemplate("EEE MMM d yyyy jmm OOOO")
        let local = formatter.string(from: instant)
        return zone.identifier == "GMT" ? local : local + " · " + zone.identifier
    }
}

private struct Appointment: Identifiable, Decodable {
    let id, circleId, recipientId, title, timeZone, creatorId: String
    let startsAt: Date
    let version: Int
    let taskIds, audienceIds, needs: [String]
    let canEdit: Bool
}

private struct AppointmentGuest: Decodable, Identifiable {
    let id, name: String
}

private extension APIClient {
    func appointments(_ circleID: String) async throws -> [Appointment] {
        try await get("/circles/\(circleID)/appointments")
    }

    func appointmentAudience(_ circleID: String, receiverID: String) async throws -> [AppointmentGuest] {
        try await get("/circles/\(circleID)/appointments/audience?recipientId=\(receiverID)")
    }

    func saveAppointment(_ event: Appointment?, circleID: String, receiverID: String,
                         title: String, startsAt: Date, zone: String, links: Set<String>,
                         guests: Set<String>, needs: [String]) async throws {
        let base = "/circles/\(circleID)/appointments"
        var body: [String: Any] = [
            "title": title, "startsAt": ISO8601DateFormatter().string(from: startsAt),
            "timeZone": zone, "taskIds": links.sorted(), "needs": needs
        ]
        // Do not silently renew a revoked-and-replaced access grant on an unrelated edit.
        if event.map({ Set($0.audienceIds) }) != guests { body["audienceIds"] = guests.sorted() }
        if let event {
            body["version"] = event.version
            let _: Appointment = try await patchAny(base + "/\(event.id)", body: body)
        } else {
            body["recipientId"] = receiverID
            let _: Appointment = try await postAny(base, body: body)
        }
    }

    func removeAppointment(_ event: Appointment) async throws {
        try await deleteVoid("/circles/\(event.circleId)/appointments/\(event.id)",
                             body: ["version": event.version])
    }
}

private struct AppointmentTime: View {
    let instant: Date
    let zone: TimeZone
    @Environment(\.timeZone) private var viewer
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(AppointmentClock.label(instant, in: zone), systemImage: "calendar")
                .font(.subheadline.weight(.medium))
            if zone.identifier != viewer.identifier {
                Text("Your time · " + AppointmentClock.label(instant, in: viewer))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

struct AppointmentView: View {
    let tasks: [CareTask]
    let receiverID: String?
    @EnvironmentObject private var app: AppState
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if let circle = app.activeCircle, let user = app.currentUser {
                AppointmentList(circle: circle, userID: user.id, filter: receiverID,
                                boardOrder: tasks.map(\.id))
                    .id([circle.id, user.id, receiverID ?? ""])
            }
        }
        .navigationTitle("Appointments")
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
    }
}

private struct AppointmentEditorContext: Identifiable {
    let id = UUID()
    let event: Appointment?
    let receiver: CareRecipient
}

private struct AppointmentList: View {
    let circle: CareCircle
    let userID: String
    let filter: String?
    let boardOrder: [String]
    @EnvironmentObject private var app: AppState
    @Environment(\.scenePhase) private var phase
    @State private var events: [Appointment] = []
    @State private var recipients: [CareRecipient] = []
    @State private var tasks: [CareTask] = []
    @State private var loading = true
    @State private var failed = false
    @State private var request = UUID()
    @State private var editor: AppointmentEditorContext?

    var body: some View {
        List {
            if loading {
                ProgressView("Checking appointments…")
            } else if failed {
                Text("Couldn’t verify access. Reconnect and refresh.")
                Button("Retry") { Task { await reload() } }
            } else {
                if app.userRole == .admin {
                    Section {
                        if recipients.isEmpty {
                            Text("Activate a care receiver to schedule an appointment.")
                        } else if let filter, let selected = recipients.first(where: { $0.id == filter }) {
                            Button {
                                editor = AppointmentEditorContext(event: nil, receiver: selected)
                            } label: {
                                Label("Add appointment for " + selected.name, systemImage: "calendar.badge.plus")
                                    .frame(minHeight: 44)
                            }.accessibilityIdentifier("appointment-add")
                        } else {
                            Menu {
                                ForEach(recipients) { receiver in
                                    Button(receiver.name) {
                                        editor = AppointmentEditorContext(event: nil, receiver: receiver)
                                    }
                                }
                            } label: {
                                Label("Add appointment", systemImage: "calendar.badge.plus")
                                    .frame(minHeight: 44)
                            }.accessibilityIdentifier("appointment-add")
                        }
                    }
                }
                if events.isEmpty {
                    Text("No appointments to show.")
                }
                ForEach(events) { event in
                    if let receiver = recipients.first(where: { $0.id == event.recipientId }) {
                        eventSection(event, receiver: receiver)
                    }
                }
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
        .onChange(of: phase) { value in
            if value == .active { Task { await reload() } }
            if value == .background {
                request = UUID()
                editor = nil
                events = []
                tasks = []
                recipients = []
                loading = true
            }
        }
        .sheet(item: $editor, onDismiss: { Task { await reload() } }) { context in
            AppointmentEditor(circle: circle, userID: userID, receiver: context.receiver,
                              available: tasks.filter { $0.recipientId == context.receiver.id },
                              event: context.event)
        }
    }

    private func eventSection(_ event: Appointment, receiver: CareRecipient) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(event.title).font(.headline)
                if let zone = TimeZone(identifier: event.timeZone) {
                    AppointmentTime(instant: event.startsAt, zone: zone)
                } else {
                    Text("Original zone unavailable. " + AppointmentClock.label(event.startsAt, in: AppointmentClock.utc))
                }
                // Only the creator receives viewer IDs. An empty array for a guest is redacted.
                if event.canEdit {
                    Label(event.audienceIds.isEmpty ? "Only me" : "Shared · Additional viewers (\(event.audienceIds.count))",
                          systemImage: event.audienceIds.isEmpty ? "lock" : "person.2")
                        .font(.subheadline)
                } else {
                    Label("Shared with you", systemImage: "person.2").font(.subheadline)
                }
            }
            ForEach(tasks.filter { event.taskIds.contains($0.id) && $0.recipientId == receiver.id }) {
                AppointmentTaskLabel(task: $0)
            }
            if event.canEdit {
                ForEach(event.needs.indices, id: \.self) { i in
                    Label("Needs a plan · " + event.needs[i], systemImage: "exclamationmark.circle")
                }
                Button("Edit appointment and tasks") {
                    editor = AppointmentEditorContext(event: event, receiver: receiver)
                }.frame(minHeight: 44)
            }
        } header: { Text(receiver.name) }
    }

    @MainActor private func reload() async {
        guard phase != .background else { return }
        let token = UUID()
        request = token
        loading = true
        failed = false
        events = []
        recipients = []
        tasks = []
        defer { if request == token { loading = false } }
        do {
            let api = APIClient.shared
            let people = try await api.fetchRecipients(circleId: circle.id)
            let visible = try await api.fetchTasks(circleId: circle.id)
            let appointments = try await api.appointments(circle.id)
            guard request == token, app.activeCircle?.id == circle.id,
                  app.currentUser?.id == userID, phase != .background else { return }
            Task { await PlannerActions.refresh(userID, circle.id, app.userRole, tasks: visible) }
            recipients = people.filter { $0.isActiveForTasks && (filter == nil || filter == $0.id) }
            let allowed = Set(recipients.map(\.id))
            let order = Dictionary(boardOrder.enumerated().map { ($0.element, $0.offset) },
                                   uniquingKeysWith: min)
            tasks = visible.filter { $0.circleId == circle.id && allowed.contains($0.recipientId ?? "") }
                .sorted { (order[$0.id] ?? Int.max) < (order[$1.id] ?? Int.max) }
            events = appointments.filter { $0.circleId == circle.id && allowed.contains($0.recipientId) }
                .sorted { $0.startsAt < $1.startsAt }
        } catch {
            if request == token { failed = true }
        }
    }
}

private struct AppointmentTaskLabel: View {
    let task: CareTask
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(task.title).font(.body.weight(.medium))
            Text(task.status.label + " · " + (task.assignee?.name ?? (task.assigneeId == nil ? "Unassigned" : "Check assignee")))
            Text(task.dueAt.map { "Due " + $0.formatted(date: .abbreviated, time: .shortened) + " · " + TimeZone.current.identifier } ?? "No deadline")
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

private struct AppointmentEditor: View {
    let circle: CareCircle
    let userID: String
    let receiver: CareRecipient
    let event: Appointment?
    @State private var tasks: [CareTask]
    @State private var title: String
    @State private var zoneID: String
    @State private var wall: Date
    @State private var selectedInstant: Date?
    @State private var links: Set<String>
    @State private var audience: Set<String>
    @State private var guests: [AppointmentGuest] = []
    @State private var needs: [String]
    @State private var needText = ""
    @State private var loading = true
    @State private var blocked = false
    @State private var saving = false
    @State private var review = false
    @State private var deleting = false
    @State private var showZones = false
    @State private var query = ""
    @State private var chosenNeed: Int?
    @State private var creatingTask = false
    @State private var taskAdded = false
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    init(circle: CareCircle, userID: String, receiver: CareRecipient, available: [CareTask], event: Appointment?) {
        self.circle = circle
        self.userID = userID
        self.receiver = receiver
        self.event = event
        _tasks = State(initialValue: available)
        _title = State(initialValue: event?.title ?? "")
        let zone = event.flatMap { TimeZone(identifier: $0.timeZone) } ?? TimeZone.current
        _zoneID = State(initialValue: event?.timeZone ?? zone.identifier)
        let now = Date().timeIntervalSince1970
        let instant = event?.startsAt ?? Date(timeIntervalSince1970: (floor(now / 3600) + 1) * 3600)
        _wall = State(initialValue: AppointmentClock.wall(instant, in: zone))
        _selectedInstant = State(initialValue: event?.startsAt)
        _links = State(initialValue: Set(event?.taskIds ?? []))
        _audience = State(initialValue: Set(event?.audienceIds ?? []))
        _needs = State(initialValue: event?.needs ?? [])
    }

    private var zone: TimeZone? {
        guard zoneID == "UTC" || zoneID == "GMT" || zoneID.contains("/") else { return nil }
        return TimeZone(identifier: zoneID)
    }
    private var options: [Date] { zone.map { AppointmentClock.matches(wall, in: $0) } ?? [] }
    private var instant: Date? {
        if options.count == 1 { return options.first }
        if let selectedInstant, options.contains(selectedInstant) { return selectedInstant }
        return nil
    }
    private var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cleanNeed: String { needText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool {
        (1...160).contains(cleanTitle.utf16.count) && cleanNeed.isEmpty && instant != nil &&
        links.count <= 100 && audience.count <= 100 && !saving && !blocked && !loading
    }

    var body: some View {
        NavigationStack {
            Form {
                if blocked {
                    Text("Couldn’t verify or save the appointment. Close and refresh before trying again. Check whether your changes already appear.")
                } else if loading {
                    ProgressView("Checking access…")
                } else if review {
                    preview
                } else {
                    schedule
                    sharing
                    linking
                    planningNeeds
                    if event != nil {
                        Button("Delete appointment", role: .destructive) { deleting = true }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .disabled(saving)
            .navigationTitle(review ? "Review appointment" : receiver.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(review && !blocked ? "Back" : "Close") {
                        if review && !blocked { review = false } else { dismiss() }
                    }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(review ? "Save" : "Review") {
                        if review { Task { await submit(delete: false) } }
                        else { review = true }
                    }.disabled(!valid)
                }
            }
            .confirmationDialog("Remove the appointment? Linked tasks keep their deadlines.",
                                isPresented: $deleting, titleVisibility: .visible) {
                Button("Delete appointment", role: .destructive) {
                    Task { await submit(delete: true) }
                }
            }
            .sheet(isPresented: $showZones) { zonePicker }
            .sheet(isPresented: $creatingTask) {
                NewTaskView(circleId: circle.id, creatorId: userID, members: circle.members ?? [],
                            recipients: [receiver], isAdmin: true, plannerReview: true) { task in
                    guard task.recipientId == receiver.id, task.circleId == circle.id else { return }
                    tasks.removeAll { $0.id == task.id }
                    tasks.append(task)
                    links.insert(task.id)
                    if let i = chosenNeed, needs.indices.contains(i) { needs.remove(at: i) }
                    taskAdded = true
                }
            }
        }
        .privacySensitive()
        .interactiveDismissDisabled(saving)
        .task {
            do {
                guests = try await APIClient.shared.appointmentAudience(circle.id, receiverID: receiver.id)
                if !audience.isSubset(of: Set(guests.map(\.id))) || !links.isSubset(of: Set(tasks.map(\.id))) {
                    blocked = true
                }
            } catch { blocked = true }
            loading = false
        }
    }

    private var schedule: some View {
        Section("Appointment for " + receiver.name) {
            TextField("Title", text: $title)
            if cleanTitle.utf16.count > 160 { Text("Use up to 160 characters.") }
            Button {
                query = ""
                showZones = true
            } label: {
                Label("Time zone · " + zoneID.replacingOccurrences(of: "_", with: " "), systemImage: "globe")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Local date and time").font(.subheadline.weight(.medium)).accessibilityHidden(true)
                DatePicker("Local date and time", selection: $wall, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .environment(\.timeZone, AppointmentClock.utc)
                    .onChange(of: wall) { _ in selectedInstant = nil }
            }
            if let zone {
                if options.isEmpty {
                    Text("This time is skipped in the selected zone. Choose another time.")
                        .foregroundStyle(.red)
                } else if options.count > 1 {
                    Text("This time happens twice. Select an offset.")
                    ForEach(options, id: \.self) { choice in
                        Button {
                            selectedInstant = choice
                        } label: {
                            Label(AppointmentClock.label(choice, in: zone),
                                  systemImage: selectedInstant == choice ? "checkmark.circle.fill" : "circle")
                                .frame(minHeight: 44)
                        }
                    }
                }
                if let instant { AppointmentTime(instant: instant, zone: zone) }
            } else { Text("Choose a valid time zone.") }
        }
    }

    private var zonePicker: some View {
        NavigationStack {
            List(TimeZone.knownTimeZoneIdentifiers.filter {
                ($0.contains("/") || $0 == "UTC" || $0 == "GMT") && (query.isEmpty || $0.replacingOccurrences(of: "_", with: " ").localizedCaseInsensitiveContains(query))
            }, id: \.self) { id in
                Button(id.replacingOccurrences(of: "_", with: " ")) {
                    zoneID = id
                    selectedInstant = nil
                    showZones = false
                }.frame(minHeight: 44)
            }
            .navigationTitle("Time zone")
            .searchable(text: $query)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showZones = false } }
            }
        }
    }

    private func selection(_ values: Binding<Set<String>>, _ id: String) -> Binding<Bool> {
        Binding(get: { values.wrappedValue.contains(id) }, set: { enabled in
            var updated = values.wrappedValue
            if enabled { updated.insert(id) } else { updated.remove(id) }
            values.wrappedValue = updated
        })
    }

    private func guestName(_ guest: AppointmentGuest) -> String {
        let matches = guests.filter { $0.name.localizedCaseInsensitiveCompare(guest.name) == .orderedSame }
        guard matches.count > 1 else { return guest.name }
        return guest.name + " · " + (circle.members?.first { $0.userId == guest.id }?.user?.email
            ?? String(guest.id.suffix(6)))
    }

    private var sharing: some View {
        Section {
            if audience.isEmpty { Label("Only me", systemImage: "lock") }
            ForEach(guests) { guest in
                Toggle(guestName(guest), isOn: selection($audience, guest.id)).frame(minHeight: 44)
            }
        } header: {
            Text("Who can see this appointment?")
        } footer: {
            Text("Sharing does not grant access to linked tasks.")
        }
    }

    private var linking: some View {
        Section {
            if tasks.isEmpty { Text("No tasks available for this receiver.") }
            ForEach(tasks) { task in
                Toggle(isOn: selection($links, task.id)) { AppointmentTaskLabel(task: task) }
                    .frame(minHeight: 44)
            }
        } header: {
            Text("Link existing tasks")
        } footer: {
            Text("Each task keeps its own deadline and assignment.")
        }
    }

    private var planningNeeds: some View {
        Section("Needs a plan · Only me") {
            ForEach(needs.indices, id: \.self) { i in
                VStack(alignment: .leading) {
                    Text(needs[i])
                    HStack {
                        Button("Create task") {
                            chosenNeed = i
                            creatingTask = true
                        }.frame(minHeight: 44).disabled(links.count >= 100)
                        Spacer()
                        Button("Remove", role: .destructive) { needs.remove(at: i) }.frame(minHeight: 44)
                    }.buttonStyle(.borderless)
                }
            }
            if needs.count < 20 {
                TextField("Unassigned need", text: $needText)
                Button("Add need") {
                    needs.append(cleanNeed)
                    needText = ""
                }.disabled(cleanNeed.isEmpty || cleanNeed.utf16.count > 160 || needs.contains(cleanNeed))
            }
            Text("Creating a task opens a blank form. Confirming it saves a circle task immediately. Save this appointment to link it and clear the need.")
                .font(.footnote)
            if taskAdded { Text("Task created. Save to confirm the link.").bold() }
        }
    }

    private var preview: some View {
        Group {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(cleanTitle).font(.title3.weight(.semibold))
                    Label("For " + receiver.name, systemImage: "person")
                    if let instant, let zone { AppointmentTime(instant: instant, zone: zone) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            Section("Visible to") {
                HStack {
                    Image(systemName: audience.isEmpty ? "lock" : "person.2").accessibilityHidden(true)
                    Text(audience.isEmpty ? "Only me" : "You").font(.headline)
                }
                ForEach(guests.filter { audience.contains($0.id) }) { Text(guestName($0)) }
            }
            Section("Linked tasks · Dates unchanged") {
                if links.isEmpty { Text("None") }
                ForEach(tasks.filter { links.contains($0.id) }) { AppointmentTaskLabel(task: $0) }
            }
            if let event {
                let removed = Set(event.taskIds).subtracting(links)
                if !removed.isEmpty {
                    Section("Unlink only · Tasks stay on the board") {
                        ForEach(tasks.filter { removed.contains($0.id) }) { AppointmentTaskLabel(task: $0) }
                    }
                }
            }
            if !needs.isEmpty {
                Section("Needs a plan · Only me") {
                    ForEach(needs.indices, id: \.self) { Text(needs[$0]) }
                }
            }
        }
    }

    @MainActor private func submit(delete: Bool) async {
        guard !saving, !blocked, !loading, app.activeCircle?.id == circle.id,
              app.currentUser?.id == userID, app.userRole == .admin else { return }
        saving = true
        defer { saving = false }
        do {
            if delete, let event {
                try await APIClient.shared.removeAppointment(event)
            } else if !delete, let instant {
                try await APIClient.shared.saveAppointment(event, circleID: circle.id,
                    receiverID: receiver.id, title: cleanTitle, startsAt: instant, zone: zoneID,
                    links: links, guests: audience, needs: needs)
            } else { return }
            dismiss()
        } catch {
            blocked = true
        }
    }
}
