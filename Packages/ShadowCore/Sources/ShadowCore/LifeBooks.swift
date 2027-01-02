import Foundation

// The records and rules of the Life bag's other books: calendar, habits, goals, weekly review.

// MARK: - calendar

/// One event: `life-e-ID`.
public struct LifeEvent: LifeRecord, Identifiable {
    public static let prefix = "life-e-"
    public enum Status: String, CaseIterable, Sendable {
        case open, done, cancelled
        public var title: String { self == .open ? "Planned" : rawValue.capitalized }
    }
    public var raw: [String: JSON]
    public init(raw: [String: JSON]) { self.raw = raw }
    public init(id: String = LifeEvent.prefix + newId(), title: String, date: String, start: Int? = nil, end: Int? = nil,
                category: String? = "events", remind: String? = nil, goal: String? = nil) {
        raw = ["id": .string(id), "life": "event", "createdAt": .number(nowMillis()), "title": .string(title), "date": .string(date),
               "cat": .string(category ?? ""), "status": "open"]
        self.start = start; self.end = end; self.remind = remind; self.goal = goal
    }

    public var title: String { get { text("title") } set { put(newValue, "title") } }
    public var notes: String { get { text("note") } set { put(newValue, "note") } }
    /// When it takes place. The reminder keeps its distance.
    public var date: String {
        get { text("date") }
        set {
            guard newValue != date else { return }
            let lead = remindDays
            raw["date"] = .string(newValue)
            if let lead { remind = LifeDate.add(-lead, to: newValue) }
        }
    }
    /// minutes after midnight; nil = all day
    public var start: Int? { get { LifeDate.minutes(some("from")) } set { if newValue != start { raw["from"] = newValue.map { .string(LifeDate.clock($0)) } } } }
    public var end: Int? { get { LifeDate.minutes(some("to")) } set { if newValue != end { raw["to"] = newValue.map { .string(LifeDate.clock($0)) } } } }
    public var category: String? {
        get { raw["cat"]?.string == nil ? "events" : some("cat") }
        set { if newValue != category { raw["cat"] = .string(newValue ?? "") } }
    }
    public var location: String { get { text("place") } set { put(newValue, "place") } }
    public var status: Status {
        get { Status(rawValue: text("status")) ?? .open }
        set { if newValue != status { raw["status"] = .string(newValue.rawValue) } }
    }
    /// The date it reminds from; nil = no reminder. A new one is not dismissed yet.
    public var remind: String? {
        get { some("remind") }
        set { if newValue != remind { put(newValue, "remind"); raw["seen"] = nil } }
    }
    /// How many days before the event that is.
    public var remindDays: Int? { remind.map { LifeDate.number(date) - LifeDate.number($0) } }
    /// its reminder was dismissed
    public var seen: Bool { get { flag("seen") } set { if newValue != seen { raw["seen"] = JSON.bool(true).only(newValue) } } }
    public var goal: String? { get { some("goal") } set { put(newValue, "goal") } }

    /// Among the main tasks of this day: on its own day, and from the reminder's date on until dismissed.
    public func shows(on day: String) -> Bool {
        if deleted || status == .cancelled { return false }
        if date == day { return true }
        guard let r = remind else { return false }
        return r <= day && day < date && status != .done && !seen
    }
    /// All-day ones first, then by time.
    public static func sorted(_ e: [LifeEvent]) -> [LifeEvent] {
        e.sorted { ($0.date, $0.start ?? -1, $0.title, $0.id) < ($1.date, $1.start ?? -1, $1.title, $1.id) }
    }
}

public struct LifeCalendar: Equatable, Sendable {
    /// (the ones that were not deleted)
    public var events: [LifeEvent]
    public init(events: [LifeEvent] = []) { self.events = events.filter { !$0.deleted } }

    public func on(_ date: String) -> [LifeEvent] { LifeEvent.sorted(events.filter { $0.date == date }) }
    public func from(_ a: String, to b: String) -> [LifeEvent] { LifeEvent.sorted(events.filter { $0.date >= a && $0.date <= b }) }
    /// Reminders of later events that show on this day.
    public func reminders(on date: String) -> [LifeEvent] { LifeEvent.sorted(events.filter { $0.date != date && $0.shows(on: date) }) }
}

// MARK: - habits

/// When a habit is due: its own fields, or those it had until a day (`past`).
public protocol LifeSchedule: LifeRecord {}

public enum LifeRepeat: String, CaseIterable, Sendable { case daily, weekdays = "days", perWeek = "times", everyDays = "every" }

