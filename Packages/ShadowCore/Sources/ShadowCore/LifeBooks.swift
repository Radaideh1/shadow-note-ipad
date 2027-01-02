import Foundation

// The records and rules of the Life bag's other books: calendar, habits, goals, journal, weekly review.

/// Dates written "2027-01-02", counted without time zones or clocks.
public enum LifeDate {
    /// days since 1 January 1970
    public static func number(_ key: String) -> Int {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return 0 }
        let y = p[1] <= 2 ? p[0] - 1 : p[0]
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (p[1] + (p[1] > 2 ? -3 : 9)) + 2) / 5 + p[2] - 1
        return era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468
    }
    public static func key(_ number: Int) -> String {
        let z = number + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let m = mp < 10 ? mp + 3 : mp - 9
        return key(yoe + era * 400 + (m <= 2 ? 1 : 0), m, doy - (153 * mp + 2) / 5 + 1)
    }
    public static func key(_ y: Int, _ m: Int, _ d: Int) -> String {
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return String(repeating: "0", count: max(0, 4 - "\(y)".count)) + "\(y)-" + two(m) + "-" + two(d)
    }
    public static func add(_ days: Int, to key: String) -> String { Self.key(number(key) + days) }
    /// 1 Sunday … 7 Saturday
    public static func weekday(_ key: String) -> Int { ((number(key) + 4) % 7 + 7) % 7 + 1 }
    public static func week(of key: String, first: Int) -> [String] {
        let start = number(key) - (weekday(key) - first + 7) % 7
        return (0..<7).map { Self.key(start + $0) }
    }
    /// "2027-01"
    public static func month(_ key: String) -> String { String(key.prefix(7)) }
    public static func days(ofMonth month: String) -> [String] {
        let first = number(month + "-01"), next = number(addMonths(1, to: month) + "-01")
        return (first..<next).map { key($0) }
    }
    public static func addMonths(_ n: Int, to month: String) -> String {
        let p = month.split(separator: "-").compactMap { Int($0) }
        guard p.count >= 2 else { return month }
        let t = p[0] * 12 + p[1] - 1 + n
        return String(key(t / 12, t % 12 + 1, 1).prefix(7))
    }
}

// MARK: - calendar

public struct LifeEvent: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, CaseIterable, Sendable { case planned, done, cancelled }
    public var id: String
    public var title: String
    public var notes: String
    /// when it takes place
    public var date: String
    /// minutes after midnight; nil = all day
    public var start: Int?
    public var end: Int?
    public var category: String?
    public var location: String
    public var status: Status
    /// remind this many days before; nil = no reminder
    public var remindDays: Int?
    /// a reminder date of its own (put off in the planner, or chosen)
    public var remindOn: String?
    public var goal: String?
    public init(id: String = newId(), title: String, notes: String = "", date: String, start: Int? = nil, end: Int? = nil,
                category: String? = nil, location: String = "", status: Status = .planned,
                remindDays: Int? = nil, remindOn: String? = nil, goal: String? = nil) {
        self.id = id; self.title = title; self.notes = notes; self.date = date; self.start = start; self.end = end
        self.category = category; self.location = location; self.status = status
        self.remindDays = remindDays; self.remindOn = remindOn; self.goal = goal
    }
    public var source: String { "event:" + id }
    public var reminder: String? { remindOn ?? remindDays.map { LifeDate.add(-$0, to: date) } }
}

public struct LifeCalendar: Codable, Equatable, Sendable {
    public var events: [LifeEvent]
    public init(events: [LifeEvent] = []) { self.events = events }

    /// All-day ones first, then by time.
    public func on(_ date: String) -> [LifeEvent] { Self.sorted(events.filter { $0.date == date }) }
    public func from(_ a: String, to b: String) -> [LifeEvent] { Self.sorted(events.filter { $0.date >= a && $0.date <= b }) }
    static func sorted(_ e: [LifeEvent]) -> [LifeEvent] {
        e.sorted { ($0.date, $0.start ?? -1, $0.title) < ($1.date, $1.start ?? -1, $1.title) }
    }
    /// Shown in the planner's main tasks: on the reminder date.
    public func reminders(on date: String) -> [LifeEvent] { Self.sorted(events.filter { $0.status == .planned && $0.reminder == date }) }
}

// MARK: - habits

