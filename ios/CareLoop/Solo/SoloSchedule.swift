import Foundation

enum SoloScheduleError: LocalizedError {
    case invalidDate, invalidZone, nonexistentTime, chooseOffset

    var errorDescription: String? {
        switch self {
        case .invalidDate: return "Enter a valid local date and time."
        case .invalidZone: return "Choose a valid time zone."
        case .nonexistentTime: return "This time does not exist on this date. Choose another time."
        case .chooseOffset: return "Choose the UTC offset for this local time."
        }
    }
}

struct SoloTime: Codable, Equatable {
    let year, month, day: Int
    let hour, minute: Int?
    let zoneID: String
    let offsetSeconds: Int?
    let instant: Date?

    init(year: Int, month: Int, day: Int, hour: Int? = nil, minute: Int? = nil,
         zoneID: String, offsetSeconds: Int? = nil) throws {
        guard TimeZone(identifier: zoneID) != nil else { throw SoloScheduleError.invalidZone }
        guard (hour == nil) == (minute == nil),
              let wall = SoloSchedule.wall(year, month, day, hour ?? 0, minute ?? 0)
        else { throw SoloScheduleError.invalidDate }
        self.year = year
        self.month = month
        self.day = day
        self.hour = hour
        self.minute = minute
        self.zoneID = zoneID
        if let hour, let minute {
            let candidates = SoloSchedule.offsets(year: year, month: month, day: day, hour: hour, minute: minute, zoneID: zoneID)
            guard !candidates.isEmpty else { throw SoloScheduleError.nonexistentTime }
            guard let selected = offsetSeconds ?? (candidates.count == 1 ? candidates.first : nil),
                  candidates.contains(selected) else { throw SoloScheduleError.chooseOffset }
            self.offsetSeconds = selected
            instant = wall.addingTimeInterval(-Double(selected))
        } else {
            self.offsetSeconds = nil
            instant = nil
        }
    }

    func display(in viewerZone: TimeZone) -> String {
        guard let instant, let local = TimeZone(identifier: zoneID) else {
            return String(format: "%04d-%02d-%02d", year, month, day) + " " + zoneID
        }
        func formatted(_ zone: TimeZone) -> String {
            let formatter = DateFormatter()
            formatter.timeZone = zone
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return formatter.string(from: instant) + " " + zone.identifier
        }
        return local.identifier == viewerZone.identifier ? formatted(local) : formatted(local) + " / " + formatted(viewerZone)
    }
}

enum SoloReminder: Codable, Equatable {
    case atDeadline, before(seconds: Int), custom(Date)

    func fireDate(for item: SoloItem) -> Date? {
        let base = item.kind == .call ? item.eventTime?.instant ?? item.deadline?.instant : item.deadline?.instant
        switch self {
        case .custom(let date): return date
        case .atDeadline: return base
        case .before(let seconds): return seconds >= 0 ? base?.addingTimeInterval(-Double(seconds)) : nil
        }
    }
}

struct SoloSeries: Identifiable, Codable, Equatable {
    var id = UUID()
    var template: SoloItem
    var anchor: SoloTime
    var skipped: Set<String> = []
    var endBefore: String?
    var scheduledThrough: String?
}

