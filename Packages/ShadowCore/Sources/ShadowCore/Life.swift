import Foundation

// The Daily Planner: one record for each day ("life-d-2027-01-02") with its tasks and the time given to them.
// Events and habits are never written among the tasks: they are worked out when a day is shown, and only what
// belongs to them on that day (their time, or that they were taken off) is kept, in `extra`.

public enum LifePeriod {
    public static let keys = ["fajr", "dhuhr", "asr", "maghrib", "isha"]
    public static func index(_ key: String) -> Int? { keys.firstIndex(of: key) }
}

public enum LifeList: String, CaseIterable, Sendable {
    case main, study, side
    public var title: String {
        switch self {
        case .main: return "Main tasks"
        case .study: return "Study"
        case .side: return "Side tasks"
        }
    }
}

public struct LifeSubtask: LifeRecord, Identifiable {
    public var raw: [String: JSON]
    public init(raw: [String: JSON]) { self.raw = raw }
    public init(id: String = "s" + newId(), title: String, minutes: Int = 0, done: Bool = false) {
        raw = ["id": .string(id), "title": .string(title), "min": .number(Double(minutes)), "done": .bool(done)]
    }
    public var title: String { get { text("title") } set { put(newValue, "title") } }
    public var minutes: Int { get { max(0, whole("min") ?? 0) } set { put(newValue, "min") } }
    public var done: Bool { get { flag("done") } set { put(newValue, "done") } }
}

/// Time given to something in one of the five periods.
public struct LifeAlloc: LifeRecord {
    public var raw: [String: JSON]
    public init(raw: [String: JSON]) { self.raw = raw }
    public init(period: Int, minutes: Int, part: String? = nil) {
        raw = ["p": .string(LifePeriod.keys[min(max(period, 0), 4)]), "min": .number(Double(min(1440, max(1, minutes))))]
        if let part { raw["sub"] = .string(part) }
    }
    /// 0 Fajr … 4 Isha; nil = a name this version does not know
    public var period: Int? { LifePeriod.index(text("p")) }
    public var minutes: Int { max(0, whole("min") ?? 0) }
    /// the step it is for
    public var part: String? { some("sub") }
    /// Another period, time or step; the rest as it was.
    public func changed(period: Int, minutes: Int, part: String?) -> LifeAlloc {
        var a = self
        a.raw.merge(LifeAlloc(period: period, minutes: minutes).raw) { _, new in new }
        a.raw["sub"] = part.map(JSON.string)
        return a
    }
}

public struct LifeTask: LifeRecord, Identifiable {
    public var raw: [String: JSON]
    public init(raw: [String: JSON]) { self.raw = raw }
    public init(id: String = "t" + newId(), title: String, list: LifeList, category: String? = nil, done: Bool = false,
                minutes: Int = 0, subtasks: [LifeSubtask] = [], from: String? = nil, goal: String? = nil, event: String? = nil) {
        raw = ["id": .string(id), "area": .string(list.rawValue), "title": .string(title), "cat": .string(category ?? ""),
               "min": .number(Double(minutes)), "done": .bool(done)]
        self.subtasks = subtasks; self.from = from; self.goal = goal; self.event = event
    }

    public var title: String { get { text("title") } set { put(newValue, "title") } }
    public var list: LifeList {
        get { LifeList(rawValue: text("area")) ?? .main }
        set { if newValue != list { raw["area"] = .string(newValue.rawValue) } }
    }
    public var category: String? { get { some("cat") } set { put(newValue, "cat") } }
    public var done: Bool { flag("done") }
    public mutating func check(_ on: Bool, today: String) {
        put(on, "done")
        raw["doneOn"] = JSON.string(today).only(on)
    }
    public var subtasks: [LifeSubtask] { get { records("subs") } set { put(newValue, "subs") } }
    /// its own time, when its steps have none
    public var minutes: Int { get { max(0, whole("min") ?? 0) } set { put(newValue, "min") } }
    /// how long it takes: its steps together, else its own time
    public var length: Int {
        let parts = subtasks.reduce(0) { $0 + $1.minutes }
        return parts > 0 ? parts : minutes
    }
    public var alloc: [LifeAlloc] {
        get { records("alloc") }
        set { if newValue != alloc { raw["alloc"] = JSON.array(newValue.map { .object($0.raw) }).only(!newValue.isEmpty) } }
    }
    /// the day it went on to (it stays here for the review)
    public var to: String? { some("to") }
    /// the first day it was on
    public var from: String? { get { some("from") } set { put(newValue, "from") } }
    /// taken off a day that was over
    public var dropped: Bool { flag("drop") }
    public var shown: Bool { !dropped && to == nil }
    public var left: Bool { shown && !done }
    public var note: String { get { text("note") } set { put(newValue, "note") } }
    public var goal: String? { get { some("goal") } set { put(newValue, "goal") } }
    public var event: String? { get { some("event") } set { put(newValue, "event") } }
    /// Time given to a step that is gone is the whole task's.
    mutating func tidy() {
        let parts = Set(subtasks.map(\.id))
        alloc = alloc.map { a in
            guard let p = a.part, !parts.contains(p) else { return a }
            var b = a
            b.raw["sub"] = nil
            return b
        }
    }
}