public struct LifeHabit: Codable, Equatable, Identifiable, Sendable {
    public enum Repeat: String, Codable, CaseIterable, Sendable { case daily, weekdays, perWeek, everyDays }
    public enum Unit: String, Codable, CaseIterable, Sendable { case times, minutes }
    public struct Pause: Codable, Equatable, Sendable {
        public var from: String
        /// the day it went on again; nil = still paused
        public var to: String?
        public init(from: String, to: String? = nil) { self.from = from; self.to = to }
    }
    public var id: String
    public var name: String
    public var notes: String
    public var category: String?
    public var color: String
    public var repeats: Repeat
    /// for `weekdays`: 1 Sunday … 7 Saturday
    public var weekdays: [Int]
    /// for `perWeek` how many days, for `everyDays` how many days apart
    public var every: Int
    /// how much makes a day complete
    public var target: Int
    public var unit: Unit
    public var start: String
    public var end: String?
    public var pauses: [Pause]
    public var goal: String?
    public init(id: String = newId(), name: String, notes: String = "", category: String? = nil, color: String = "#57ab5a",
                repeats: Repeat = .daily, weekdays: [Int] = [], every: Int = 3, target: Int = 1, unit: Unit = .times,
                start: String, end: String? = nil, pauses: [Pause] = [], goal: String? = nil) {
        self.id = id; self.name = name; self.notes = notes; self.category = category; self.color = color
        self.repeats = repeats; self.weekdays = weekdays; self.every = every; self.target = target; self.unit = unit
        self.start = start; self.end = end; self.pauses = pauses; self.goal = goal
    }
    public var source: String { "habit:" + id }
    public var paused: Bool { pauses.last.map { $0.to == nil } ?? false }

    public mutating func setPaused(_ on: Bool, today: String) {
        if on, !paused { pauses.append(Pause(from: today)) }
        if !on, paused { pauses[pauses.count - 1].to = today }
    }

    public func runs(on date: String) -> Bool {
        date >= start && (end.map { date <= $0 } ?? true)
            && !pauses.contains { p in date >= p.from && (p.to.map { date < $0 } ?? true) }
    }

    /// Is it on this day's list by its schedule? (`perWeek`: any day will do.)
    public func scheduled(on date: String) -> Bool {
        guard runs(on: date) else { return false }
        switch repeats {
        case .daily, .perWeek: return true
        case .weekdays: return weekdays.contains(LifeDate.weekday(date))
        case .everyDays: return (LifeDate.number(date) - LifeDate.number(start)) % max(1, every) == 0
        }
    }
}

public struct LifeHabits: Codable, Equatable, Sendable {
    public var habits: [LifeHabit]
    public init(habits: [LifeHabit] = []) { self.habits = habits }
}

/// What was really done in a month: how much, by habit and day. Kept for good.
public struct LifeHabitLog: Codable, Equatable, Sendable {
    public var month: String
    public var counts: [String: [String: Int]]
    public init(month: String, counts: [String: [String: Int]] = [:]) { self.month = month; self.counts = counts }
}

public struct LifeHabitStats: Equatable, Sendable {
    public var expected = 0
    public var done = 0
    public var rate: Double? { expected > 0 ? min(1, Double(done) / Double(expected)) : nil }
    public var missed: Int { max(0, expected - done) }

    /// `counts`: how much on each day. Only days up to `today` count; today itself only once it is done.
    public static func of(_ h: LifeHabit, counts: [String: Int], days: [String], today: String, firstWeekday: Int) -> LifeHabitStats {
        var s = LifeHabitStats()
        func complete(_ d: String) -> Bool { (counts[d] ?? 0) >= max(1, h.target) }
        let past = days.filter { $0 < today || ($0 == today && complete($0)) }
        if h.repeats == .perWeek {
            var weeks: [String: (open: Int, done: Int)] = [:]
            for d in past {
                let w = LifeDate.week(of: d, first: firstWeekday)[0]
                var v = weeks[w] ?? (0, 0)
                if h.runs(on: d) { v.open += 1 }
                if complete(d) { v.done += 1 }
                weeks[w] = v
            }
            for v in weeks.values {
                // a week that is cut short asks for no more than its share
                let asked = Int((Double(h.every * v.open) / 7).rounded())
                s.expected += max(asked, min(v.done, h.every))
                s.done += min(v.done, h.every)
            }
        } else {
            for d in past {
                if complete(d) { s.done += 1; s.expected += 1 } else if h.scheduled(on: d) { s.expected += 1 }
            }
        }
        return s
    }

