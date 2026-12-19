import SwiftUI
import Speech

private let localWarning = "Private records stay on this iPhone. If you lose it, you lose your records unless you export them."

struct SoloAddPersonView: View {
    @EnvironmentObject private var workspace: SoloWorkspace
    @Environment(\.dismiss) private var dismiss
    @State private var nickname = ""
    @State private var label = ""
    @State private var zone = TimeZone.current.identifier
    @State private var failed = false
    var added: ((UUID) -> Void)? = nil

    var body: some View {
        NavigationStack {
            Form {
                Section("Who do you help?") {
                    TextField("Nickname", text: $nickname).accessibilityIdentifier("solo.nickname")
                    TextField("Distinct display name (optional)", text: $label)
                    Picker("Their time zone", selection: $zone) {
                        ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0) }
                    }.pickerStyle(.navigationLink)
                }
                Section {
                    Text(localWarning).font(.footnote)
                    Button("Save person") {
                        let person = SoloPerson(nickname: nickname.trimmingCharacters(in: .whitespacesAndNewlines),
                                                zoneID: zone, label: label.trimmingCharacters(in: .whitespacesAndNewlines))
                        var unique = false
                        if workspace.update({ unique = $0.save(person) }), unique {
                            added?(person.id)
                            dismiss()
                        } else if !unique { failed = true }
                    }.disabled(nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Add person")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .alert("Choose a distinct display name", isPresented: $failed) {
                Button("OK") {}
            }
        }
    }
}

struct SoloCaptureView: View {
    @EnvironmentObject private var workspace: SoloWorkspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var speech = SoloDictation()
    @State private var language = Locale.current.identifier
    @FocusState private var typing: Bool
    @State private var text = ""
    @State private var sourceID: UUID?
    @State private var person: UUID?
    @State private var adding = false
    @State private var discard = false
    @State private var kind: SoloKind?
    @State private var action = ""
    @State private var mine = false
    @State private var deadline: SoloTime?
    @State private var event: SoloTime?
    @State private var reminder: SoloReminder?
    @State private var weekly = false
    @State private var valid = true
    @State private var pendingFinish = false
    @State private var deleting = false

    init(personID: UUID? = nil, noteID: UUID? = nil) {
        _person = State(initialValue: personID)
        _sourceID = State(initialValue: noteID)
    }

