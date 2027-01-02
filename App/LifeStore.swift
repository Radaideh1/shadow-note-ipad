import Foundation
import Observation
import ShadowCore

/// The Life bag's books. The bag itself is built in: it is no record, so it cannot be moved, deleted or made twice.
enum LifeBook: String, CaseIterable, Identifiable {
    case dashboard, planner, calendar, habits, goals, memories, review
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
        case .review: return "Weekly Review"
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
        case .review: return "calendar.badge.checkmark"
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
    /// the day open in the planner, with its reminders and habits
    private(set) var day = LifeDay(date: LifeDates.today)
    /// today (the dashboard shows it whatever day the planner is on)
    private(set) var today = LifeDay(date: LifeDates.today)
    private(set) var settings = LifeSettings.standard
    /// every day there is a record of, as saved
    private(set) var records: [String: LifeDay] = [:]
    private(set) var calendar = LifeCalendar()
    private(set) var habits: [LifeHabit] = []
    /// how much was done, by habit and day (the last year)
    private(set) var counts: [String: [String: Int]] = [:]
    private(set) var goals = LifeGoals()
    /// the journal, newest first (read when it is opened)
    private(set) var entries: [LifeEntry] = []

    @ObservationIgnored private var model: LibraryModel?
    /// records here that this version cannot read: never written over
    @ObservationIgnored private var unreadable: Set<String> = []
    @ObservationIgnored private var journalRead = false
    /// what was read, and the change it was read at: only what changed is read again
    @ObservationIgnored private var decoded: [String: (stamp: Double?, value: Any)] = [:]

    /// unfinished tasks of the days before today
    var carried: [LifeCarry.Entry] { LifeCarry.open(Array(records.values), before: today.date) }

    private static func dayId(_ date: String) -> String { "life-day-" + date }
    private static func entryId(_ date: String) -> String { "life-journal-" + date }

    // MARK: reading

    func load(_ model: LibraryModel) {
        self.model = model
        settings = read("life-settings") ?? .standard
        calendar = read("life-calendar") ?? LifeCalendar()
        habits = (read("life-habits") as LifeHabits?)?.habits ?? []
        goals = read("life-goals") ?? LifeGoals()
        let now = LifeDates.today
        let ids = model.library?.store.docIds() ?? []
        records = [:]
        counts = [:]
        let oldest = "life-log-" + LifeDate.addMonths(-12, to: LifeDate.month(now))
        for id in ids {
            if id.hasPrefix("life-day-") {
                if let d: LifeDay = read(id) { records[d.date] = d }
            } else if id.hasPrefix("life-log-"), id >= oldest, let log: LifeHabitLog = read(id) {
                for (habit, days) in log.counts { counts[habit, default: [:]].merge(days) { _, new in new } }
            }
        }
        if journalRead { readJournal() }
        today = shown(now)
        day = shown(day.date)
        LifeWeather.shared.refresh(settings)
    }

    /// Something arrived, or a new day began.
    func reload() {
        guard let model else { return }
        // the planner was on today: it goes on with the new one
        if day.date == today.date { day = LifeDay(date: LifeDates.today) }
        load(model)
    }

    func readJournal() {
        journalRead = true
        let ids = model?.library?.store.docIds().filter { $0.hasPrefix("life-journal-") } ?? []
        entries = ids.compactMap { read($0) as LifeEntry? }.filter { !$0.isEmpty }.sorted { $0.date > $1.date }
    }

    func show(_ date: String) { day = shown(date) }

    func plan(of day: LifeDay) -> LifePlan {
        LifePlan(day: day, settings: settings, prayers: LifeDates.prayers(day.date, settings))
    }

    private func raw(_ date: String) -> LifeDay { records[date] ?? LifeDay(date: date) }

    private func shown(_ date: String) -> LifeDay {
        let done = Set(habits.filter { isDone($0, on: date) }.map(\.id))
        return raw(date).merged(calendar: calendar, habits: habits, due: due(on: date), done: done, today: LifeDates.today)
    }

    private func refresh() {
        today = shown(today.date)
        day = shown(day.date)
    }

    // MARK: the planner

    /// Change the day open in the planner.
    func edit(_ change: (inout LifeDay) -> Void) { edit(day, change) }

    private func edit(_ before: LifeDay, _ change: (inout LifeDay) -> Void) {
        var d = before
        change(&d)
        guard d != before else { return }
        put(d.kept(from: before))
    }

    /// Check a task off, or take it back: a habit's goes to the habit.
    func toggle(_ task: LifeTask, on date: String) {
        if let s = task.source, s.hasPrefix("habit:"), let h = habits.first(where: { $0.source == s }) {
            setCount(h, on: date, isDone(h, on: date) ? 0 : max(1, h.target))
            return
        }
        edit(date == day.date ? day : shown(date)) { d in
            if let i = d.tasks.firstIndex(where: { $0.id == task.id }) { d.tasks[i].done.toggle() }
        }
    }