enum SoloSchedule {
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    static func wall(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date? {
        let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        guard let date = utc.date(from: parts) else { return nil }
        let actual = utc.dateComponents([.year,.month,.day,.hour,.minute], from: date)
        guard actual.year == year, actual.month == month, actual.day == day,
              actual.hour == hour, actual.minute == minute else { return nil }
        return date
    }

    static func offsets(year: Int, month: Int, day: Int, hour: Int, minute: Int, zoneID: String) -> [Int] {
        guard let zone = TimeZone(identifier: zoneID), let wall = wall(year, month, day, hour, minute) else { return [] }
        let nearby = [-86400.0, 0, 86400].map { zone.secondsFromGMT(for: wall.addingTimeInterval($0)) }
        return Set(nearby).filter { zone.secondsFromGMT(for: wall.addingTimeInterval(-Double($0))) == $0 }.sorted(by: >)
    }

    private static func shifted(_ time: SoloTime, days: Int) throws -> SoloTime {
        let wallDate = wall(time.year, time.month, time.day, 0, 0)!
        let date = utc.date(byAdding: .day, value: days, to: wallDate)!
        let c = utc.dateComponents([.year,.month,.day], from: date)
        return try SoloTime(year: c.year!, month: c.month!, day: c.day!, hour: time.hour, minute: time.minute,
                            zoneID: time.zoneID, offsetSeconds: days == 0 ? time.offsetSeconds : nil)
    }

    static func refresh(_ snapshot: inout SoloSnapshot, now: Date = Date()) {
        for index in snapshot.series.indices {
            let series = snapshot.series[index]
            guard let zone = TimeZone(identifier: series.anchor.zoneID),
                  let start = wall(series.anchor.year, series.anchor.month, series.anchor.day, 0, 0) else { continue }
            var local = utc
            local.timeZone = zone
            let today = utc.date(from: local.dateComponents([.year,.month,.day], from: now))!
            let elapsed = utc.dateComponents([.day], from: start, to: today).day ?? 0
            let first = max(0, (elapsed + 6) / 7) * 7
            let horizon = max(0, elapsed) + 55
            guard first <= horizon else { continue }
            for days in stride(from: first, through: horizon, by: 7) {
                let date = utc.date(byAdding: .day, value: days, to: start)!
                let c = utc.dateComponents([.year,.month,.day], from: date)
                let key = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
                if let end = series.endBefore, key >= end { break }
                snapshot.series[index].scheduledThrough = key
                guard !series.skipped.contains(key),
                      !snapshot.items.contains(where: { $0.seriesID == series.id && $0.occurrenceDate == key }) else { continue }
                var item = series.template
                item.id = UUID()
                item.seriesID = series.id
                item.occurrenceDate = key
                let due = item.deadline
                let event = item.eventTime
                item.deadline = due.flatMap { try? shifted($0, days: days) }
                item.eventTime = event.flatMap { try? shifted($0, days: days) }
                item.unscheduled = (due != nil && item.deadline == nil) || (event != nil && item.eventTime == nil)
                if case .custom(let original)? = item.reminder, let anchor = series.anchor.instant {
                    let occurrence = try? shifted(series.anchor, days: days)
                    item.reminder = occurrence?.instant.map { .custom($0.addingTimeInterval(original.timeIntervalSince(anchor))) }
                }
                snapshot.save(item)
            }
        }
    }

    static func skip(_ item: SoloItem, in snapshot: inout SoloSnapshot) {
        guard item.status == .open, item.sharedID == nil, let key = item.occurrenceDate,
              let index = snapshot.series.firstIndex(where: { $0.id == item.seriesID }) else { return }
        snapshot.series[index].skipped.insert(key)
        snapshot.removeItem(item.id)
    }

    static func editOnce(_ replacement: SoloItem, in snapshot: inout SoloSnapshot) {
        guard let old = snapshot.items.first(where: { $0.id == replacement.id }), old.status == .open,
              old.sharedID == nil else { return }
        var edited = replacement
        edited.seriesID = old.seriesID
        edited.occurrenceDate = old.occurrenceDate
        snapshot.save(edited)
    }

    static func editFuture(from item: SoloItem, template: SoloItem, anchor: SoloTime,
                           in snapshot: inout SoloSnapshot, now: Date = Date()) {
        guard let cutoff = item.occurrenceDate, let index = snapshot.series.firstIndex(where: { $0.id == item.seriesID }) else { return }
        snapshot.series[index].endBefore = cutoff
        snapshot.series[index].scheduledThrough = nil
        var next = SoloSeries(template: template, anchor: anchor)
        next.template.status = .open
        next.template.sharedID = nil
        for existing in snapshot.items where existing.seriesID == item.seriesID && (existing.occurrenceDate ?? "") >= cutoff {
            if existing.status == .open && existing.sharedID == nil {
                snapshot.removeItem(existing.id)
            } else if let key = existing.occurrenceDate {
                next.skipped.insert(key)
            }
        }
        snapshot.series.append(next)
        refresh(&snapshot, now: now)
    }
}