    /// Days done in a row (weeks, for a number of days a week): now, and the longest. Today not done yet breaks nothing.
    public static func streaks(_ h: LifeHabit, counts: [String: Int], from: String, today: String, firstWeekday: Int) -> (now: Int, best: Int) {
        func complete(_ d: String) -> Bool { (counts[d] ?? 0) >= max(1, h.target) }
        let first = LifeDate.number(max(from, h.start)), last = LifeDate.number(today)
        guard first <= last else { return (0, 0) }
        var now = 0, best = 0
        if h.repeats == .perWeek {
            var d = LifeDate.week(of: LifeDate.key(first), first: firstWeekday)[0]
            while d <= today {
                let week = (0..<7).map { LifeDate.add($0, to: d) }
                if week.filter(complete).count >= h.every { now += 1 }
                else if week[6] < today, week.contains(where: { h.runs(on: $0) }) { now = 0 }
                best = max(best, now)
                d = LifeDate.add(7, to: d)
            }
        } else {
            for n in first...last {
                let d = LifeDate.key(n)
                if complete(d) { now += 1 } else if d != today, h.scheduled(on: d) { now = 0 }
                best = max(best, now)
            }
        }
        return (now, best)
    }

    /// The habits to do on a day. One with a number of days a week stays until that many are done.
    public static func due(_ habits: [LifeHabit], on date: String, counts: [String: [String: Int]], firstWeekday: Int) -> [LifeHabit] {
        habits.filter { h in
            guard h.scheduled(on: date) else { return false }
            guard h.repeats == .perWeek else { return true }
            let others = LifeDate.week(of: date, first: firstWeekday).filter { $0 < date && (counts[h.id]?[$0] ?? 0) >= max(1, h.target) }
            return others.count < h.every
        }
    }
}

// MARK: - goals

public struct LifeMilestone: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    /// the day it was reached
    public var doneOn: String?
    public init(id: String = newId(), title: String, doneOn: String? = nil) { self.id = id; self.title = title; self.doneOn = doneOn }
}

public struct LifeGoal: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, CaseIterable, Sendable { case idea, researching, waiting, planned, active, paused, completed, cancelled }
    public enum Level: String, Codable, CaseIterable, Sendable { case none, year, month }
    public enum Priority: Int, Codable, CaseIterable, Sendable { case low, normal, high }
    public var id: String
    public var title: String
    public var notes: String
    public var category: String?
    public var created: String
    public var target: String?
    public var priority: Priority
    public var status: Status
    public var level: Level
    /// the larger goal it belongs to
    public var parent: String?
    public var milestones: [LifeMilestone]
    /// set by hand, 0…100; used only without milestones
    public var percent: Int?
    public init(id: String = newId(), title: String, notes: String = "", category: String? = nil, created: String, target: String? = nil,
                priority: Priority = .normal, status: Status = .idea, level: Level = .none, parent: String? = nil,
                milestones: [LifeMilestone] = [], percent: Int? = nil) {
        self.id = id; self.title = title; self.notes = notes; self.category = category; self.created = created; self.target = target
        self.priority = priority; self.status = status; self.level = level; self.parent = parent
        self.milestones = milestones; self.percent = percent
    }
    /// From the milestones, else what you set; nil when there is nothing to measure by.
    public var progress: Double? {
        if !milestones.isEmpty { return Double(milestones.filter { $0.doneOn != nil }.count) / Double(milestones.count) }
        return percent.map { Double(min(100, max(0, $0))) / 100 }
    }
}

public struct LifeGoals: Codable, Equatable, Sendable {
    public var goals: [LifeGoal]
    public init(goals: [LifeGoal] = []) { self.goals = goals }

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
    /// Gone for good; the goals inside it stand alone.
    public mutating func remove(_ id: String) {
        goals.removeAll { $0.id == id }
        for i in goals.indices where goals[i].parent == id { goals[i].parent = nil }
    }
}

// MARK: - journal

public struct LifeEntry: Codable, Equatable, Identifiable, Sendable {
    public var date: String
    public var title: String
    public var text: String
    /// ids of picture files, in their order on the page
    public var photos: [String]
    /// the one chosen for the list
    public var thumbnail: String?
    public var event: String?
    public var goal: String?
    public var id: String { date }
    public init(date: String, title: String = "", text: String = "", photos: [String] = []) {
        self.date = date; self.title = title; self.text = text; self.photos = photos
    }
    public var isEmpty: Bool { title.isEmpty && text.isEmpty && photos.isEmpty }
    /// The picture beside the entry in the list (never changes the page). `turn` varies it; 0 = the first.
    public func listPhoto(turn: Int = 0) -> String? {
        if let t = thumbnail, photos.contains(t) { return t }
        return photos.isEmpty ? nil : photos[abs(turn % photos.count)]
    }
}

// MARK: - the planner with what comes from the other books