    func addTask(_ task: LifeTask, on date: String, block: (period: Int, minutes: Int)? = nil) {
        var d = raw(date)
        d.tasks.append(task)
        if let block { d.blocks.append(LifeBlock(task: task.id, period: block.period, minutes: block.minutes)) }
        put(d)
    }

    /// A task goes to another day (written there first, so it is never in neither).
    func bring(_ id: String, from: String, to: String) {
        guard from != to else { return }
        var a = raw(from), b = raw(to)
        LifeCarry.move(id, from: &a, to: &b)
        if put(b) { put(a) }
    }

    func drop(_ id: String, from date: String) {
        var d = raw(date)
        guard let i = d.tasks.firstIndex(where: { $0.id == id }) else { return }
        d.tasks[i].state = .dropped
        put(d)
    }

    @discardableResult
    private func put(_ d: LifeDay) -> Bool {
        guard write(Self.dayId(d.date), d) else { return false }
        records[d.date] = d
        refresh()
        return true
    }

    // MARK: settings

    func save(_ new: LifeSettings) {
        guard new != settings else { return }
        if write("life-settings", new) {
            settings = new
            refresh()
            LifeWeather.shared.refresh(new)
        }
    }

    // MARK: calendar

    func save(_ event: LifeEvent) {
        var c = calendar
        if let i = c.events.firstIndex(where: { $0.id == event.id }) { c.events[i] = event } else { c.events.append(event) }
        put(c)
    }

    func delete(_ event: LifeEvent) {
        var c = calendar
        c.events.removeAll { $0.id == event.id }
        put(c)
    }

    private func put(_ c: LifeCalendar) {
        guard c != calendar, write("life-calendar", c) else { return }
        calendar = c
        refresh()
    }

    /// Events of the next two weeks, and later ones you asked to be reminded of by then.
    /// (A reminder you did not get to stays here until its event.)
    var coming: [LifeEvent] {
        let now = LifeDates.today, last = LifeDate.add(14, to: now)
        return calendar.from(now, to: "9999").filter { $0.status == .planned && min($0.date, $0.reminder ?? $0.date) <= last }
    }

    func event(of task: LifeTask) -> LifeEvent? { task.source.flatMap { s in calendar.events.first { $0.source == s } } }

    // MARK: habits

    func due(on date: String) -> [LifeHabit] {
        LifeHabitStats.due(habits, on: date, counts: counts, firstWeekday: settings.firstWeekday)
    }
    func count(_ h: LifeHabit, on date: String) -> Int { counts[h.id]?[date] ?? 0 }
    func isDone(_ h: LifeHabit, on date: String) -> Bool { count(h, on: date) >= max(1, h.target) }

    func setCount(_ h: LifeHabit, on date: String, _ n: Int) {
        let month = LifeDate.month(date)
        var log: LifeHabitLog = read("life-log-" + month) ?? LifeHabitLog(month: month)
        log.counts[h.id, default: [:]][date] = n > 0 ? n : nil
        guard write("life-log-" + month, log) else { return }
        counts[h.id, default: [:]][date] = n > 0 ? n : nil
        refresh()
    }

    func save(_ habit: LifeHabit) {
        var all = habits
        if let i = all.firstIndex(where: { $0.id == habit.id }) { all[i] = habit } else { all.append(habit) }
        put(all)
    }
    /// The habit goes; what was done stays in the months' records.
    func delete(_ habit: LifeHabit) { put(habits.filter { $0.id != habit.id }) }

    private func put(_ all: [LifeHabit]) {
        guard all != habits, write("life-habits", LifeHabits(habits: all)) else { return }
        habits = all
        refresh()
    }

    // MARK: goals

    func save(_ goal: LifeGoal) {
        var g = goals
        if let i = g.goals.firstIndex(where: { $0.id == goal.id }) { g.goals[i] = goal } else { g.goals.append(goal) }
        if g != goals, write("life-goals", g) { goals = g }
    }
    func delete(_ goal: LifeGoal) {
        var g = goals
        g.remove(goal.id)
        if write("life-goals", g) { goals = g }
    }
    func goal(_ id: String?) -> LifeGoal? { goals.goals.first { $0.id == id } }

    func tasks(for goal: LifeGoal) -> [LifeCarry.Entry] {
        records.values.sorted { $0.date < $1.date }.flatMap { d in
            d.tasks.filter { $0.goal == goal.id && $0.state == .open && $0.source == nil }.map { LifeCarry.Entry(date: d.date, task: $0) }
        }
    }

    // MARK: journal

    /// (all of it once the journal was opened, else that day's record)
    func entry(_ date: String) -> LifeEntry { entries.first { $0.date == date } ?? read(Self.entryId(date)) ?? LifeEntry(date: date) }

