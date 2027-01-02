import Foundation

// The records of the Life bag, as every version of Shadow Note writes them (docs/FORMAT.md on the PC, "The Life bag").
// Each is a page record with no page; its fields stand at the top. A record is kept as it was read, and only the
// fields that are changed are written, so what another version added comes back out as it was.

public protocol LifeRecord: Equatable, Sendable, Identifiable where ID == String {
    var raw: [String: JSON] { get set }
    init(raw: [String: JSON])
}

extension JSON {
    /// This, or nothing at all. (`c ? value : nil` could also be read as a value that is null.)
    func only(_ c: Bool) -> JSON? {
        guard c else { return Optional<JSON>.none }
        return self
    }

    /// A whole number, however it was written.
    var whole: Int? {
        guard case .number(let n) = self, n.isFinite, abs(n) < 1e9 else { return nil }
        return Int(n.rounded())
    }
}

extension LifeRecord {
    public var id: String { raw["id"]?.string ?? "" }
    /// Gone, but still readable for the months and days it was part of.
    public var deleted: Bool { raw["deleted"]?.truthy ?? false }

    func text(_ key: String) -> String { raw[key]?.string ?? "" }
    /// nil when there is none or it is empty
    func some(_ key: String) -> String? { raw[key]?.string.flatMap { $0.isEmpty ? nil : $0 } }
    func whole(_ key: String) -> Int? { raw[key]?.whole }
    func flag(_ key: String) -> Bool { raw[key]?.truthy ?? false }
    func records<T: LifeRecord>(_ key: String) -> [T] { (raw[key]?.array ?? []).compactMap { $0.object.map(T.init(raw:)) } }

    /// (the same value again changes nothing; an empty one is not written)
    mutating func put(_ value: String?, _ key: String) {
        guard (value ?? "") != text(key) else { return }
        raw[key] = JSON.string(value ?? "").only(!(value ?? "").isEmpty)
    }
    mutating func put(_ value: Int?, _ key: String) {
        guard value != whole(key) else { return }
        raw[key] = value.map { JSON.number(Double($0)) }
    }
    mutating func put(_ value: Bool, _ key: String) {
        guard value != flag(key) else { return }
        raw[key] = .bool(value)
    }
    mutating func put<T: LifeRecord>(_ value: [T], _ key: String) {
        guard value != records(key) else { return }
        raw[key] = .array(value.map { .object($0.raw) })
    }
}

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
    static func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
    public static func key(_ y: Int, _ m: Int, _ d: Int) -> String {
        String(repeating: "0", count: max(0, 4 - "\(y)".count)) + "\(y)-" + two(m) + "-" + two(d)
    }
    /// Is it a date at all? (A day or a month that does not exist is none.)
    public static func isDate(_ s: String) -> Bool { s.count == 10 && key(number(s)) == s }
    public static func add(_ days: Int, to key: String) -> String { Self.key(number(key) + days) }
    /// 1 Sunday … 7 Saturday, as the system counts
    public static func weekday(_ key: String) -> Int { ((number(key) + 4) % 7 + 7) % 7 + 1 }
    public static func week(of key: String, first: Int) -> [String] {
        let start = number(key) - (weekday(key) - first + 7) % 7
        return (0..<7).map { Self.key(start + $0) }
    }
    /// The records count 1 Monday … 7 Sunday.
    public static func shared(weekday: Int) -> Int { weekday == 1 ? 7 : weekday - 1 }
    public static func weekday(shared: Int) -> Int { shared == 7 ? 1 : shared + 1 }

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

    /// "09:05" and minutes after midnight
    public static func minutes(_ clock: String?) -> Int? {
        let p = (clock ?? "").split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, (0..<24).contains(p[0]), (0..<60).contains(p[1]) else { return nil }
        return p[0] * 60 + p[1]
    }
    public static func clock(_ minutes: Int) -> String {
        let m = (minutes % 1440 + 1440) % 1440
        return two(m / 60) + ":" + two(m % 60)
    }
}

public struct LifeCategory: LifeRecord, Identifiable {
    public var raw: [String: JSON]
    public init(raw: [String: JSON]) { self.raw = raw }
    public init(id: String = newId(), name: String, color: String) {
        raw = ["id": .string(id), "name": .string(name), "color": .string(color)]
    }
    public var name: String { get { text("name") } set { put(newValue, "name") } }
    public var color: String { get { some("color") ?? "#8a8a92" } set { put(newValue, "color") } }
}

