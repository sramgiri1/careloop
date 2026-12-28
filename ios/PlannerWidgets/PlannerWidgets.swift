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

    var icon: String {
        switch self {
        case .next: return "clock"
        case .today: return "calendar"
        case .family: return "person.2"
        case .appointments: return "calendar.badge.clock"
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
        switch self {
        case .appointments: return URL(string: "careloop://appointment")
        case .family, .next: return URL(string: "careloop://plan")
        default: return URL(string: "careloop://today")
        }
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
        galleryEntry()
    }

    // WidgetKit's gallery must never read an active family's snapshot.
    private func galleryEntry() -> PlannerEntry {
        let calendar = Calendar.current
        let morning = calendar.startOfDay(for: Date()).addingTimeInterval(8 * 3600)
        let examples = panel == .appointments ? [2, 26] : [-1, 2, 6, 10]
        let rows = examples.enumerated().map { index, hours in
            PlannerSnapshot.Item(id: "sample-\(index)", title: "", receiver: nil,
                                 due: morning.addingTimeInterval(Double(hours * 3600)),
                                 mine: index == 0, canComplete: false, canSnooze: false,
                                 appointment: panel == .appointments, unassigned: index == 2)
        }
        let snapshot = PlannerSnapshot(userID: "", circleID: "", items: rows, updatedAt: morning)
        return PlannerEntry(date: morning, snapshot: snapshot, rows: snapshot.items, filtered: false)
    }

    private func entry(_ filter: PlannerFilter, date: Date, snapshot: PlannerSnapshot?) -> PlannerEntry {
        let scoped = filter.receiver != nil || (filter.onlyMine && panel != .appointments)
        guard let snapshot, snapshot.isCurrent(at: date) else {
            return PlannerEntry(date: date, snapshot: nil, rows: [], filtered: scoped)
        }
        if panel == .appointments && snapshot.visitsAvailable == false {
            return PlannerEntry(date: date, snapshot: nil, rows: [], filtered: scoped)
        }
        let rows = snapshot.items.filter { item in
            if let receiver = filter.receiver, PlannerPerson.key(item, in: snapshot) != receiver.id { return false }
            if panel == .appointments { return item.appointment && (item.due ?? .distantPast) > date }
            if panel == .today {
                return WidgetSummary.inAgenda(item, at: date, onlyMine: filter.onlyMine,
                                              visitsAvailable: snapshot.visitsAvailable == true)
            }
            return !item.appointment && (!filter.onlyMine || item.mine)
        }.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
        return PlannerEntry(date: date, snapshot: snapshot, rows: rows, filtered: scoped)
    }

    func snapshot(for configuration: PlannerFilter, in context: Context) async -> PlannerEntry {
        if context.isPreview { return galleryEntry() }
        return entry(configuration, date: Date(), snapshot: PlannerSnapshot.load())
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
            // Move just past the deadline to avoid missing the change to overdue.
            dates += snapshot.items.compactMap(\.due).map { $0.addingTimeInterval(1) }
                .filter { $0 > now && $0 < expiry }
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
    @Environment(\.showsWidgetContainerBackground) private var showsBackground

    private var accent: Color {
        appearance == .dark ? Color(red: 0.40, green: 0.89, blue: 0.82) : Color(red: 0.02, green: 0.39, blue: 0.37)
    }

    private var countLabel: String {
        let count = entry.rows.count
        if panel == .appointments { return count == 1 ? "1 appointment" : "\(count) appointments" }
        return count == 1 ? "1 open task" : "\(count) open tasks"
    }

    private var isHome: Bool {
        family == .systemSmall || family == .systemMedium || family == .systemLarge
    }

    private var filled: Bool {
        panel == .next && isHome && appearance == .light && showsBackground
    }

    private var period: String {
        WidgetSummary.period(for: entry.rows.first?.due, at: entry.date)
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
        .containerBackground(for: .widget) {
            filled ? Color(red: 0, green: 0.39, blue: 0.36) : Color(uiColor: .systemBackground)
        }
    }

    private var destination: URL? {
        if panel == .next, isHome, entry.snapshot?.detailed == true, let row = entry.rows.first,
           let snapshot = entry.snapshot {
            return URL(string: "careloop://task/\(snapshot.circleID)/\(row.id)")
        }
        return panel.destination
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: entry.snapshot?.detailed == true ? 2 : 6) {
            HStack(spacing: 4) {
                Image(systemName: panel.icon).accessibilityHidden(true)
                Text(panel.name).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if entry.filtered {
                    Image(systemName: "line.3.horizontal.decrease.circle").accessibilityLabel("Filtered")
                }
            }
            .font(.subheadline.bold())
            .foregroundStyle(filled ? Color.white : accent)
            Spacer(minLength: 0)
            if let snapshot = entry.snapshot {
                if entry.rows.isEmpty {
                    Text(emptyLabel).font(.headline).privacySensitive()
                } else {
                    summary(snapshot).privacySensitive()
                }
            } else {
                Label("Open CareLoop to refresh", systemImage: "arrow.clockwise").font(.subheadline)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(filled ? Color.white : Color.primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var emptyLabel: String {
        if entry.filtered { return "No matching items" }
        switch panel {
        case .next, .family: return "No open tasks"
        case .today: return "Nothing due today"
        case .appointments: return "No upcoming visits"
        }
    }

    @ViewBuilder
    private func summary(_ snapshot: PlannerSnapshot) -> some View {
        switch panel {
        case .next:
            Text(snapshot.detailed ? nextHeading : period)
                .font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.7)
            if snapshot.detailed {
                detailedRows(snapshot)
            } else {
                if family == .systemMedium && !typeSize.isAccessibilitySize {
                    let first = entry.rows.first
                    let owner = first?.mine == true ? "Assigned to me" :
                        (first?.unassigned == true ? "Unassigned" : "View task board")
                    Label(owner, systemImage: "person.crop.circle").font(.subheadline)
                } else {
                    Text("View task board").font(.subheadline).lineLimit(2)
                }
            }
        case .appointments:
            if snapshot.detailed {
                if family == .systemSmall, let due = entry.rows.first?.due {
                    Text(due, format: .dateTime.month().day())
                        .font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.7)
                }
                detailedRows(snapshot)
            } else {
                Text(period).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.7)
                Text(countLabel + " ahead").font(.subheadline).lineLimit(2)
                if family == .systemMedium && !typeSize.isAccessibilitySize {
                    let today = entry.rows.filter { row in
                        row.due.map { Calendar.current.isDate($0, inSameDayAs: entry.date) } ?? false
                    }
                    Text("\(today.count) today · View visits").font(.caption).foregroundStyle(.secondary)
                }
            }
        case .today:
            if !snapshot.detailed || (family == .systemLarge && !typeSize.isAccessibilitySize) { daySummary }
            if snapshot.detailed { detailedRows(snapshot) }
        case .family:
            if snapshot.detailed { familyRows }
            else { workload }
        }
    }

    private var nextHeading: String {
        guard let due = entry.rows.first?.due, due >= entry.date,
              Calendar.current.isDate(due, inSameDayAs: entry.date) else { return period }
        return due.formatted(date: .omitted, time: .shortened)
    }

    private var daySummary: some View {
        let visits = entry.rows.filter { $0.appointment }.count
        let parts = (WidgetSummary.dayParts(entry.rows, at: entry.date) +
                     [WidgetSummary.Bucket(id: "Visits", count: visits)]).filter { $0.count > 0 }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 6) {
                ForEach(parts) { part in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(part.count)").font(.title2.bold()).monospacedDigit()
                        Text(part.id).font(.caption).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            HStack(spacing: 3) {
                ForEach(parts) { part in
                    Capsule().fill(part.id == "Overdue" ? Color.orange : accent)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
            if family == .systemLarge && entry.snapshot?.detailed == false && !typeSize.isAccessibilitySize && visits < entry.rows.count {
                Divider()
                workload
            }
        }
    }

    private var workload: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(WidgetSummary.workload(entry.rows)) { group in
                HStack {
                    Text(group.id).font(.subheadline)
                    Spacer()
                    Text("\(group.count)").font(.title3.bold()).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                ProgressView(value: Double(group.count), total: Double(max(1, entry.rows.count)))
                    .tint(accent).accessibilityHidden(true)
            }
        }
    }

    private var familyRows: some View {
        let groups = Dictionary(grouping: entry.rows) { $0.receiverID ?? "" }
        let ordered = groups.keys.sorted { lhs, rhs in
            let first = groups[lhs]?.first?.due ?? Date.distantFuture
            let second = groups[rhs]?.first?.due ?? Date.distantFuture
            return first == second ? lhs < rhs : first < second
        }
        let visible = Array(ordered.prefix(typeSize.isAccessibilitySize ? 2 : 4))
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(visible, id: \.self) { key in
                if let rows = groups[key], let first = rows.first {
                    let overdue = rows.filter { ($0.due ?? Date.distantFuture) < entry.date }.count
                    HStack {
                        Image(systemName: "person.crop.circle").font(.title2).foregroundStyle(accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(first.receiver ?? "Care tasks").font(.headline).lineLimit(1)
                            Text("\(rows.count) open · \(overdue) overdue").font(.caption).lineLimit(1)
                        }
                        Spacer()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if ordered.count > visible.count {
                Text("+\(ordered.count - visible.count) more").font(.caption)
            }
        }
    }

    private func detailedRows(_ snapshot: PlannerSnapshot) -> some View {
        ForEach(Array(entry.rows.prefix(limit))) { item in
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.appointment && panel == .today ? "Visit · \(item.title)" : item.title).font(.subheadline.bold())
                        .lineLimit(family == .systemSmall ? 2 : 1)
                    let detail = metadata(item)
                    if !detail.isEmpty {
                        Text(detail).font(.caption)
                            .foregroundStyle(filled ? Color.white : Color.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !item.appointment && family != .systemSmall && !typeSize.isAccessibilitySize {
                    if item.canComplete { action("done", "checkmark.circle", "Complete", snapshot, item) }
                    if item.canSnooze && panel == .next {
                        action("snooze15", "clock.arrow.circlepath", "Snooze 15 minutes", snapshot, item)
                    }
                }
            }
        }
    }

    private func metadata(_ item: PlannerSnapshot.Item) -> String {
        let time: String? = item.due.flatMap { due in
            let today = Calendar.current.isDate(due, inSameDayAs: entry.date)
            if panel == .next && today && due >= entry.date { return "Today" }
            let short = today || (item.appointment && family == .systemSmall)
            let warning = panel != .next && due < entry.date ? "Overdue · " : ""
            return warning + due.formatted(date: short ? .omitted : .abbreviated, time: .shortened)
        }
        return [time, item.receiver].compactMap { $0 }.joined(separator: " · ")
    }

    private func action(_ name: String, _ icon: String, _ label: String,
                        _ snapshot: PlannerSnapshot, _ item: PlannerSnapshot.Item) -> some View {
        Button(intent: PlannerTaskAction(name, snapshot: snapshot, item: item)) {
            Image(systemName: icon).font(.title2).foregroundStyle(filled ? Color.white : accent)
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
            HStack(spacing: 8) {
                shortcut("Task", "plus", "new-task")
                shortcut("Visit", "calendar", "appointment")
                shortcut("Call", "phone", "call")
            }
            .containerBackground(for: .widget) { Color(uiColor: .systemGroupedBackground) }
        }
        .configurationDisplayName("Quick capture")
        .description("Start a task, plan an appointment or prepare for a call.")
        .supportedFamilies([.systemMedium])
    }

    private func shortcut(_ label: String, _ icon: String, _ host: String) -> some View {
        Link(destination: URL(string: "careloop://" + host)!) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title2).foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color(red: 0, green: 0.39, blue: 0.36), in: Circle())
                Text(label).font(.subheadline.bold()).lineLimit(1).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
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