    func save(_ entry: LifeEntry) {
        guard entry != self.entry(entry.date), write(Self.entryId(entry.date), entry) else { return }
        entries.removeAll { $0.date == entry.date }
        if !entry.isEmpty {
            entries.insert(entry, at: entries.firstIndex { $0.date < entry.date } ?? entries.count)
        }
    }

    /// Keep a picture as a file of the library. Returns its id.
    func addPhoto(_ jpeg: Data) -> String? {
        guard let model, let library = model.library else { return nil }
        let id = Library.newFileId()
        do {
            try library.store.saveFile(FileMeta(id: id, name: "Journal photo.jpg", type: "image/jpeg", size: jpeg.count), bytes: jpeg)
            library.addSavedFile(id)
            return id
        } catch {
            model.problem = "Could not save the photo: \(error.localizedDescription)"
            return nil
        }
    }
    func photoURL(_ id: String) -> URL? { model?.library?.store.fileURL(id: id) }

    // MARK: records

    private func read<T: Decodable>(_ id: String) -> T? {
        guard let library = model?.library else { return nil }
        let stamp = library.docStamp(id)
        if let d = decoded[id], d.stamp == stamp, let value = d.value as? T { return value }
        guard let json = library.doc(id)?.raw["life"] else { return nil }
        do {
            let value = try json.decoded(as: T.self)
            unreadable.remove(id)
            decoded[id] = (stamp, value)
            return value
        } catch {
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

// MARK: - weather

/// The city's weather from Open-Meteo (free, no account). Only the chosen city's place is sent, never where you are.
@Observable
@MainActor
final class LifeWeather {
    static let shared = LifeWeather()

    struct Day: Codable, Equatable { var date: String, code: Int, high: Double, low: Double }
    struct Report: Codable, Equatable {
        var city: String
        var at: Date
        var now: Double
        var code: Int
        var days: [Day]
    }
    private(set) var report: Report?
    @ObservationIgnored private var asking = false
    @ObservationIgnored private var lastTry = Date.distantPast
    @ObservationIgnored private var lastCity = ""

    private init() {
        report = UserDefaults.standard.data(forKey: "life.weather").flatMap { try? JSONDecoder().decode(Report.self, from: $0) }
    }

    /// At most once an hour (after a failure, not again for five minutes).
    func refresh(_ s: LifeSettings) {
        if s.weatherOff == true || ProcessInfo.processInfo.arguments.contains("-uitest") { return }
        if let r = report, r.city == s.city, Date().timeIntervalSince(r.at) < 3600 { return }
        if asking || (lastCity == s.city && Date().timeIntervalSince(lastTry) < 300) { return }
        guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(s.latitude)&longitude=\(s.longitude)&current=temperature_2m,weather_code&daily=weather_code,temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=7") else { return }
        asking = true
        lastTry = Date()
        lastCity = s.city
        let city = s.city
        Task {
            defer { asking = false }
            struct Answer: Decodable {
                struct Current: Decodable { var temperature_2m: Double, weather_code: Int }
                struct Daily: Decodable { var time: [String], weather_code: [Int], temperature_2m_max: [Double], temperature_2m_min: [Double] }
                var current: Current
                var daily: Daily
            }
            guard let (data, _) = try? await URLSession.shared.data(from: url), let a = try? JSONDecoder().decode(Answer.self, from: data) else { return }
            let n = min(a.daily.time.count, a.daily.weather_code.count, a.daily.temperature_2m_max.count, a.daily.temperature_2m_min.count)
            let days = (0..<n).map { Day(date: a.daily.time[$0], code: a.daily.weather_code[$0], high: a.daily.temperature_2m_max[$0], low: a.daily.temperature_2m_min[$0]) }
            let r = Report(city: city, at: Date(), now: a.current.temperature_2m, code: a.current.weather_code, days: days)
            report = r
            UserDefaults.standard.set(try? JSONEncoder().encode(r), forKey: "life.weather")
        }
    }

    /// The report for the chosen city, if it is not too old to say anything.
    func current(_ s: LifeSettings) -> Report? {
        guard s.weatherOff != true, let r = report, r.city == s.city, Date().timeIntervalSince(r.at) < 24 * 3600 else { return nil }
        return r
    }

    static func look(_ code: Int) -> (symbol: String, name: String) {
        switch code {
        case 0: return ("sun.max", "Clear")
        case 1, 2: return ("cloud.sun", "Partly cloudy")
        case 3: return ("cloud", "Cloudy")
        case 45, 48: return ("cloud.fog", "Fog")
        case 51...57: return ("cloud.drizzle", "Drizzle")
        case 61...67, 80...82: return ("cloud.rain", "Rain")
        case 71...77, 85, 86: return ("cloud.snow", "Snow")
        case 95...99: return ("cloud.bolt.rain", "Thunderstorm")
        default: return ("cloud", "Cloudy")
        }
    }
}
