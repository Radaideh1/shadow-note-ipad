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
        return LifeDate.key(p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }
    static func minute(_ date: Date = Date()) -> Int {
        let p = calendar.dateComponents([.hour, .minute], from: date)
        return (p.hour ?? 0) * 60 + (p.minute ?? 0)
    }
    /// When the days around now end, in minutes after their midnight (the store says so).
    static var sleeps: [String: Int] = [:]
    /// The day it is: until you sleep, the night still belongs to the day before (on every device alike).
    static var today: String {
        let now = key(Date())
        return LifeSettings.today(date: now, minute: minute(), sleepBefore: sleeps[LifeDate.add(-1, to: now)] ?? 0)
    }
    /// The date on the wall.
    static var wall: String { key(Date()) }
    /// noon of that day
    static func date(_ key: String) -> Date {
        let n = key.split(separator: "-").compactMap { Int($0) }
        guard n.count == 3 else { return Date() }
        return calendar.date(from: DateComponents(year: n[0], month: n[1], day: n[2], hour: 12)) ?? Date()
    }
    static func add(_ days: Int, to key: String) -> String { LifeDate.add(days, to: key) }
    static func title(_ key: String) -> String {
        date(key).formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
    /// this iPad's minutes ahead of Greenwich on that day
    static func zone(_ key: String) -> Int { TimeZone.current.secondsFromGMT(for: date(key)) / 60 }
    static func prayers(_ key: String, _ settings: LifeSettings) -> [Int] { settings.prayers(key, zone: zone(key)) }
    /// minutes after midnight as a clock time
    static func clock(_ minutes: Int) -> String {
        let m = ((minutes % 1440) + 1440) % 1440
        let d = calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: date(wall)) ?? Date()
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
    /// today (the dashboard shows it whatever day the planner is on)
    private(set) var today = LifeDay(date: LifeDates.today)
    private(set) var settings = LifeSettings(raw: [:])
    /// every day there is a record of, as saved
    private(set) var records: [String: LifeDay] = [:]
    private(set) var calendar = LifeCalendar()
    private(set) var habits: [LifeHabit] = []
    private(set) var goals = LifeGoals()
    private(set) var log = LifeHabitLog()
    private(set) var weeks: [String: LifeWeek] = [:]
    /// the old records are not turned over yet: they are shown, and nothing is changed
    private(set) var readOnly = false

    /// deleted ones: what was done of them is still shown in its months
    @ObservationIgnored private var goneHabits: [LifeHabit] = []
    @ObservationIgnored private var months: [String: LifeMonth] = [:]
    @ObservationIgnored private var model: LibraryModel?
    /// what was read, and the change it was read at: only what changed is read again
    @ObservationIgnored private var cache: [String: (stamp: Double?, raw: [String: JSON])] = [:]

    /// unfinished tasks of the days before today
    var carried: [LifeCarry.Entry] { LifeCarry.open(Array(records.values), before: today.date) }

    // MARK: reading

    func load(_ model: LibraryModel) {
        self.model = model
        model.lifeMover.run(model)
        readOnly = model.lifeMover.waiting
        let shown = model.lifeMover.preview
        var days: [String: LifeDay] = [:], months: [String: LifeMonth] = [:], weeks: [String: LifeWeek] = [:]
        var events: [LifeEvent] = [], all: [LifeHabit] = [], goals: [LifeGoal] = []
        let ids = (model.library?.store.docIds() ?? []).filter { $0.hasPrefix("life-") && !$0.hasPrefix("life-j-") }
        for id in Set(ids).union(shown.keys) {
            func record() -> [String: JSON]? { shown[id] ?? read(id) }
            if id.hasPrefix(LifeDay.recordId("")) {
                let date = String(id.dropFirst(LifeDay.recordId("").count))
                guard LifeDate.isDate(date), var r = record() else { continue }
                r["date"] = .string(date)
                days[date] = LifeDay(raw: r)
            } else if id.hasPrefix(LifeEvent.prefix) {
                if let r = record() { events.append(LifeEvent(raw: r)) }
            } else if id.hasPrefix(LifeHabit.prefix) {
                if let r = record() { all.append(LifeHabit(raw: r)) }
            } else if id.hasPrefix(LifeGoal.prefix) {
                if let r = record() { goals.append(LifeGoal(raw: r)) }
            } else if id.hasPrefix(LifeMonth.recordId("")) {
                if let r = record() { months[String(id.dropFirst(LifeMonth.recordId("").count))] = LifeMonth(raw: r) }
            } else if id.hasPrefix(LifeWeek.recordId("")) {
                if let r = record() { weeks[String(id.dropFirst(LifeWeek.recordId("").count))] = LifeWeek(raw: r) }
            }
        }
        settings = LifeSettings(raw: shown[LifeSettings.recordId] ?? read(LifeSettings.recordId) ?? [:])
        records = days
        calendar = LifeCalendar(events: events)
        all.sort { ($0.raw["createdAt"]?.double ?? 0, $0.id) < ($1.raw["createdAt"]?.double ?? 0, $1.id) }
        habits = all.filter { !$0.deleted }
        goneHabits = all.filter(\.deleted)
        self.goals = LifeGoals(goals: goals)
        self.months = months
        self.weeks = weeks
        count()
        let was = today.date, open = day.date
        nights()
        today = raw(LifeDates.today)
        // the planner was on today: it goes on with the new one
        day = raw(open == was ? today.date : open)
        LifeWeather.shared.refresh(settings)
    }

    /// Something arrived, or a new day began.
    func reload() { if let model { load(model) } }

    func show(_ date: String) { day = raw(date) }

    private func raw(_ date: String) -> LifeDay { records[date] ?? LifeDay(date: date) }

    private func count() {
        var l = LifeHabitLog()
        for (month, m) in months { l.add(m, month: month) }
        log = l
    }

    /// When the days around now end.
    private func nights() {
        let now = LifeDates.wall
        var out: [String: Int] = [:]
        for d in [LifeDate.add(-1, to: now), now, LifeDate.add(1, to: now)] { out[d] = bounds(raw(d)).sleep }
        LifeDates.sleeps = out
    }

    private func refresh() {
        nights()
        today = raw(LifeDates.today)
        day = raw(day.date)
    }

    func bounds(_ d: LifeDay) -> (wake: Int, sleep: Int) { settings.bounds(d, prayers: LifeDates.prayers(d.date, settings)) }

    /// Everything to do on a day: events and reminders, tasks, habits.
    func items(_ d: LifeDay) -> [LifeItem] {
        LifeItem.all(d, events: calendar.events, habits: habits, log: log, firstWeekday: settings.firstWeekday)
    }
    func plan(_ d: LifeDay, _ items: [LifeItem]) -> LifePlan {
        LifePlan(items, bounds: bounds(d), prayers: LifeDates.prayers(d.date, settings))
    }

    // MARK: the planner

    /// Change the day open in the planner, or another one.
    func edit(_ date: String? = nil, _ change: (inout LifeDay) -> Void) {
        let before = raw(date ?? day.date)
        var d = before
        change(&d)
        if d != before { put(d) }
    }

    /// Check something off, or take it back: a habit's check goes to the month, an event's to the event.
    func toggle(_ item: LifeItem, on date: String) {
        switch item.source {
        case .task(let t): edit(date) { d in d.change(t.id) { $0.check(!t.done, today: LifeDates.today) } }
        case .event(var e):
            e.status = e.status == .done ? .open : .done
            save(e)
        case .habit(let h): setAmount(h, on: date, log.isDone(h.id, on: date) ? 0 : max(1, h.target))
        }
    }

    /// An event or a habit leaves this day; itself it stays. A reminder is dismissed.
    func takeOff(_ item: LifeItem, from date: String) {
        if var e = item.event, e.date != date { e.seen = true; save(e) } else { edit(date) { $0.takeOff(item.id) } }
    }

    func addTask(_ task: LifeTask, on date: String, alloc: LifeAlloc? = nil) {
        var t = task
        if let alloc { t.alloc = [alloc] }
        edit(date) { $0.tasks.append(t) }
    }

    /// A task goes to another day (written there first, so it is never in neither).
    func bring(_ id: String, from: String, to: String) {
        guard from != to else { return }
        var a = raw(from), b = raw(to)
        LifeDay.move(id, from: &a, to: &b, today: LifeDates.today)
        if put(b) { put(a) }
    }

    /// Delete a task. On a day that is over it stays as not done, for the review.
    func remove(_ id: String, from date: String) { edit(date) { $0.remove(id, today: LifeDates.today) } }

    @discardableResult
    private func put(_ d: LifeDay) -> Bool {
        guard write(LifeDay.recordId(d.date), d.raw) else { return false }
        records[d.date] = d
        refresh()
        return true
    }

    // MARK: settings

    func save(_ new: LifeSettings) {
        guard new != settings else { return }
        var n = new
        if n.raw["life"] == nil { n.raw["life"] = "settings" }
        if write(LifeSettings.recordId, n.raw) {
            settings = n
            refresh()
            LifeWeather.shared.refresh(n)
        }
    }

    // MARK: calendar

    func save(_ event: LifeEvent) {
        guard calendar.events.first(where: { $0.id == event.id }) != event, write(event.id, event.raw) else { return }
        calendar = LifeCalendar(events: calendar.events.filter { $0.id != event.id } + [event])
    }
    func delete(_ event: LifeEvent) { save(gone(event)) }

    /// A deleted record stays, marked: another device must not bring it back.
    private func gone<T: LifeRecord>(_ r: T) -> T {
        var x = r
        x.raw["deleted"] = true
        x.raw["deletedOn"] = .string(LifeDates.today)
        return x
    }

    /// A new event, with the reminder you chose for new ones.
    func newEvent(_ title: String = "", on date: String, category: String? = "events", goal: String? = nil) -> LifeEvent {
        LifeEvent(title: title, date: date, category: category, remind: LifeDate.add(-settings.lead, to: date), goal: goal)
    }

    /// Events of the next two weeks, and later ones you asked to be reminded of by then.
    /// (A reminder you did not get to stays here until its event.)
    var coming: [LifeEvent] {
        let now = LifeDates.today, last = LifeDate.add(14, to: now)
        return calendar.from(now, to: "9999").filter { $0.status == .open && min($0.date, $0.remind ?? $0.date) <= last }
    }

    // MARK: habits

    func due(on date: String) -> [LifeHabit] {
        habits.filter { log.isDone($0.id, on: date) || $0.isDue(on: date, log: log, firstWeekday: settings.firstWeekday) }
    }
    /// The habits of a month: with the deleted ones that were done in it.
    func habits(in month: String) -> [LifeHabit] {
        habits + goneHabits.filter { h in log.done[h.id]?.contains { $0.hasPrefix(month) } ?? false }
    }
    func stats(_ h: LifeHabit, _ days: [String]) -> LifeHabitStats {
        LifeHabitStats.of(h, log: log, days: days, today: LifeDates.today, firstWeekday: settings.firstWeekday)
    }

    func setAmount(_ h: LifeHabit, on date: String, _ n: Int) {
        let month = LifeDate.month(date)
        var m = months[month] ?? LifeMonth()
        m.set(h, on: date, amount: n)
        guard m != months[month], write(LifeMonth.recordId(month), m.raw) else { return }
        months[month] = m
        count()
    }

    func save(_ habit: LifeHabit) {
        let before = habits.first { $0.id == habit.id }
        guard before != habit else { return }
        let h = habit.saved(over: before, today: LifeDates.today)
        guard write(h.id, h.raw) else { return }
        if let i = habits.firstIndex(where: { $0.id == h.id }) { habits[i] = h } else { habits.append(h) }
    }
    /// The habit goes; what was done stays in the months' records.
    func delete(_ habit: LifeHabit) {
        let h = gone(habit)
        guard write(h.id, h.raw) else { return }
        habits.removeAll { $0.id == h.id }
        goneHabits.append(h)
    }

    // MARK: goals

    func save(_ goal: LifeGoal) {
        let g = goal.saved(today: LifeDates.today)
        guard goals.goals.first(where: { $0.id == g.id }) != g, write(g.id, g.raw) else { return }
        goals = LifeGoals(goals: goals.goals.filter { $0.id != g.id } + [g])
    }
    func delete(_ goal: LifeGoal) { save(gone(goal)) }

    func tasks(for goal: LifeGoal) -> [LifeCarry.Entry] {
        records.values.sorted { $0.date < $1.date }.flatMap { d in
            d.tasks.filter { $0.goal == goal.id && $0.shown }.map { LifeCarry.Entry(date: d.date, task: $0) }
        }
    }
    /// The planner's category with the name the goal is filed under.
    func category(of goal: LifeGoal) -> String? {
        goal.category.flatMap { n in settings.categories.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }?.id }
    }
    /// The names a goal can be filed under.
    var goalNames: [String] {
        var out: [String] = []
        for n in settings.goalNames + settings.categories.map(\.name) + goals.goals.compactMap(\.category)
        where !out.contains(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) { out.append(n) }
        return out
    }

    // MARK: weekly review

    /// The week to look back on, while that is not done yet.
    var reviewDue: String? { LifeReview.week(today: LifeDates.today, settings: settings).flatMap { weeks[$0]?.done == true ? nil : $0 } }

    func editWeek(_ first: String, _ change: (inout LifeWeek) -> Void) {
        let before = weeks[first]
        var w = before ?? LifeWeek()
        change(&w)
        guard w != before ?? LifeWeek(), write(LifeWeek.recordId(first), w.raw) else { return }
        weeks[first] = w
    }

    // MARK: records

    private func read(_ id: String) -> [String: JSON]? {
        guard let library = model?.library else { return nil }
        let stamp = library.docStamp(id)
        if let c = cache[id], c.stamp == stamp { return c.raw }
        guard let raw = library.doc(id)?.raw else { return nil }
        cache[id] = (stamp, raw)
        return raw
    }

    private func write(_ id: String, _ raw: [String: JSON]) -> Bool {
        guard let model, let library = model.library else { return false }
        guard !readOnly else {
            model.notice = "Your Life records are being fetched. You can change them once the server was reached."
            return false
        }
        do {
            var doc = library.doc(id) ?? Doc(raw: [:], strokes: [])
            let stamp = doc.raw["updatedAt"]
            doc.raw = raw
            doc.raw["id"] = .string(id)
            doc.raw["updatedAt"] = stamp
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
        if !s.weather || ProcessInfo.processInfo.arguments.contains("-uitest") { return }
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
        guard s.weather, let r = report, r.city == s.city, Date().timeIntervalSince(r.at) < 24 * 3600 else { return nil }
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
