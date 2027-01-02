import Foundation

// The Life bag's own records and rules. Each is kept as one page record with no item ("life-settings",
// "life-day-2027-01-02"), in its `life` field, so it is saved and synced like a page.
// (A field added later must be optional: a record written without it has to stay readable.)

public struct LifeCategory: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var color: String
    public init(id: String = newId(), name: String, color: String) {
        self.id = id; self.name = name; self.color = color
    }
}

public enum LifeList: String, Codable, CaseIterable, Sendable {
    case main, study, side
    public var title: String {
        switch self {
        case .main: return "Main tasks"
        case .study: return "Study"
        case .side: return "Side tasks"
        }
    }
}

public struct LifeSubtask: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var minutes: Int
    public var done: Bool
    public init(id: String = newId(), title: String, minutes: Int = 0, done: Bool = false) {
        self.id = id; self.title = title; self.minutes = minutes; self.done = done
    }
}

public struct LifeTask: Codable, Equatable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case open, moved, dropped }
    public var id: String
    public var title: String
    public var list: LifeList
    public var category: String?
    public var done: Bool
    public var subtasks: [LifeSubtask]
    /// the day it was carried over from
    public var from: String?
    public var state: State
    /// "event:<id>" or "habit:<id>": shown here for that record, which stays where it is
    public var source: String?
    /// the goal it works towards
    public var goal: String?
    public init(id: String = newId(), title: String, list: LifeList, category: String? = nil, done: Bool = false,
                subtasks: [LifeSubtask] = [], from: String? = nil, state: State = .open,
                source: String? = nil, goal: String? = nil) {
        self.id = id; self.title = title; self.list = list; self.category = category; self.done = done
        self.subtasks = subtasks; self.from = from; self.state = state; self.source = source; self.goal = goal
    }
    public var subtaskMinutes: Int { subtasks.reduce(0) { $0 + $1.minutes } }
}

/// Time given to a task in one of the five periods.
public struct LifeBlock: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var task: String
    /// 0 Fajr, 1 Dhuhr, 2 Asr, 3 Maghrib, 4 Isha
    public var period: Int
    public var minutes: Int
    public init(id: String = newId(), task: String, period: Int, minutes: Int) {
        self.id = id; self.task = task; self.period = period; self.minutes = minutes
    }
}

/// When the day starts or ends: around a prayer (offset 0 follows it) or at a fixed time.
public struct LifeBound: Codable, Equatable, Sendable {
    public var fixed: Bool
    /// 0…4 as above
    public var prayer: Int
    /// minutes before (negative) or after the prayer
    public var offset: Int
    /// minutes after midnight, when fixed
    public var clock: Int
    public init(fixed: Bool = false, prayer: Int = 0, offset: Int = 0, clock: Int = 0) {
        self.fixed = fixed; self.prayer = prayer; self.offset = offset; self.clock = clock
    }
    public func time(_ prayers: [Int]) -> Int {
        fixed ? clock : prayers[min(max(prayer, 0), 4)] + offset
    }
}

public struct LifeDay: Codable, Equatable, Sendable {
    public var date: String
    public var tasks: [LifeTask]
    public var blocks: [LifeBlock]
    /// this day only, when it differs from the usual
    public var wake: LifeBound?
    public var sleep: LifeBound?
    /// sources taken off this day (the event or habit itself is untouched)
    public var hidden: [String]?
    public init(date: String, tasks: [LifeTask] = [], blocks: [LifeBlock] = []) {
        self.date = date; self.tasks = tasks; self.blocks = blocks
    }

    public func task(_ id: String) -> LifeTask? { tasks.first { $0.id == id } }

    /// Tasks shown in a list (not the ones moved away or removed).
    public func open(_ list: LifeList) -> [LifeTask] { tasks.filter { $0.list == list && $0.state == .open } }

    public mutating func remove(task id: String) {
        tasks.removeAll { $0.id == id }
        blocks.removeAll { $0.task == id }
    }

    /// The time a block counts for: its own, else what its task's subtasks add up to.
    public func minutes(of block: LifeBlock) -> Int {
        block.minutes > 0 ? block.minutes : (task(block.task)?.subtaskMinutes ?? 0)
    }
}