    private var note: SoloNote? { workspace.snapshot.notes.first { $0.id == sourceID } }
    private var active: [SoloPerson] { workspace.snapshot.people.filter { !$0.archived } }
    private var selected: SoloPerson? { active.first { $0.id == person } }
    private var dirty: Bool { sourceID == nil ? !text.isEmpty : kind != nil || !action.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                if let note { review(note) }
                else if sourceID == nil { capture }
                else { Text("This recap is no longer available.") }
            }
            .navigationTitle(sourceID == nil ? "Private recap" : "Review recap")
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(dirty || speech.busy)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { typing = false } }
                ToolbarItem(placement: .cancellationAction) {
                    Button(sourceID == nil ? "Close" : "Review later") {
                        speech.stop()
                        if dirty { pendingFinish = false; discard = true } else { dismiss() }
                    }
                }
            }
            .confirmationDialog(sourceID == nil ? "Discard your unsaved text?" : "Discard this unconfirmed item? Your note and confirmed items are saved.", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) {
                    if pendingFinish { finish() } else { dismiss() }
                }
                Button("Keep editing", role: .cancel) {}
            }
            .alert("Delete private recap?", isPresented: $deleting) {
                Button("Delete recap", role: .destructive) {
                    if let sourceID, workspace.update({ $0.removeNote(sourceID) }) { dismiss() }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Confirmed items will remain without a source link.") }
            .sheet(isPresented: $adding) {
                SoloAddPersonView(added: { person = $0 })
            }
            .onChange(of: phase) { if $0 == .background { speech.stop() } }
            .onDisappear { speech.stop() }
        }
    }

    private var recipient: some View {
        Group {
            Picker("Person", selection: $person) {
                Text("Unassigned").tag(nil as UUID?)
                ForEach(active) { p in Text(workspace.snapshot.displayName(p.id)).tag(Optional(p.id)) }
            }
            if dynamicTypeSize.isAccessibilitySize, let selected {
                Text(workspace.snapshot.displayName(selected.id))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Selected person: " + workspace.snapshot.displayName(selected.id))
                    .accessibilityIdentifier("solo.selectedPerson")
            }
            Button("Add person") { adding = true }
        }
    }

    private var capture: some View {
        Group {
            Section("What did you agree to?") {
                recipient.disabled(speech.busy)
                TextEditor(text: $text).focused($typing).frame(minHeight: 128)
                    .accessibilityLabel("Private recap").accessibilityIdentifier("solo.recap")
                    .disabled(speech.busy)
                if ProcessInfo.processInfo.arguments.contains("-careloop-offline-dictation") {
                    DisclosureGroup("On-device dictation") {
                        Text("Dictate after your call. Audio stays on this iPhone and is discarded. Check the text before saving.")
                        Picker("Language", selection: $language) {
                            ForEach(SFSpeechRecognizer.supportedLocales().map(\.identifier).sorted(), id: \.self) {
                                Text(Locale.current.localizedString(forIdentifier: $0) ?? $0)
                            }
                        }.disabled(speech.busy)
                        if !speech.busy {
                            Button("Start dictation") {
                                let prefix = text.isEmpty ? "" : text + "\n"
                                speech.start(language: language) { text = prefix + $0 }
                            }
                        }
                    }
                    if speech.busy { Button("Stop dictation") { speech.stop() } }
                    if !speech.message.isEmpty { Text(speech.message) }
                }
            }
            Section {
                Text(localWarning).font(.footnote)
                Button("Review manually") { save(review: true) }
                Button("Save note only") { save(review: false) }
                Text("Notes saved without review appear as unreviewed. Nothing becomes a promise automatically.").font(.footnote)
            }.disabled(speech.busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func save(review: Bool) {
        let draft = SoloNote(text: text, personIDs: person.map { [$0] } ?? [])
        if workspace.update({ $0.save(draft) }) {
            if review { sourceID = draft.id } else { dismiss() }
        }
    }

    @ViewBuilder private func review(_ source: SoloNote) -> some View {
        Section("Original private recap") {
            Text(source.text).textSelection(.enabled)
            Button("Delete recap", role: .destructive) { deleting = true }
        }
        let saved = workspace.snapshot.items.filter { $0.noteID == source.id }
        if !saved.isEmpty {
            Section("Confirmed") {
                ForEach(saved) { item in
                    Text("\(workspace.snapshot.displayName(item.personID)) · \(item.kind == .promise ? "You" : item.kind == .call ? "Call" : "Ask") · \(item.action)")
                }
            }
        }
        Section("Add one item") {
            recipient.onChange(of: person) { _ in resetTiming() }
            Picker("Kind", selection: $kind) {
                Text("Choose").tag(nil as SoloKind?)
                Text("Promise").tag(Optional(SoloKind.promise))
                Text("Ask").tag(Optional(SoloKind.question))
                Text("Call").tag(Optional(SoloKind.call))
            }.pickerStyle(.segmented).onChange(of: kind) { _ in resetTiming() }
            TextField("Action or question", text: $action, axis: .vertical)
                .focused($typing).accessibilityIdentifier("solo.action")
            if kind == .promise {
                Toggle("I’m responsible", isOn: $mine).accessibilityIdentifier("solo.responsible")
            }
            Text("Use Ask for tentative plans and other people’s commitments.").font(.footnote)
        }
        if let selected, let kind {
            SoloTimingFields(zoneID: selected.zoneID, kind: kind, deadline: $deadline,
                             eventTime: $event, reminder: $reminder, valid: $valid)
                .id(selected.id.uuidString + kind.rawValue)
                .onChange(of: deadline?.instant) { if $0 == nil { weekly = false } }
            if kind == .promise && deadline?.instant != nil {
                Toggle("Repeat weekly", isOn: $weekly)
                if weekly {
                    Text("Schedules eight weeks ahead. Custom reminders repeat relative to the deadline.")
                        .font(.footnote)
                }
            }
        }
        Section {
            Button("Confirm item") { confirm(source) }
                .disabled(!valid || selected == nil || kind == nil || (kind == .promise && !mine) || (kind == .call && event?.instant == nil)
                           || action.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if dirty { Button("Ignore this item") { resetItem() } }
            Button("Finish review") {
                if dirty { pendingFinish = true; discard = true }
                else { finish() }
            }
        }
    }

    private func resetTiming() {
        mine = false
        deadline = nil
        event = nil
        reminder = nil
        weekly = false
        valid = true
    }

    private func resetItem() {
        kind = nil
        action = ""
        person = nil
        resetTiming()
    }

    private func confirm(_ source: SoloNote) {
        guard let selected, let kind, valid else { return }
        var updated = source
        if !updated.personIDs.contains(selected.id) { updated.personIDs.append(selected.id) }
        let item = SoloItem(personID: selected.id, kind: kind,
                            action: action.trimmingCharacters(in: .whitespacesAndNewlines),
                            noteID: source.id, deadline: deadline, eventTime: event, reminder: reminder)
        if workspace.update({ state in
            state.save(updated)
            if weekly, let deadline, deadline.instant != nil, kind == .promise {
                state.series.append(SoloSeries(template: item, anchor: deadline))
                SoloSchedule.refresh(&state)
            } else { state.save(item) }
        }) { resetItem() }
    }

    private func finish() {
        guard var source = note else { return }
        source.reviewed = true
        if workspace.update({ $0.save(source) }) { dismiss() }
    }
}

struct SoloTimingFields: View {
    let zoneID: String
    let kind: SoloKind
    @Binding var deadline: SoloTime?
    @Binding var eventTime: SoloTime?
    @Binding var reminder: SoloReminder?
    @Binding var valid: Bool
    @State private var deadlineOK = true
    @State private var eventOK = true

    private var base: Date? {
        kind == .call ? eventTime?.instant ?? deadline?.instant : deadline?.instant
    }

    private var mode: Binding<Int> {
        Binding(get: {
            switch reminder {
            case nil: return -1
            case .atDeadline: return 0
            case .before(let seconds): return seconds
            case .custom: return -2
            }
        }, set: { value in
            switch value {
            case -1: reminder = nil
            case -2: reminder = .custom(Date().addingTimeInterval(3600))
            case 0: reminder = .atDeadline
            default: reminder = .before(seconds: value)
            }
        })
    }

    private var future: Bool {
        switch reminder {
        case nil: return true
        case .custom(let date): return date > Date()
        case .atDeadline: return (base ?? .distantPast) > Date()
        case .before(let seconds): return (base ?? .distantPast).addingTimeInterval(-Double(seconds)) > Date()
        }
    }

    var body: some View {
        Group {
            if kind == .promise {
                SoloWallInput(title: "Deadline", zoneID: zoneID, value: $deadline, valid: $deadlineOK)
            }
            if kind != .question {
                SoloWallInput(title: kind == .call ? "Call" : "Event", zoneID: zoneID, value: $eventTime, valid: $eventOK)
            }
            Section(kind == .question ? "Private check-in" : "Reminder") {
                Picker("Alert", selection: mode) {
                    Text("Off").tag(-1)
                    if base != nil && kind != .question {
                        Text(kind == .call ? "At call" : "At deadline").tag(0)
                        Text("One hour before").tag(3600)
                        Text("One day before").tag(86400)
                    }
                    Text("Custom").tag(-2)
                }
                if case .custom(let date) = reminder {
                    DatePicker(TimeZone.current.identifier, selection: Binding(get: { date }, set: { reminder = .custom($0) }))
                    if zoneID != TimeZone.current.identifier, let zone = TimeZone(identifier: zoneID) {
                        Text(date.formatted(Date.FormatStyle(date: .long, time: .shortened, timeZone: zone)) + " " + zoneID)
                    }
                }
                if !future { Text("Choose a future reminder or turn it off.").foregroundStyle(.red) }
            }
        }
        .onChange(of: base) { value in
            if value == nil && mode.wrappedValue >= 0 { reminder = nil }
        }
        .onAppear { valid = deadlineOK && eventOK && future }
        .onChange(of: deadlineOK && eventOK && future) { valid = $0 }
    }
}

private struct SoloWallInput: View {
    let title: String
    let zoneID: String
    @Binding var value: SoloTime?
    @Binding var valid: Bool
    @State private var enabled = false
    @State private var timed = false
    @State private var wall = Date()
    @State private var offset: Int?
    @State private var zone = ""
    @State private var initialized = false

    private var parts: DateComponents {
        SoloSchedule.utc.dateComponents([.year, .month, .day, .hour, .minute], from: wall)
    }

    private var offsets: [Int] {
        let p = parts
        return SoloSchedule.offsets(year: p.year!, month: p.month!, day: p.day!, hour: p.hour!, minute: p.minute!, zoneID: zone)
    }

    var body: some View {
        Section {
            Toggle(title, isOn: $enabled).accessibilityIdentifier("solo.timing." + title)
            if enabled {
                Picker("Time zone", selection: $zone) {
                    ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0) }
                }.pickerStyle(.navigationLink)
                // A UTC-backed picker preserves impossible wall times for explicit validation.
                DatePicker("Date", selection: $wall, displayedComponents: .date)
                    .accessibilityIdentifier("solo.date." + title)
                    .environment(\.timeZone, SoloSchedule.utc.timeZone)
                Toggle("Include time", isOn: $timed)
                if timed {
                    DatePicker("Local time", selection: $wall, displayedComponents: .hourAndMinute)
                        .environment(\.timeZone, SoloSchedule.utc.timeZone)
                    if offsets.count > 1 {
                        Picker("Repeated hour", selection: $offset) {
                            Text("Choose offset").tag(nil as Int?)
                            ForEach(offsets, id: \.self) { seconds in
                                Text(String(format: "UTC%@%02d:%02d", seconds < 0 ? "−" : "+", abs(seconds)/3600, abs(seconds)%3600))
                                    .tag(Optional(seconds))
                            }
                        }
                    }
                }
                if let value { Text(value.display(in: .current)).font(.footnote) }
                if !valid { Text(offsets.isEmpty ? "This time does not exist. Choose another time." : "Choose a UTC offset.").foregroundStyle(.red) }
            }
        }
        .onAppear {
            guard !initialized else { return }
            zone = value?.zoneID ?? zoneID
            if let value {
                wall = SoloSchedule.wall(value.year, value.month, value.day, value.hour ?? 0, value.minute ?? 0) ?? wall
                offset = value.offsetSeconds
                enabled = true
                timed = value.hour != nil
            } else {
                wall = Date().addingTimeInterval(Double(TimeZone(identifier: zone)?.secondsFromGMT() ?? 0))
            }
            initialized = true
        }
        .onChange(of: wall) { _ in recompute() }
        .onChange(of: enabled) { _ in recompute() }
        .onChange(of: timed) { _ in recompute() }
        .onChange(of: zone) { _ in recompute() }
        .onChange(of: offset) { _ in recompute() }
    }

    private func recompute() {
        guard initialized else { return }
        guard enabled else { value = nil; offset = nil; valid = true; return }
        let p = parts
        let previous = value
        if previous?.year != p.year || previous?.month != p.month || previous?.day != p.day ||
            previous?.zoneID != zone || !timed || offsets.count < 2 {
            if previous != nil || offsets.count < 2 { offset = nil }
        }
        value = try? SoloTime(year: p.year!, month: p.month!, day: p.day!,
                              hour: timed ? p.hour : nil, minute: timed ? p.minute : nil,
                              zoneID: zone, offsetSeconds: offset)
        valid = value != nil
    }
}