extension LifeSchedule {
    public var repeats: LifeRepeat {
        get { LifeRepeat(rawValue: text("freq")) ?? .daily }
        set { if newValue != repeats { raw["freq"] = .string(newValue.rawValue) } }
    }
    /// for `weekdays`: 1 Sunday … 7 Saturday (the record counts from Monday)
    public var weekdays: [Int] {
        get { (raw["days"]?.array ?? []).compactMap(\.whole).filter { (1...7).contains($0) }.map(LifeDate.weekday(shared:)).sorted() }
        set {
            guard Set(newValue) != Set(weekdays) else { return }
            raw["days"] = .array(Set(newValue).map(LifeDate.shared(weekday:)).sorted().map { .number(Double($0)) })
        }
    }
    /// for `perWeek` how many days, for `everyDays` how many days apart
    public var every: Int { get { max(1, whole("n") ?? 1) } set { if newValue != every { put(newValue, "n") } } }
    public var paused: Bool { get { flag("paused") } set { put(newValue, "paused") } }

    var schedule: [String: JSON] { raw.filter { ["freq", "days", "n", "paused"].contains($0.key) } }
}

/// A schedule a habit had, with its last day.
public struct LifePastSchedule: LifeSchedule {
    public var raw: [String: JSON]
    public init(raw: [String: JSON]) { self.raw = raw }
    public var until: String { text("until") }
}

/// What a habit is: `life-h-ID`. What was done of it is in the months' records.
public struct LifeHabit: LifeSchedule, Identifiable {
    public static let prefix = "life-h-"
    public typealias Repeat = LifeRepeat
    public enum Unit: String, CaseIterable, Sendable { case times, minutes = "min", pages }
    public var raw: [String: JSON]
    public init(raw: [String: JSON]) { self.raw = raw }
    public init(id: String = LifeHabit.prefix + newId(), name: String, category: String? = "personal", color: String = "#3fbf7f",
                repeats: LifeRepeat = .daily, weekdays: [Int] = [], every: Int = 3, target: Int = 0, unit: Unit = .times,
                start: String, end: String? = nil, goal: String? = nil) {
        raw = ["id": .string(id), "life": "habit", "createdAt": .number(nowMillis()), "title": .string(name), "plan": .string(category ?? ""),
               "color": .string(color), "freq": .string(repeats.rawValue), "n": .number(Double(every)), "target": .number(Double(target)),
               "unit": .string(unit.rawValue), "start": .string(start), "paused": false]
        self.weekdays = weekdays; self.end = end; self.goal = goal
    }

    public var name: String { get { text("title") } set { put(newValue, "title") } }
    public var notes: String { get { text("note") } set { put(newValue, "note") } }
    /// of the planner's categories
    public var category: String? {
        get { raw["plan"]?.string == nil ? "personal" : some("plan") }
        set { if newValue != category { raw["plan"] = .string(newValue ?? "") } }
    }
    public var color: String { get { some("color") ?? "#3fbf7f" } set { if newValue != color { put(newValue, "color") } } }
    /// how much makes a day complete; 0 = it is done or not
    public var target: Int { get { max(0, whole("target") ?? 0) } set { put(newValue, "target") } }
    public var unit: Unit { get { Unit(rawValue: text("unit")) ?? .times } set { if newValue != unit { raw["unit"] = .string(newValue.rawValue) } } }
    public var start: String { get { text("start") } set { put(newValue, "start") } }
    public var end: String? { get { some("end") } set { put(newValue, "end") } }
    public var goal: String? { get { some("goal") } set { put(newValue, "goal") } }
    public var past: [LifePastSchedule] { records("past") }

    /// The schedule it had on that day.
    public func schedule(on day: String) -> any LifeSchedule {
        if let p = past.first(where: { day <= $0.until }) { return p }
        return self
    }

    func holds(_ day: String) -> Bool { day >= start && (end.map { day <= $0 } ?? true) }

    /// Is it on this day's list? One with a number of days a week stays until the others make that many.
    public func isDue(on day: String, log: LifeHabitLog, firstWeekday: Int) -> Bool {
        guard holds(day) else { return false }
        let s = schedule(on: day)
        if s.paused { return false }
        switch s.repeats {
        case .daily: return true
        case .weekdays: return s.weekdays.contains(LifeDate.weekday(day))
        case .everyDays: return !LifeDate.isDate(start) || (LifeDate.number(day) - LifeDate.number(start)) % s.every == 0
        case .perWeek: return LifeDate.week(of: day, first: firstWeekday).filter { $0 != day && log.isDone(id, on: $0) }.count < s.every
        }
    }