public struct LifeDay: LifeRecord {
    public static func recordId(_ date: String) -> String { "life-d-" + date }
    public var raw: [String: JSON]
    public init(raw: [String: JSON]) { self.raw = raw }
    public init(date: String, tasks: [LifeTask] = []) {
        raw = ["life": "day", "date": .string(date)]
        if !tasks.isEmpty { self.tasks = tasks }
    }

    public var date: String { some("date") ?? String(id.dropFirst(7)) }
    public var tasks: [LifeTask] { get { records("tasks") } set { put(newValue, "tasks") } }
    public func task(_ id: String) -> LifeTask? { tasks.first { $0.id == id && $0.to == nil } }

    public var extra: [String: JSON] { raw["extra"]?.object ?? [:] }
    public func isOff(_ id: String) -> Bool { extra[id]?["off"]?.truthy ?? false }
    private mutating func changeExtra(_ id: String, _ change: (inout [String: JSON]) -> Void) {
        var all = extra, x = all[id]?.object ?? [:]
        change(&x)
        all[id] = .object(x)
        raw["extra"] = .object(all)
    }
    /// The event or habit itself stays.
    public mutating func takeOff(_ id: String) { changeExtra(id) { $0["off"] = true; $0["alloc"] = nil } }

    /// The time given to a task, or to an event or a habit (by its whole id).
    public func alloc(_ id: String) -> [LifeAlloc] {
        if let t = task(id) { return t.alloc }
        return (extra[id]?["alloc"]?.array ?? []).compactMap { $0.object.map(LifeAlloc.init(raw:)) }
    }
    public mutating func setAlloc(_ id: String, _ new: [LifeAlloc]) {
        guard new != alloc(id) else { return }
        if task(id) != nil { change(id) { $0.alloc = new } } else if id.hasPrefix("life-") {
            changeExtra(id) { x in x["alloc"] = JSON.array(new.map { .object($0.raw) }).only(!new.isEmpty) }
        }
    }

    public mutating func change(_ id: String, _ edit: (inout LifeTask) -> Void) {
        var all = tasks
        guard let i = all.firstIndex(where: { $0.id == id && $0.to == nil }) else { return }
        edit(&all[i])
        all[i].tidy()
        tasks = all
    }

    /// this day only: minutes after its midnight. Both or none.
    public var own: (wake: Int, sleep: Int)? {
        guard let w = whole("wake"), let s = whole("sleep") else { return nil }
        return (w, s)
    }
    public mutating func setOwn(_ b: (wake: Int, sleep: Int)?) { put(b?.wake, "wake"); put(b?.sleep, "sleep") }

    /// Take a task away. On a day that is over it stays as not done, for the review.
    public mutating func remove(_ id: String, today: String) {
        guard let t = task(id) else { return }
        if date < today { change(id) { $0.raw["drop"] = true } } else { tasks.removeAll { $0 == t } }
    }

    /// Move a task one place among the shown ones of its list.
    public mutating func shift(_ id: String, by step: Int) {
        var all = tasks
        guard let i = all.firstIndex(where: { $0.id == id && $0.shown }) else { return }
        let sibs = all.indices.filter { all[$0].list == all[i].list && all[$0].shown }
        guard let k = sibs.firstIndex(of: i), sibs.indices.contains(k + step) else { return }
        all.swapAt(i, sibs[k + step])
        tasks = all
    }

    /// A task goes to another day, without the time it was given. Save `new` first: if anything stops in between,
    /// the task is there twice and not gone.
    public static func move(_ id: String, from old: inout LifeDay, to new: inout LifeDay, today: String) {
        guard old.date != new.date, let t = old.task(id) else { return }
        var copy = t
        for k in ["alloc", "drop"] { copy.raw[k] = nil }
        if t.from == nil { copy.from = old.date }
        new.tasks = new.tasks.filter { $0.id != id } + [copy] // (back to where it was)
        // planned for later after all: nothing to remember
        if old.date < today { old.change(id) { $0.raw["to"] = .string(new.date) } } else { old.tasks.removeAll { $0 == t } }
    }
}

