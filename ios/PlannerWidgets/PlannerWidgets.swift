import AppIntents
import SwiftUI
import WidgetKit

private enum Panel: String {
    case next = "Next", today = "Today", family = "Family", appointments = "Appointments"

    var name: LocalizedStringKey {
        switch self {
        case .next: return "Next up"
        case .today: return "Today’s care"
        case .family: return "Family overview"
        case .appointments: return "Appointments"
        }
    }

    var families: [WidgetFamily] {
        switch self {
        case .next: return [.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline, .accessoryCircular]
        case .today: return [.systemMedium, .systemLarge]
        case .family: return [.systemLarge]
        case .appointments: return [.systemSmall, .systemMedium, .accessoryRectangular]
        }
    }

    var destination: URL? {
        URL(string: self == .appointments ? "careloop://appointment" : "careloop://today")
    }
}

struct PlannerPerson: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Care receiver"
    static var defaultQuery = PlannerPersonQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    static func key(_ item: PlannerSnapshot.Item, in snapshot: PlannerSnapshot) -> String? {
        guard let id = item.receiverID else { return nil }
        return [snapshot.userID, snapshot.circleID, id].joined(separator: "/")
    }
}

struct PlannerPersonQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [PlannerPerson] {
        let all = try await suggestedEntities()
        return all.filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [PlannerPerson] {
        guard let snapshot = PlannerSnapshot.load(), snapshot.detailed else { return [] }
        var seen = Set<String>()
        return snapshot.items.compactMap { item in
            guard let key = PlannerPerson.key(item, in: snapshot), let name = item.receiver,
                  seen.insert(key).inserted else { return nil }
            return PlannerPerson(id: key, name: name)
        }
    }
}

struct PlannerFilter: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Choose care tasks"
    static var description = IntentDescription("Show everyone or select one receiver when detailed previews are on.")
    @Parameter(title: "Receiver") var receiver: PlannerPerson?
    @Parameter(title: "Only my assigned tasks", default: false) var onlyMine: Bool
}

private struct PlannerEntry: TimelineEntry {
    let date: Date
    let snapshot: PlannerSnapshot?
    let rows: [PlannerSnapshot.Item]
    let filtered: Bool
}

private struct PlannerProvider: AppIntentTimelineProvider {
    let panel: Panel

    func placeholder(in context: Context) -> PlannerEntry {
        PlannerEntry(date: Date(), snapshot: nil, rows: [], filtered: false)
    }

    private func entry(_ filter: PlannerFilter, date: Date, snapshot: PlannerSnapshot?) -> PlannerEntry {
        let scoped = filter.receiver != nil || (filter.onlyMine && panel != .appointments)
        guard let snapshot, snapshot.isCurrent(at: date) else {
            return PlannerEntry(date: date, snapshot: nil, rows: [], filtered: scoped)
        }
        let rows = snapshot.items.filter { item in
            if let receiver = filter.receiver, PlannerPerson.key(item, in: snapshot) != receiver.id { return false }
            if panel == .appointments { return item.appointment && (item.due ?? .distantPast) > date }
            if item.appointment || (filter.onlyMine && !item.mine) { return false }
            if panel == .today {
                guard let due = item.due else { return false }
                return due < date || Calendar.current.isDate(due, inSameDayAs: date)
            }
            return true
        }.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
        return PlannerEntry(date: date, snapshot: snapshot, rows: rows, filtered: scoped)
    }

    func snapshot(for configuration: PlannerFilter, in context: Context) async -> PlannerEntry {
        entry(configuration, date: Date(), snapshot: PlannerSnapshot.load())
    }

    func timeline(for configuration: PlannerFilter, in context: Context) async -> Timeline<PlannerEntry> {
        let now = Date()
        let snapshot = PlannerSnapshot.load()
        var dates = [now]
        if let snapshot {
            let expiry = snapshot.expiresAt
            if let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end, midnight < expiry {
                dates.append(midnight)
            }
            dates += snapshot.items.compactMap(\.due).filter { $0 > now && $0 < expiry }
            dates.append(expiry)
        }
        let entries = Set(dates).sorted().map { entry(configuration, date: $0, snapshot: snapshot) }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(900)))
    }
}

private struct PlannerCard: View {
    let panel: Panel
    let entry: PlannerEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var appearance

    private var accent: Color {
        appearance == .dark ? Color(red: 0.40, green: 0.89, blue: 0.82) : Color(red: 0.02, green: 0.39, blue: 0.37)
    }

    private var countLabel: String {
        let count = entry.rows.count
        if panel == .appointments { return count == 1 ? "1 appointment" : "\(count) appointments" }
        return count == 1 ? "1 open task" : "\(count) open tasks"
    }