    /// As it is to be saved after a change: a new schedule counts from today, the days before keep the one they had.
    public func saved(over before: LifeHabit?, today: String) -> LifeHabit {
        var h = self
        if h.start.isEmpty { h.start = before?.start ?? today }
        guard let before, before.schedule != h.schedule else { return h }
        var past = before.past
        let yesterday = LifeDate.add(-1, to: today)
        // (changed twice on one day: what it was in between never held)
        if yesterday >= before.start, yesterday > (past.last?.until ?? "") {
            var old = before.schedule
            old["until"] = .string(yesterday)
            past.append(LifePastSchedule(raw: old))
        }
        h.raw["past"] = JSON.array(past.map { .object($0.raw) }).only(!past.isEmpty)
        return h
    }
}

/// What was done in a month: `life-m-2027-01`. A day in `done` is complete, whatever `part` says; `part` is this
/// app's own: how much was done of a habit that asks for an amount.
public struct LifeMonth: LifeRecord {
    public static func recordId(_ month: String) -> String { "life-m-" + month }
    public var raw: [String: JSON]
    public init(raw: [String: JSON]) { self.raw = raw }
    public init() { raw = ["life": "month"] }

    public func days(_ key: String, _ habit: String) -> [String: Int] {
        (raw[key]?[habit]?.object ?? [:]).compactMapValues { $0.whole ?? ($0.truthy ? 1 : nil) }.filter { $0.value > 0 }
    }
    public var habits: Set<String> { Set((raw["done"]?.object ?? [:]).keys).union((raw["part"]?.object ?? [:]).keys) }

    mutating func put(_ key: String, _ habit: String, _ day: String, _ value: Int?) {
        var all = raw[key]?.object ?? [:], days = all[habit]?.object ?? [:]
        guard days[day]?.whole != value else { return }
        days[day] = value.map { .number(Double($0)) }
        all[habit] = .object(days)
        raw[key] = .object(all)
    }
    /// `amount` of the habit on a day ("2027-01-02"); 0 = none.
    public mutating func set(_ h: LifeHabit, on date: String, amount: Int) {
        let day = String(date.suffix(2)), whole = amount >= max(1, h.target)
        put("done", h.id, day, whole ? 1 : nil)
        // (what is complete needs no amount, unless it was more)
        put("part", h.id, day, amount > 0 && (!whole || amount > max(1, h.target)) ? amount : nil)
    }
}

/// The months' records together: by habit, the days it was done and the amounts.
public struct LifeHabitLog: Equatable, Sendable {
    public private(set) var done: [String: Set<String>] = [:]
    public private(set) var part: [String: [String: Int]] = [:]
    public init() {}
    public mutating func add(_ m: LifeMonth, month: String) {
        for h in m.habits {
            done[h, default: []].formUnion(m.days("done", h).keys.map { month + "-" + $0 })
            part[h, default: [:]].merge(m.days("part", h).map { (month + "-" + $0.key, $0.value) }) { _, new in new }
        }
    }
    public func isDone(_ habit: String, on date: String) -> Bool { done[habit]?.contains(date) ?? false }
    /// How much of it: at least its target when it is done, else less than that.
    public func amount(_ h: LifeHabit, on date: String) -> Int {
        let whole = max(1, h.target), n = part[h.id]?[date] ?? 0
        return isDone(h.id, on: date) ? max(whole, n) : min(n, whole - 1)
    }
    public func has(month: String) -> Bool { done.values.contains { $0.contains { $0.hasPrefix(month) } } }
}

/// Counted as the PC does, so both show the same numbers.
public struct LifeHabitStats: Equatable, Sendable {
    public var expected = 0
    public var done = 0
    public init() {}
    public var rate: Double? { expected > 0 ? min(1, Double(done) / Double(expected)) : nil }
    public var missed: Int { max(0, expected - done) }

    /// Only days up to `today` count; today itself only once it is done.
    public static func of(_ h: LifeHabit, log: LifeHabitLog, days: [String], today: String, firstWeekday: Int) -> LifeHabitStats {
        var s = LifeHabitStats()
        var share = 0.0 // of the weeks, when it is due a number of days in one
        for d in days where d <= today {
            let done = log.isDone(h.id, on: d)
            if done { s.done += 1 }
            if d == today && !done { continue }
            let sch = h.schedule(on: d)
            if sch.repeats != .perWeek {
                if done || h.isDue(on: d, log: log, firstWeekday: firstWeekday) { s.expected += 1 }
            } else if !sch.paused, h.holds(d) {
                share += Double(sch.every) / 7
            }
        }
        s.expected += Int(share.rounded())
        if share > 0 { s.expected = max(s.expected, 1) }
        return s
    }