extension LifeDay {
    /// The day with its reminders and habits among the tasks. They are only shown: `kept(from:)` takes out again
    /// what nobody changed. A record that was deleted leaves today and later; past days stay as they were.
    public func merged(calendar: LifeCalendar, habits: [LifeHabit], due: [LifeHabit], done: Set<String>, today: String) -> LifeDay {
        var d = self
        let gone = Set(hidden ?? [])
        if date >= today {
            let known = Set(calendar.events.map(\.source) + habits.map(\.source))
            let lost = Set(d.tasks.filter { t in t.source.map { !known.contains($0) } ?? false && !t.done }.map(\.id))
            d.tasks.removeAll { lost.contains($0.id) }
            d.blocks.removeAll { lost.contains($0.task) }
        }
        func put(_ source: String, _ title: String, _ list: LifeList, _ category: String?, _ goal: String?) {
            if let i = d.tasks.firstIndex(where: { $0.source == source }) {
                d.tasks[i].title = title
                d.tasks[i].category = category
            } else if !gone.contains(source) {
                d.tasks.append(LifeTask(id: source, title: title, list: list, category: category, source: source, goal: goal))
            }
        }
        for e in calendar.reminders(on: date) { put(e.source, e.title, .main, e.category, e.goal) }
        for h in due { put(h.source, h.name, .side, h.category, h.goal) }
        for i in d.tasks.indices { if let s = d.tasks[i].source, s.hasPrefix("habit:") { d.tasks[i].done = done.contains(String(s.dropFirst(6))) } }
        return d
    }

    /// What is saved after a change to the merged day.
    public func kept(from before: LifeDay) -> LifeDay {
        var d = self
        let now = Set(tasks.compactMap(\.source))
        let off = before.tasks.compactMap(\.source).filter { !now.contains($0) }
        if !off.isEmpty { d.hidden = Array(Set((hidden ?? []) + off)).sorted() }
        d.tasks.removeAll { t in
            guard let s = t.source else { return false }
            let checked = t.done && !s.hasPrefix("habit:")
            return !checked && t.subtasks.isEmpty && t.state == .open && !blocks.contains { $0.task == t.id }
        }
        return d
    }

    /// Move a task one place among the ones of its list.
    public mutating func shift(_ id: String, by step: Int) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        let sibs = tasks.indices.filter { tasks[$0].list == tasks[i].list && tasks[$0].state == .open && tasks[$0].source == nil }
        guard let k = sibs.firstIndex(of: i), sibs.indices.contains(k + step) else { return }
        tasks.swapAt(i, sibs[k + step])
    }
}

// MARK: - weekly review

public struct LifeReview: Equatable, Sendable {
    public var days: [String]
    public var done: [LifeCarry.Entry]
    public var open: [LifeCarry.Entry]
    public var carried: [LifeCarry.Entry]
    /// planned minutes by category id ("" = none)
    public var minutes: [String: Int]
    public var events: [LifeEvent]
    public var milestones: [String]
    public var upcoming: [LifeEvent]

    /// The week to look at, for a day in it or right after it.
    public static func week(today: String, settings: LifeSettings) -> [String] {
        let w = LifeDate.week(of: today, first: settings.firstWeekday)
        return settings.reviewsPrevious == true ? LifeDate.week(of: LifeDate.add(-7, to: today), first: settings.firstWeekday) : w
    }
    /// From the review day on until the week ends, unless it was done.
    public static func isDue(today: String, settings: LifeSettings) -> Bool {
        let day = settings.reviewDay ?? 7
        let since = { (d: Int) in (d - settings.firstWeekday + 7) % 7 }
        return since(LifeDate.weekday(today)) >= since(day) && settings.reviewed != week(today: today, settings: settings)[0]
    }

    public init(days: [String], records: [LifeDay], settings: LifeSettings, calendar: LifeCalendar, goals: LifeGoals, today: String) {
        self.days = days
        let all = records.filter { days.contains($0.date) }.sorted { $0.date < $1.date }
        func pick(_ f: (LifeTask) -> Bool) -> [LifeCarry.Entry] {
            all.flatMap { d in d.tasks.filter(f).map { LifeCarry.Entry(date: d.date, task: $0) } }
        }
        done = pick { $0.done && $0.source?.hasPrefix("habit:") != true }
        open = pick { !$0.done && $0.state == .open && $0.source == nil }
        carried = pick { $0.state == .moved }
        var m: [String: Int] = [:]
        for d in all {
            for b in d.blocks {
                let t = d.minutes(of: b)
                if t > 0 { m[settings.category(d.task(b.task)?.category)?.id ?? "", default: 0] += t }
            }
        }
        minutes = m
        events = calendar.from(days[0], to: days[days.count - 1])
        milestones = goals.goals.flatMap { g in g.milestones.filter { $0.doneOn.map(days.contains) ?? false }.map { g.title + ": " + $0.title } }
        let next = max(LifeDate.add(1, to: days[days.count - 1]), today)
        upcoming = calendar.from(next, to: LifeDate.add(6, to: next)).filter { $0.status == .planned }
    }
}
