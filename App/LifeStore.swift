import Foundation
import Observation
import ShadowCore

/// The Life bag's books. The bag itself is built in: it is no record, so it cannot be moved, deleted or made twice.
enum LifeBook: String, CaseIterable, Identifiable {
    case dashboard, planner, calendar, habits, goals, memories
    static let bagId = "life"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dashboard: return "Dashboard"
        case .planner: return "Daily Planner"
        case .calendar: return "Calendar"
        case .habits: return "Habit Tracker"
        case .goals: return "Goals"
        case .memories: return "Memories & Journal"
        }
    }
    var symbol: String {
        switch self {
        case .dashboard: return "square.grid.2x2"
        case .planner: return "checklist"
        case .calendar: return "calendar"
        case .habits: return "repeat"
        case .goals: return "target"
        case .memories: return "book.pages"
        }
    }
}

/// Dates as the records name them ("2027-01-02") and times as you read them.
enum LifeDates {
    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }
    static func key(_ date: Date) -> String {
        let p = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }
    static var today: String { key(Date()) }
    /// noon of that day
    static func date(_ key: String) -> Date {
        let n = key.split(separator: "-").compactMap { Int($0) }
        guard n.count == 3 else { return Date() }
        return calendar.date(from: DateComponents(year: n[0], month: n[1], day: n[2], hour: 12)) ?? Date()
    }
    static func add(_ days: Int, to key: String) -> String {
        Self.key(calendar.date(byAdding: .day, value: days, to: date(key)) ?? date(key))
    }
    static func title(_ key: String) -> String {
        date(key).formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
    static func prayers(_ key: String, _ settings: LifeSettings) -> [Int] {
        let d = date(key)
        let p = calendar.dateComponents([.year, .month, .day], from: d)
        return settings.prayers(year: p.year ?? 2027, month: p.month ?? 1, day: p.day ?? 1,
                                deviceZone: Double(TimeZone.current.secondsFromGMT(for: d)) / 3600)
    }
    /// minutes after midnight as a clock time
    static func clock(_ minutes: Int) -> String {
        let m = ((minutes % 1440) + 1440) % 1440
        let d = calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: date(today)) ?? Date()
        return d.formatted(date: .omitted, time: .shortened)
    }
    static func span(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }
    static let periods = ["Fajr", "Dhuhr", "Asr", "Maghrib", "Isha"]
}

/// What the Life bag shows and changes. Every change is saved at once and sent like a page.
@Observable
@MainActor
final class LifeStore {
    /// the day open in the planner
    private(set) var day = LifeDay(date: LifeDates.today)
    /// today's record (the dashboard shows it whatever day the planner is on)
    private(set) var today = LifeDay(date: LifeDates.today)
    private(set) var settings = LifeSettings.standard
    /// unfinished tasks of the days before today
    private(set) var carried: [LifeCarry.Entry] = []

    @ObservationIgnored private var model: LibraryModel?
    /// records here that this version cannot read: never written over
    @ObservationIgnored private var unreadable: Set<String> = []

    private static func dayId(_ date: String) -> String { "life-day-" + date }
    private static let settingsId = "life-settings"

    func load(_ model: LibraryModel) {
        self.model = model
        settings = read(Self.settingsId) ?? .standard
        today = record(LifeDates.today)
        day = record(day.date)
        let past = model.library?.store.docIds().filter { $0.hasPrefix("life-day-") && $0 < Self.dayId(LifeDates.today) } ?? []
        carried = LifeCarry.open(past.compactMap { read($0) }, before: LifeDates.today)
    }

    func show(_ date: String) { day = record(date) }

    /// Something arrived, or a new day began.
    func reload() {
        guard let model else { return }
        // the planner was on today: it goes on with the new one
        if day.date == today.date { day = LifeDay(date: LifeDates.today) }
        load(model)
    }

    private func record(_ date: String) -> LifeDay { read(Self.dayId(date)) ?? LifeDay(date: date) }

    func plan(of day: LifeDay) -> LifePlan {
        LifePlan(day: day, settings: settings, prayers: LifeDates.prayers(day.date, settings))
    }

    /// Change the day open in the planner.
    func edit(_ change: (inout LifeDay) -> Void) {
        var d = day
        change(&d)
        guard d != day else { return }
        put(d)
    }

    /// Change today (from the dashboard).
    func editToday(_ change: (inout LifeDay) -> Void) {
        var d = today
        change(&d)
        guard d != today else { return }
        put(d)
    }

    func save(_ new: LifeSettings) {
        guard new != settings else { return }
        if write(Self.settingsId, new) { settings = new }
    }

    /// A carried task goes to `date` (written there first, so it is never in neither).
    func bring(_ entry: LifeCarry.Entry, to date: String) {
        var from = record(entry.date)
        var to = date == day.date ? day : record(date)
        LifeCarry.move(entry.task.id, from: &from, to: &to)
        if put(to) { put(from) }
        carried.removeAll { $0.date == entry.date && $0.task.id == entry.task.id }
    }

    func drop(_ entry: LifeCarry.Entry) {
        var from = record(entry.date)
        guard let i = from.tasks.firstIndex(where: { $0.id == entry.task.id }) else { return }
        from.tasks[i].state = .dropped
        if put(from) { carried.removeAll { $0.date == entry.date && $0.task.id == entry.task.id } }
    }

    @discardableResult
    private func put(_ d: LifeDay) -> Bool {
        guard write(Self.dayId(d.date), d) else { return false }
        if d.date == day.date { day = d }
        if d.date == today.date { today = d }
        return true
    }

    private func read<T: Decodable>(_ id: String) -> T? {
        guard let json = model?.library?.doc(id)?.raw["life"] else { return nil }
        do { return try json.decoded(as: T.self) } catch {
            unreadable.insert(id)
            return nil
        }
    }

    private func write<T: Encodable>(_ id: String, _ value: T) -> Bool {
        guard let model, let library = model.library else { return false }
        guard !unreadable.contains(id) else {
            model.problem = "This was saved by a newer SHIORI. Update this iPad to change it."
            return false
        }
        do {
            var doc = library.doc(id) ?? Doc(raw: ["id": .string(id), "updatedAt": .number(0), "dev": .string(library.device)], strokes: [])
            doc.raw["life"] = try JSON.of(value)
            try library.saveLocal(doc)
            model.pageSaved()
            return true
        } catch {
            model.problem = "Could not save: \(error.localizedDescription)"
            return false
        }
    }
}