    /// Days done in a row (weeks, for a number of days a week): now, and the longest in the last year.
    /// Today not done yet breaks nothing.
    public static func streaks(_ h: LifeHabit, log: LifeHabitLog, today: String, firstWeekday: Int) -> (now: Int, best: Int) {
        let year = LifeDate.add(-365, to: today)
        var d = LifeDate.isDate(h.start) ? max(year, h.start) : year
        var now = 0, best = 0
        if h.repeats == .perWeek {
            d = LifeDate.week(of: d, first: firstWeekday)[0]
            while d <= today {
                let week = (0..<7).filter { log.isDone(h.id, on: LifeDate.add($0, to: d)) }.count
                let next = LifeDate.add(7, to: d)
                if week >= h.schedule(on: d).every { now += 1 } else if next <= today { now = 0 }
                best = max(best, now)
                d = next
            }
        } else {
            while d <= today {
                if log.isDone(h.id, on: d) { now += 1 }
                else if d < today, h.isDue(on: d, log: log, firstWeekday: firstWeekday) { now = 0 }
                best = max(best, now)
                d = LifeDate.add(1, to: d)
            }
        }
        return (now, best)
    }
}

// MARK: - goals

public struct LifeMilestone: LifeRecord, Identifiable {
    public var raw: [String: JSON]
    public init(raw: [String: JSON]) { self.raw = raw }
    public init(id: String = "s" + newId(), title: String) { raw = ["id": .string(id), "title": .string(title), "done": false] }
    public var title: String { get { text("title") } set { put(newValue, "title") } }
    public var done: Bool { flag("done") }
    /// the day it was reached
    public var doneOn: String? { done ? some("doneOn") : nil }
    public mutating func check(_ on: Bool, today: String) {
        put(on, "done")
        raw["doneOn"] = JSON.string(today).only(on)
    }
}

/// One goal: `life-g-ID`.
public struct LifeGoal: LifeRecord, Identifiable {
    public static let prefix = "life-g-"
    public enum Status: String, CaseIterable, Sendable { case idea, researching, waiting, planned, active, paused, completed, cancelled }
    public enum Level: String, CaseIterable, Sendable { case none = "", year = "annual", month = "monthly" }
    public enum Priority: Int, CaseIterable, Sendable { case low, normal, high }
    public var raw: [String: JSON]
    public init(raw: [String: JSON]) { self.raw = raw }
    public init(id: String = LifeGoal.prefix + newId(), title: String, category: String? = nil, level: Level = .none, parent: String? = nil) {
        raw = ["id": .string(id), "life": "goal", "createdAt": .number(nowMillis()), "title": .string(title), "status": "idea"]
        self.category = category; self.level = level; self.parent = parent
    }

    public var title: String { get { text("title") } set { put(newValue, "title") } }
    public var about: String { get { text("desc") } set { put(newValue, "desc") } }
    public var notes: String { get { text("notes") } set { put(newValue, "notes") } }
    /// a name, not one of the planner's ids
    public var category: String? { get { some("cat") } set { put(newValue, "cat") } }
    public var created: Double { raw["createdAt"]?.double ?? 0 }
    public var target: String? { get { some("target") } set { put(newValue, "target") } }
    public var status: Status { get { Status(rawValue: text("status")) ?? .idea } set { if newValue != status { raw["status"] = .string(newValue.rawValue) } } }
    public var level: Level { get { Level(rawValue: text("level")) ?? .none } set { if newValue != level { put(newValue.rawValue, "level") } } }
    public var priority: Priority {
        get { text("prio") == "high" ? .high : text("prio") == "low" ? .low : .normal }
        set { put(newValue == .normal ? "" : newValue == .high ? "high" : "low", "prio") }
    }
    /// the larger goal it belongs to
    public var parent: String? { get { some("parent") } set { put(newValue, "parent") } }
    public var milestones: [LifeMilestone] { get { records("milestones") } set { put(newValue, "milestones") } }
    /// set by hand, 0…100; used only without milestones
    public var percent: Int? { get { whole("progress").map { min(100, max(0, $0)) } } set { if newValue != percent { put(newValue, "progress") } } }