    private var limit: Int {
        if panel == .next || family == .systemSmall || typeSize.isAccessibilitySize { return 1 }
        return family == .systemLarge ? 4 : 2
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    if entry.snapshot != nil { Text("\(entry.rows.count)").font(.headline).privacySensitive() }
                    else { Image(systemName: "checklist") }
                }
                .accessibilityLabel(entry.snapshot == nil ? "Open CareLoop" : countLabel)
            case .accessoryInline:
                Text(entry.snapshot == nil ? "Open CareLoop" : "CareLoop · " + countLabel).privacySensitive()
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Text("CareLoop").font(.headline)
                    Text(entry.snapshot == nil ? "Open to refresh" : countLabel).privacySensitive()
                }
            default:
                content
            }
        }
        .widgetURL(destination)
        .containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
    }

    private var destination: URL? {
        if panel == .next, entry.snapshot?.detailed == true, let row = entry.rows.first,
           let snapshot = entry.snapshot {
            return URL(string: "careloop://task/\(snapshot.circleID)/\(row.id)")
        }
        return panel.destination
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(panel.name).font(.subheadline.bold()).foregroundStyle(accent)
                Spacer(minLength: 0)
                if family != .systemSmall, let updated = entry.snapshot?.updatedAt {
                    Text(updated, style: .time).font(.caption2).foregroundStyle(.secondary)
                        .accessibilityLabel("Updated at \(updated.formatted(date: .omitted, time: .shortened))")
                }
            }
            if let snapshot = entry.snapshot {
                if !snapshot.detailed || entry.rows.isEmpty {
                    Spacer(minLength: 0)
                    Text(entry.rows.isEmpty && entry.filtered ? "No matching items" : countLabel)
                        .font(.headline).privacySensitive()
                    Text("View in CareLoop").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(entry.rows.prefix(limit))) { item in
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.headline).lineLimit(family == .systemSmall ? 2 : 1)
                                Text(metadata(item)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .privacySensitive()
                            if !item.appointment && family != .systemSmall && !typeSize.isAccessibilitySize {
                                if item.canComplete {
                                    action("done", "checkmark.circle", "Complete", snapshot, item)
                                }
                                if item.canSnooze && panel == .next {
                                    action("snooze15", "clock.arrow.circlepath", "Snooze 15 minutes", snapshot, item)
                                }
                            }
                        }
                    }
                }
            } else {
                Spacer(minLength: 0)
                Label("Open CareLoop to refresh", systemImage: "arrow.clockwise").font(.subheadline)
            }
            Spacer(minLength: 0)
        }
    }

    private func metadata(_ item: PlannerSnapshot.Item) -> String {
        let time = item.due.map { due in
            (due <= entry.date ? "Overdue · " : "") + due.formatted(date: .abbreviated, time: .shortened)
        } ?? "Anytime"
        return [item.receiver, time].compactMap { $0 }.joined(separator: " · ")
    }

    private func action(_ name: String, _ icon: String, _ label: String,
                        _ snapshot: PlannerSnapshot, _ item: PlannerSnapshot.Item) -> some View {
        Button(intent: PlannerTaskAction(name, snapshot: snapshot, item: item)) {
            Image(systemName: icon).font(.title2).foregroundStyle(accent)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label + " " + item.title)
        .privacySensitive()
    }
}

private struct TaskPanel: Widget {
    init(panel: Panel) { self.panel = panel }
    init() { self.init(panel: .next) }
    let panel: Panel
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "careloop." + panel.rawValue, intent: PlannerFilter.self,
                               provider: PlannerProvider(panel: panel)) { entry in
            PlannerCard(panel: panel, entry: entry)
        }
        .configurationDisplayName(Text(panel.name))
        .description("Current circle. Task details are hidden unless you enable previews in CareLoop.")
        .supportedFamilies(panel.families)
    }
}

private struct QuickEntry: TimelineEntry { let date: Date }
private struct QuickProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickEntry { QuickEntry(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (QuickEntry) -> Void) { completion(placeholder(in: context)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickEntry>) -> Void) {
        completion(Timeline(entries: [placeholder(in: context)], policy: .never))
    }
}

private struct QuickCapture: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "careloop.capture", provider: QuickProvider()) { _ in
            VStack(alignment: .leading, spacing: 0) {
                shortcut("New task", "plus.circle", "new-task")
                shortcut("Appointment", "calendar", "appointment")
                shortcut("Prepare call", "phone", "call")
            }
            .containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
        }
        .configurationDisplayName("Quick capture")
        .description("Start a task, plan an appointment or prepare for a call.")
        .supportedFamilies([.systemMedium])
    }

    private func shortcut(_ label: String, _ icon: String, _ host: String) -> some View {
        Link(destination: URL(string: "careloop://" + host)!) {
            Label(label, systemImage: icon).font(.subheadline.bold())
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }
}

@main
struct CareLoopWidgets: WidgetBundle {
    var body: some Widget {
        TaskPanel(panel: .next)
        TaskPanel(panel: .today)
        TaskPanel(panel: .family)
        TaskPanel(panel: .appointments)
        QuickCapture()
    }
}