public struct LifeSettings: Codable, Equatable, Sendable {
    public var city: String
    public var latitude: Double
    public var longitude: Double
    /// hours from Greenwich; nil = this iPad's time zone
    public var zone: Double?
    public var method: PrayerMethod
    public var wake: LifeBound
    public var sleep: LifeBound
    public var categories: [LifeCategory]
    // added later, so optional: older records do not have them
    /// 1 Sunday … 7 Saturday
    public var weekStart: Int?
    public var reviewDay: Int?
    /// the review looks back at the week before (else at the current one)
    public var reviewsPrevious: Bool?
    /// first day of the last week reviewed
    public var reviewed: String?
    public var weatherOff: Bool?
    public var forecastDays: Int?
    public var hidePastEvents: Bool?
    public var variedThumbnails: Bool?
    /// the dashboard's parts in their order; the ones not named are hidden
    public var widgets: [String]?

    public var firstWeekday: Int { weekStart ?? 1 }

    public static let standard = LifeSettings(
        city: "Amman", latitude: 31.95, longitude: 35.93, zone: 3, method: .jordan,
        wake: LifeBound(prayer: 0), sleep: LifeBound(prayer: 4, offset: 240),
        categories: [LifeCategory(id: "study", name: "Study", color: "#539bf5"),
                     LifeCategory(id: "project", name: "Projects", color: "#986ee2"),
                     LifeCategory(id: "personal", name: "Personal", color: "#57ab5a"),
                     LifeCategory(id: "reading", name: "Reading", color: "#f0883e")])

    public func category(_ id: String?) -> LifeCategory? { categories.first { $0.id == id } }

    /// Fajr, Dhuhr, Asr, Maghrib, Isha in minutes after midnight.
    public func prayers(year: Int, month: Int, day: Int, deviceZone: Double) -> [Int] {
        PrayerTimes.compute(year: year, month: month, day: day, latitude: latitude, longitude: longitude,
                            zone: zone ?? deviceZone, method: method)
    }
}

/// The day cut into its five periods, and what is planned in them.
public struct LifePlan: Equatable, Sendable {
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

    public static func == (a: LifePlan, b: LifePlan) -> Bool {
        a.wake == b.wake && a.sleep == b.sleep && a.periods == b.periods
            && a.byCategory.map(\.id) == b.byCategory.map(\.id) && a.byCategory.map(\.minutes) == b.byCategory.map(\.minutes)
    }

    public init(day: LifeDay, settings: LifeSettings, prayers: [Int]) {
        let wake = (day.wake ?? settings.wake).time(prayers)
        var sleep = (day.sleep ?? settings.sleep).time(prayers)
        // going to bed after midnight
        while sleep <= wake { sleep += 24 * 60 }
        let cuts = [wake, prayers[1], prayers[2], prayers[3], prayers[4], sleep]
        var periods: [Period] = []
        for i in 0..<5 {
            let start = min(max(cuts[i], wake), sleep)
            let end = i == 4 ? sleep : min(max(cuts[i + 1], start), sleep)
            periods.append(Period(start: start, end: end, planned: 0))
        }
        var totals: [String: Int] = [:]
        for b in day.blocks where (0..<5).contains(b.period) {
            let m = day.minutes(of: b)
            periods[b.period].planned += m
            let c = settings.category(day.task(b.task)?.category)?.id ?? ""
            if m > 0 { totals[c, default: 0] += m }
        }
        self.wake = wake
        self.sleep = sleep
        self.periods = periods
        byCategory = totals.map { (id: $0.key, minutes: $0.value) }.sorted { $0.minutes == $1.minutes ? $0.id < $1.id : $0.minutes > $1.minutes }
    }
}

public enum LifeCarry {
    public struct Entry: Equatable, Sendable {
        public var date: String
        public var task: LifeTask
        public init(date: String, task: LifeTask) { self.date = date; self.task = task }
    }

    /// Unfinished tasks of the days before `date`, oldest first.
    public static func open(_ days: [LifeDay], before date: String) -> [Entry] {
        days.filter { $0.date < date }.sorted { $0.date < $1.date }.flatMap { d in
            d.tasks.filter { !$0.done && $0.state == .open && $0.source == nil }.map { Entry(date: d.date, task: $0) }
        }
    }

    /// Move a task to another day: a copy goes there, the old one stays as "moved".
    public static func move(_ id: String, from: inout LifeDay, to: inout LifeDay) {
        guard let i = from.tasks.firstIndex(where: { $0.id == id }), from.date != to.date else { return }
        var copy = from.tasks[i]
        copy.id = newId()
        copy.from = from.date
        copy.state = .open
        to.tasks.append(copy)
        from.tasks[i].state = .moved
        from.blocks.removeAll { $0.task == id }
    }
}

extension JSON {
    /// Any record of ours as JSON, and back.
    public static func of<T: Encodable>(_ value: T) throws -> JSON { try parse(JSONEncoder().encode(value)) }
    public func decoded<T: Decodable>(as type: T.Type) throws -> T { try JSONDecoder().decode(T.self, from: data()) }
}