    /// All of it when completed, else from the milestones, else what you set; nil when there is nothing to measure by.
    public var progress: Double? {
        if status == .completed { return 1 }
        let m = milestones
        if !m.isEmpty { return Double(m.filter(\.done).count) / Double(m.count) }
        return percent.map { Double($0) / 100 }
    }
    /// As it is to be saved: a completed goal has its day.
    public func saved(today: String) -> LifeGoal {
        var g = self
        if g.status != .completed { g.raw["doneOn"] = nil } else if g.some("doneOn") == nil { g.raw["doneOn"] = .string(today) }
        return g
    }
}

public struct LifeGoals: Equatable, Sendable {
    /// (the ones that were not deleted)
    public var goals: [LifeGoal]
    public init(goals: [LifeGoal] = []) { self.goals = goals.filter { !$0.deleted }.sorted { ($0.created, $0.id) < ($1.created, $1.id) } }

    /// Goals that can hold this one: never itself or one that is inside it.
    public func parents(for id: String) -> [LifeGoal] {
        goals.filter { g in
            var cur: String? = g.id, steps = 0
            while let c = cur, steps <= goals.count {
                if c == id { return false }
                cur = goals.first { $0.id == c }?.parent
                steps += 1
            }
            return true
        }
    }
}

// MARK: - weekly review

/// The note of a week: `life-w-` and the week's first day.
public struct LifeWeek: LifeRecord {
    public static func recordId(_ first: String) -> String { "life-w-" + first }
    public var raw: [String: JSON]
    public init(raw: [String: JSON]) { self.raw = raw }
    public init() { raw = ["life": "review"] }
    public var note: String { get { text("note") } set { put(newValue, "note") } }
    public var done: Bool { flag("done") }
    public mutating func finish(today: String) { put(true, "done"); raw["doneOn"] = .string(today) }
}

public struct LifeReview: Sendable {
    public var days: [String]
    public var done: [LifeCarry.Entry] = []
    public var open: [LifeCarry.Entry] = []
    public var carried: [LifeCarry.Entry] = []
    public var dropped: [LifeCarry.Entry] = []
    /// planned minutes by category id ("" = none)
    public var minutes: [String: Int] = [:]
    public var events: [LifeEvent]
    public var milestones: [String] = []
    public var upcoming: [LifeEvent]

    /// The first day of the week that is (or was last) to be reviewed; nil when no review is wanted.
    public static func week(today: String, settings: LifeSettings) -> String? {
        guard settings.reviewOn else { return nil }
        let first = settings.firstWeekday
        // asked on the week's last day, or its first when it looks at the week before, unless another was chosen
        let ask = settings.reviewDay ?? (settings.reviewsPrevious ? first : (first + 5) % 7 + 1)
        let asked = LifeDate.add(-((LifeDate.weekday(today) - ask + 7) % 7), to: today)
        let week = LifeDate.week(of: asked, first: first)[0]
        return settings.reviewsPrevious ? LifeDate.add(-7, to: week) : week
    }

    /// `items`: what a day holds besides its own tasks counts too (events and habits that were given time).
    public init(week first: String, records: [LifeDay], calendar: LifeCalendar, goals: LifeGoals, today: String,
                items: (LifeDay) -> [LifeItem]) {
        let days = (0..<7).map { LifeDate.add($0, to: first) }
        self.days = days
        events = calendar.from(first, to: days[6])
        upcoming = calendar.from(LifeDate.add(1, to: days[6]), to: LifeDate.add(7, to: days[6])).filter { $0.status == .open }
        for d in records.filter({ days.contains($0.date) }).sorted(by: { $0.date < $1.date }) {
            for t in d.tasks {
                let e = LifeCarry.Entry(date: d.date, task: t)
                if t.done { done.append(e) } else if t.to != nil { carried.append(e) } else if t.dropped { dropped.append(e) } else { open.append(e) }
            }
            // what is planned for later is not time already given; what went on to another day was planned here
            if d.date > today { continue }
            for i in d.tasks.map(LifeItem.init) + items(d).filter({ $0.task == nil }) where i.given > 0 { minutes[i.category ?? "", default: 0] += i.given }
        }
        for g in goals.goals {
            milestones += g.milestones.filter { $0.doneOn.map(days.contains) ?? false }.map { g.title + ": " + $0.title }
            if g.status == .completed, let on = g.raw["doneOn"]?.string, days.contains(on) { milestones.append(g.title + ": completed") }
        }
    }
}