/// What the device itself says, for the settings nobody made.
public struct LifeDefaults: Equatable, Sendable {
    public var city: LifeCity
    /// 1 Sunday … 7 Saturday
    public var firstWeekday: Int
    public init(city: LifeCity, firstWeekday: Int) { self.city = city; self.firstWeekday = firstWeekday }
    public static let device = LifeDefaults(city: .here, firstWeekday: Calendar.current.firstWeekday)
}

/// `life-set`: only what was changed is written in it.
public struct LifeSettings: LifeRecord {
    public static let recordId = "life-set"
    public enum DayMode: String, CaseIterable, Sendable { case dynamic, relative, custom }
    public enum Past: String, CaseIterable, Sendable { case show, fade, hide }
    /// Around a prayer: minutes after it (before it when negative).
    public struct Around: Equatable, Sendable {
        public var prayer: Int, minutes: Int
        public init(prayer: Int, minutes: Int) { self.prayer = prayer; self.minutes = minutes }
    }

    public var raw: [String: JSON]
    public var defaults = LifeDefaults.device
    public init(raw: [String: JSON]) { self.raw = raw }
    public init(raw: [String: JSON] = [:], defaults: LifeDefaults) { self.raw = raw; self.defaults = defaults }

    public static let firstCategories = [
        LifeCategory(id: "study", name: "Study", color: "#4f8ff7"), LifeCategory(id: "projects", name: "Projects", color: "#986ee2"),
        LifeCategory(id: "personal", name: "Personal", color: "#3fbf7f"), LifeCategory(id: "reading", name: "Reading", color: "#f08c3a"),
        LifeCategory(id: "events", name: "Events", color: "#e5534b")]
    public var categories: [LifeCategory] {
        get { raw["cats"]?.array == nil ? Self.firstCategories : records("cats") }
        set { if newValue != categories { raw["cats"] = .array(newValue.map { .object($0.raw) }) } }
    }
    public func category(_ id: String?) -> LifeCategory? { id.flatMap { i in categories.first { $0.id == i } } }
    /// Goals name their category; one of the planner's with that name lends its colour.
    public func category(named name: String?) -> LifeCategory? {
        guard let name, !name.isEmpty else { return nil }
        return categories.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } ?? LifeCategory(id: name, name: name, color: "#8a8a92")
    }

    public var city: String { raw["place"]?["name"]?.string ?? defaults.city.name }
    public var latitude: Double { raw["place"]?["lat"]?.double ?? defaults.city.latitude }
    public var longitude: Double { raw["place"]?["lon"]?.double ?? defaults.city.longitude }
    /// A city comes with the method used there.
    public mutating func choose(_ c: LifeCity) {
        var place = raw["place"]?.object ?? [:]
        place["name"] = .string(c.name); place["lat"] = .number(c.latitude); place["lon"] = .number(c.longitude)
        raw["place"] = .object(place)
        method = c.method
    }
    /// (a name this version does not know stays as it is, and is reckoned like the Muslim World League's)
    public var method: String {
        get { some("method") ?? (raw["place"] == nil ? defaults.city.method : "mwl") }
        set { if newValue != method { raw["method"] = .string(newValue) } }
    }
    public var hanafi: Bool { get { flag("hanafi") } set { put(newValue, "hanafi") } }
    /// Minutes added to each prayer, to agree with the mosque.
    public var offsets: [Int] {
        get {
            let a = raw["off"]?.array ?? []
            return (0..<5).map { i in a.indices.contains(i) ? min(60, max(-60, a[i].whole ?? 0)) : 0 }
        }
        set { if newValue != offsets { raw["off"] = .array(newValue.map { .number(Double($0)) }) } }
    }

    public var dayMode: DayMode {
        get { DayMode(rawValue: text("dayMode")) ?? .dynamic }
        set { if newValue != dayMode { raw["dayMode"] = .string(newValue.rawValue) } }
    }
    private func around(_ key: String, _ prayer: Int, _ minutes: Int) -> Around {
        guard let o = raw[key], o.object != nil else { return Around(prayer: prayer, minutes: minutes) }
        return Around(prayer: o["p"]?.string.flatMap(LifePeriod.index) ?? prayer, minutes: o["min"]?.whole ?? 0)
    }
    private mutating func put(_ a: Around, _ key: String) {
        var o = raw[key]?.object ?? [:]
        o["p"] = .string(LifePeriod.keys[min(max(a.prayer, 0), 4)]); o["min"] = .number(Double(a.minutes))
        raw[key] = .object(o)
    }
    public var wakeAt: Around { get { around("wakeAt", 0, 0) } set { if newValue != wakeAt { put(newValue, "wakeAt") } } }
    public var sleepAt: Around { get { around("sleepAt", 4, 60) } set { if newValue != sleepAt { put(newValue, "sleepAt") } } }
    public var wake: Int { get { whole("wake") ?? 360 } set { if newValue != wake { put(newValue, "wake") } } }
    public var sleep: Int { get { whole("sleep") ?? 1380 } set { if newValue != sleep { put(newValue, "sleep") } } }

    /// 1 Sunday … 7 Saturday
    public var firstWeekday: Int {
        get { whole("weekDay").map { LifeDate.weekday(shared: min(7, max(1, $0))) } ?? defaults.firstWeekday }
        set { if newValue != firstWeekday { put(LifeDate.shared(weekday: newValue), "weekDay") } }
    }
    public var weather: Bool { get { flag("weather") } set { put(newValue, "weather") } }
    public var weatherDays: Int { get { min(7, max(1, whole("weatherDays") ?? 5)) } set { if newValue != weatherDays { put(newValue, "weatherDays") } } }
    public var past: Past { get { Past(rawValue: text("past")) ?? .fade } set { if newValue != past { raw["past"] = .string(newValue.rawValue) } } }
    /// days before a new event that it reminds
    public var lead: Int { get { max(0, whole("lead") ?? 7) } set { if newValue != lead { put(newValue, "lead") } } }

    private func review(_ key: String) -> JSON? { raw["review"]?[key] }
    private mutating func putReview(_ value: JSON, _ key: String) {
        var o = raw["review"]?.object ?? ["on": true, "when": "end", "day": 0]
        o[key] = value
        raw["review"] = .object(o)
    }
    public var reviewOn: Bool {
        get { review("on")?.truthy ?? (raw["review"]?.object == nil) }
        set { if newValue != reviewOn { putReview(.bool(newValue), "on") } }
    }
    /// It looks back at the week before (asked at the start of a week), else at the one that ends.
    public var reviewsPrevious: Bool {
        get { review("when")?.string == "start" }
        set { if newValue != reviewsPrevious { putReview(.string(newValue ? "start" : "end"), "when") } }
    }
    /// The day it is asked on, 1 Sunday … 7 Saturday; nil = the week's last or first
    public var reviewDay: Int? {
        get { review("day")?.whole.flatMap { (1...7).contains($0) ? LifeDate.weekday(shared: $0) : nil } }
        set { if newValue != reviewDay { putReview(.number(Double(newValue.map { LifeDate.shared(weekday: $0) } ?? 0)), "day") } }
    }

    public static let firstDash = ["now", "weather", "tasks", "habits", "plan", "upcoming", "goals", "journal", "review"]
    /// The dashboard's parts in their order; the ones not named are hidden.
    public var dash: [String] {
        get { raw["dash"]?.array?.compactMap(\.string) ?? Self.firstDash }
        set { if newValue != dash { raw["dash"] = .array(newValue.map(JSON.string)) } }
    }
    public var variedPictures: Bool {
        get { some("thumbs") != "first" }
        set { if newValue != variedPictures { raw["thumbs"] = .string(newValue ? "vary" : "first") } }
    }
    public var goalNames: [String] { raw["goalCats"]?.array?.compactMap(\.string) ?? [] }

    /// Fajr, Dhuhr, Asr, Maghrib, Isha in minutes after midnight, at `zone` minutes from Greenwich.
    public func prayers(_ date: String, zone: Int) -> [Int] {
        PrayerTimes.compute(day: LifeDate.number(date), latitude: latitude, longitude: longitude, zone: zone,
                            method: PrayerMethod.named(method), hanafi: hanafi, offsets: offsets)
    }

    /// When a day begins and ends, in minutes after its midnight (to sleep after midnight is past 1440).
    public func bounds(_ day: LifeDay?, prayers: [Int]) -> (wake: Int, sleep: Int) {
        var b: (wake: Int, sleep: Int)
        switch dayMode {
        case .custom: b = (wake, sleep)
        case .relative: b = (prayers[wakeAt.prayer] + wakeAt.minutes, prayers[sleepAt.prayer] + sleepAt.minutes)
        case .dynamic: b = (prayers[0], prayers[4] + 60)
        }
        if let own = day?.own { b = own }
        if b.sleep <= b.wake { b.sleep += 1440 }
        return b
    }

    /// The day being lived: after midnight it is still the one before, until its time to sleep (and never past noon).
    /// `sleep`: that of the day before, as `bounds` gives it.
    public static func today(date: String, minute: Int, sleepBefore sleep: Int) -> String {
        minute < 720 && minute + 1440 < sleep ? LifeDate.add(-1, to: date) : date
    }
}