/// Something to do on a day: a task, or an event or habit that shows there.
public struct LifeItem: Identifiable, Equatable, Sendable {
    public enum Source: Equatable, Sendable { case task(LifeTask), event(LifeEvent), habit(LifeHabit) }
    public let id: String
    public let source: Source
    public let list: LifeList
    public let title: String
    public let category: String?
    /// how long it is meant to take; 0 = not said
    public let minutes: Int
    public let done: Bool
    public let alloc: [LifeAlloc]
    public var given: Int { alloc.reduce(0) { $0 + $1.minutes } }
    public var task: LifeTask? { if case .task(let t) = source { return t }; return nil }
    public var event: LifeEvent? { if case .event(let e) = source { return e }; return nil }
    public var habit: LifeHabit? { if case .habit(let h) = source { return h }; return nil }

    init(_ t: LifeTask) {
        id = t.id; source = .task(t); list = t.list; title = t.title; category = t.category
        minutes = t.length; done = t.done; alloc = t.alloc
    }

    /// All there is to do on a day: its events and reminders, its tasks, its habits.
    public static func all(_ day: LifeDay, events: [LifeEvent], habits: [LifeHabit], log: LifeHabitLog, firstWeekday: Int) -> [LifeItem] {
        var out: [LifeItem] = []
        for e in LifeEvent.sorted(events.filter { $0.shows(on: day.date) }) where !day.isOff(e.id) {
            var long = 0
            if e.date == day.date, let a = e.start, let b = e.end, b > a { long = b - a }
            out.append(LifeItem(id: e.id, source: .event(e), title: e.title, category: e.category, minutes: long, done: e.status == .done, alloc: day.alloc(e.id)))
        }
        out += day.tasks.filter(\.shown).map(LifeItem.init)
        for h in habits where !h.deleted {
            let done = log.isDone(h.id, on: day.date)
            guard done || (h.isDue(on: day.date, log: log, firstWeekday: firstWeekday) && !day.isOff(h.id)) else { continue }
            out.append(LifeItem(id: h.id, source: .habit(h), title: h.name, category: h.category,
                                minutes: h.unit == .minutes ? h.target : 0, done: done, alloc: day.alloc(h.id)))
        }
        return out
    }

    private init(id: String, source: Source, title: String, category: String?, minutes: Int, done: Bool, alloc: [LifeAlloc]) {
        self.id = id; self.source = source; list = .main; self.title = title; self.category = category
        self.minutes = minutes; self.done = done; self.alloc = alloc
    }
}

/// The day cut into its five periods, and what is planned in them.
public struct LifePlan: Sendable {
    public struct Period: Equatable, Sendable {
        public var start: Int
        public var end: Int
        public var planned: Int
        public var length: Int { max(0, end - start) }
        public var over: Int { max(0, planned - length) }
    }
    public var wake: Int
    public var sleep: Int
    public var periods: [Period]
    /// planned minutes by category id ("" = none), largest first
    public var byCategory: [(id: String, minutes: Int)]

    public var planned: Int { periods.reduce(0) { $0 + $1.planned } }
    public var length: Int { max(0, sleep - wake) }
    public var free: Int { max(0, length - planned) }
    public var over: Int { max(0, planned - length) }

    public init(_ items: [LifeItem], bounds: (wake: Int, sleep: Int), prayers: [Int]) {
        wake = bounds.wake; sleep = bounds.sleep
        // the first begins with the day and the last ends with it
        let cuts = [min(prayers[0], wake), prayers[1], prayers[2], prayers[3], prayers[4], max(prayers[4], sleep)]
        periods = (0..<5).map { i in
            Period(start: min(max(cuts[i], bounds.wake), bounds.sleep), end: min(max(cuts[i + 1], bounds.wake), bounds.sleep), planned: 0)
        }
        var totals: [String: Int] = [:]
        for item in items {
            for a in item.alloc {
                guard let p = a.period, a.minutes > 0 else { continue }
                periods[p].planned += a.minutes
                totals[item.category ?? "", default: 0] += a.minutes
            }
        }
        byCategory = Self.sorted(totals)
    }

    public static func sorted(_ totals: [String: Int]) -> [(id: String, minutes: Int)] {
        totals.map { (id: $0.key, minutes: $0.value) }.sorted { $0.minutes == $1.minutes ? $0.id < $1.id : $0.minutes > $1.minutes }
    }
}

public enum LifeCarry {
    public struct Entry: Equatable, Sendable {
        public var date: String
        public var task: LifeTask
        public init(date: String, task: LifeTask) { self.date = date; self.task = task }
    }

    /// Not done on a day that is over, and not decided about yet; oldest first.
    public static func open(_ days: [LifeDay], before date: String) -> [Entry] {
        days.filter { $0.date < date }.sorted { $0.date < $1.date }.flatMap { d in
            d.tasks.filter(\.left).map { Entry(date: d.date, task: $0) }
        }
    }
}

extension JSON {
    /// Any record of ours as JSON, and back.
    public static func of<T: Encodable>(_ value: T) throws -> JSON { try parse(JSONEncoder().encode(value)) }
    public func decoded<T: Decodable>(as type: T.Type) throws -> T { try JSONDecoder().decode(T.self, from: data()) }
}
