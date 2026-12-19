import Foundation

struct SoloPerson: Identifiable, Codable, Equatable {
    var id = UUID()
    var nickname: String
    var zoneID: String
    var archived = false
    var label = ""
}
struct SoloNote: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var capturedAt = Date()
    var reviewed = false
    var personIDs: [UUID] = []
}
enum SoloKind: String, Codable, CaseIterable { case promise, question, call }
enum SoloStatus: String, Codable { case open, completed, uncovered, shared }
struct SoloItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var personID: UUID
    var kind: SoloKind
    var action: String
    var status: SoloStatus = .open
    var noteID: UUID?
    var deadline: SoloTime?
    var eventTime: SoloTime?
    var reminder: SoloReminder?
    var seriesID: UUID?
    var occurrenceDate: String?
    var unscheduled = false
    var sharedID: UUID?
}
enum SoloChange: String, Codable { case added, edited, completed, handoff }
struct SoloEvent: Identifiable, Codable, Equatable {
    var id: Int { sequence }
    let sequence: Int
    let personID, itemID: UUID
    let change: SoloChange
    let committedAt: Date
    let sharedVersion: Int?
    let sourceTime: Date?
}
struct SoloSnapshot: Codable, Equatable {
    var people: [SoloPerson] = []
    var notes: [SoloNote] = []
    var items: [SoloItem] = []
    var series: [SoloSeries] = []
    private(set) var events: [SoloEvent] = []
    private(set) var checkpoints: [UUID: Int] = [:]
    private var sequence = 0
    private var versions: [UUID: Int] = [:]

    func displayName(_ personID: UUID) -> String {
        guard let person = people.first(where: { $0.id == personID }) else { return "Unassigned" }
        return person.label.isEmpty ? person.nickname : "\(person.nickname) · \(person.label)"
    }

    mutating func save(_ item: SoloItem) {
        record(item, version: nil, sourceTime: nil)
    }

    @discardableResult
    mutating func applyShared(_ item: SoloItem, version: Int, sourceTime: Date) -> Bool {
        guard let shared = item.sharedID, version > (versions[shared] ?? -1) else { return false }
        if let previous = items.first(where: { $0.sharedID == shared }), previous.id != item.id {
            return false
        }
        versions[shared] = version
        record(item, version: version, sourceTime: sourceTime)
        return true
    }

    private mutating func record(_ item: SoloItem, version: Int?, sourceTime: Date?) {
        let index = items.firstIndex { $0.id == item.id }
        let previous = index.map { items[$0] }
        if previous == item && version == nil { return }
        let moved = previous != nil && previous?.personID != item.personID
        if moved { events.removeAll { $0.itemID == item.id } }
        if let index { items[index] = item } else { items.append(item) }
        let change: SoloChange
        if version != nil { change = .handoff }
        else if previous == nil || moved { change = .added }
        else if item.status == .completed && previous?.status != .completed { change = .completed }
        else { change = .edited }
        sequence += 1
        events.append(SoloEvent(sequence: sequence, personID: item.personID, itemID: item.id,
                                change: change, committedAt: Date(), sharedVersion: version, sourceTime: sourceTime))
    }

    mutating func removeNote(_ id: UUID) {
        notes.removeAll { $0.id == id }
        for i in items.indices where items[i].noteID == id { items[i].noteID = nil }
        for i in series.indices where series[i].template.noteID == id { series[i].template.noteID = nil }
    }

    mutating func removeItem(_ id: UUID) {
        if let item = items.first(where: { $0.id == id }), let key = item.occurrenceDate,
           let i = series.firstIndex(where: { $0.id == item.seriesID }) {
            series[i].skipped.insert(key)
        }
        items.removeAll { $0.id == id }
        events.removeAll { $0.itemID == id }
    }

    mutating func markCall(_ personID: UUID) { checkpoints[personID] = sequence }

    func changes(_ personID: UUID) -> [SoloEvent] {
        guard let checkpoint = checkpoints[personID] else { return [] }
        var seen = Set<UUID>()
        return events.reversed().filter {
            $0.personID == personID && $0.sequence > checkpoint && seen.insert($0.itemID).inserted
        }
    }
}

extension SoloSnapshot {
    mutating func save(_ note: SoloNote) {
        if let index = notes.firstIndex(where: { $0.id == note.id }) {
            notes[index] = note
        } else { notes.append(note) }
    }

    @discardableResult
    mutating func save(_ person: SoloPerson) -> Bool {
        let name = person.label.isEmpty ? person.nickname : "\(person.nickname) · \(person.label)"
        guard !person.nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              TimeZone(identifier: person.zoneID) != nil,
              !people.contains(where: { $0.id != person.id && displayName($0.id).localizedCaseInsensitiveCompare(name) == .orderedSame })
        else { return false }
        if let i = people.firstIndex(where: { $0.id == person.id }) {
            people[i] = person
        } else { people.append(person) }
        return true
    }
}
