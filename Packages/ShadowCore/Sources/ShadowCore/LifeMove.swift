import Foundation

/// The Life records as this app first wrote them ("life-calendar", "life-day-2027-01-02", …), turned into the ones every
/// version of Shadow Note shares. Nothing old is deleted: what was turned over only gets `moved`. The new ids come
/// from the old ones, so doing it twice, or again after it was cut short, gives the same.
public struct LifeMove {
    /// the shared records to save: new ones, and days and months that got what they did not have
    public private(set) var records: [Doc] = []
    /// the old ones that are in them now
    public private(set) var moved: [String] = []

    private static let single = ["life-settings", "life-calendar", "life-habits", "life-goals"]
    public static let journalPrefix = "life-journal-"
    public static func isOld(_ id: String) -> Bool {
        single.contains(id) || id.hasPrefix("life-day-") || id.hasPrefix("life-log-") || id.hasPrefix(journalPrefix)
    }
    public static func isMoved(_ raw: [String: JSON]) -> Bool { raw["moved"]?.truthy ?? false }

    /// When the day began or ended: around a prayer or at a fixed time.
    private struct Bound {
        var fixed: Bool, prayer: Int, offset: Int, clock: Int
        init(_ j: JSON?, prayer: Int, offset: Int) {
            fixed = j?["fixed"]?.truthy ?? false
            self.prayer = min(4, max(0, j?["prayer"]?.whole ?? prayer))
            self.offset = j?["offset"]?.whole ?? (j == nil ? offset : 0)
            clock = j?["clock"]?.whole ?? 0
        }
        func time(_ prayers: [Int]) -> Int { fixed ? clock : prayers[prayer] + offset }
        var around: JSON { .object(["p": .string(LifePeriod.keys[prayer]), "min": .number(Double(offset))]) }
    }

    /// `old`: every old record, also those moved before (the others need them). `existing`: a shared record that is
    /// here already, by its id. `zone`: minutes from Greenwich on a day.
    public init(old: [String: [String: JSON]], existing: (String) -> [String: JSON]?, today: String,
                defaults: LifeDefaults = .device, zone: (String) -> Int) {
        var out: [String: [String: JSON]] = [:], order: [String] = [], finished: [String] = []
        func life(_ id: String) -> JSON? { old[id]?["life"].flatMap { $0.only($0.object != nil) } }
        func waits(_ id: String) -> Bool { old[id].map { !Self.isMoved($0) } ?? false }
        func put(_ id: String, _ raw: [String: JSON]) {
            var r = raw
            r["id"] = .string(id)
            if out[id] == nil { order.append(id) }
            out[id] = r
        }
        /// (a record that is there already, even a deleted one, is not touched)
        func new(_ id: String, _ raw: [String: JSON]) { if existing(id) == nil { put(id, raw) } }
        func text(_ s: String?) -> JSON? { JSON.string(s ?? "").only(!(s ?? "").isEmpty) }
        func number(_ n: Int?) -> JSON? { n.map { .number(Double($0)) } }
        func category(_ id: String?) -> String? { id == "project" ? "projects" : id }
        func full(_ prefix: String, _ id: String?) -> JSON? { text(id.flatMap { $0.isEmpty ? nil : prefix + $0 }) }
        func stamp(_ id: String) -> JSON { .number(old[id]?["updatedAt"]?.double ?? 0) }

        // MARK: settings
        let was = life("life-settings")
        var set = existing(LifeSettings.recordId) ?? ["life": "settings"]
        if waits("life-settings"), let s = was {
            let before = set
            func fill(_ key: String, _ value: JSON?) { if set[key] == nil, let value { set[key] = value } }
            if let name = s["city"]?.string, let lat = s["latitude"]?.double, let lon = s["longitude"]?.double {
                fill("place", .object(["name": .string(name), "lat": .number(lat), "lon": .number(lon)]))
            }
            fill("method", text(s["method"]?.string))
            if let list = s["categories"]?.array {
                // the ones that were made here first, then those of the shared list that are missing
                var cats = set["cats"]?.array
                let mine = list.compactMap { c -> JSON? in
                    guard var o = c.object, let id = o["id"]?.string else { return nil }
                    o["id"] = .string(category(id) ?? id)
                    return .object(o)
                }
                if cats == nil { cats = mine + LifeSettings.firstCategories.filter { $0.id == "events" }.map { .object($0.raw) } }
                var ids: Set<String> = []
                set["cats"] = .array((cats! + mine).filter { c in c["id"]?.string.map { ids.insert($0).inserted } ?? true })
            }
            if !["dayMode", "wakeAt", "sleepAt", "wake", "sleep"].contains(where: { set[$0] != nil }) {
                let wake = Bound(s["wake"], prayer: 0, offset: 0), sleep = Bound(s["sleep"], prayer: 4, offset: 240)
                if wake.fixed, sleep.fixed {
                    set["dayMode"] = "custom"; set["wake"] = number(wake.clock); set["sleep"] = number(sleep.clock)
                } else {
                    let p = LifeSettings(raw: set, defaults: defaults).prayers(today, zone: zone(today))
                    /// the fixed one as so long after its prayer today
                    func around(_ b: Bound, after other: Int?) -> JSON {
                        guard b.fixed else { return b.around }
                        var clock = b.clock
                        if let other, clock <= other { clock += 1440 }
                        return .object(["p": .string(LifePeriod.keys[b.prayer]), "min": .number(Double(clock - p[b.prayer]))])
                    }
                    set["dayMode"] = "relative"
                    set["wakeAt"] = around(wake, after: nil)
                    set["sleepAt"] = around(sleep, after: wake.time(p))
                }
            }
            fill("weekDay", number(LifeDate.shared(weekday: min(7, max(1, s["weekStart"]?.whole ?? 1)))))
            fill("review", .object(["on": true, "when": (s["reviewsPrevious"]?.truthy ?? false) ? "start" : "end",
                                    "day": .number(Double(LifeDate.shared(weekday: min(7, max(1, s["reviewDay"]?.whole ?? 7)))))]))
            fill("weather", .bool(!(s["weatherOff"]?.truthy ?? false)))
            fill("weatherDays", number(s["forecastDays"]?.whole))
            fill("past", s["hidePastEvents"].map { $0.truthy ? "hide" : "fade" })
            fill("thumbs", s["variedThumbnails"].map { $0.truthy ? "vary" : "first" })
            if let w = s["widgets"]?.array?.compactMap(\.string) {
                let names = ["prayers": "now", "events": "upcoming", "planned": "plan"]
                let dash = w.map { names[$0] ?? $0 }
                fill("dash", .array((dash + (dash.contains("review") ? [] : ["review"])).map(JSON.string)))
            }
            if set != before { put(LifeSettings.recordId, set) }
            if let week = s["reviewed"]?.string, LifeDate.isDate(week) { new(LifeWeek.recordId(week), ["life": "review", "done": true]) }
            finished.append("life-settings")
        }
        let settings = LifeSettings(raw: set, defaults: defaults)

        // MARK: days, read first: a reminder that was checked there is the event's
        struct Day { var id: String, date: String, life: JSON, tasks: [JSON] }
        let days = old.keys.filter { $0.hasPrefix("life-day-") }.compactMap { id -> Day? in
            guard let l = life(id), let date = l["date"]?.string, LifeDate.isDate(date), let tasks = l["tasks"]?.array else { return nil }
            return Day(id: id, date: date, life: l, tasks: tasks)
        }.sorted { $0.date < $1.date }
        let seen = Set(days.flatMap(\.tasks).filter { $0["done"]?.truthy ?? false }.compactMap { $0["source"]?.string }.filter { $0.hasPrefix("event:") })

        // MARK: events
        if waits("life-calendar"), let events = life("life-calendar")?["events"]?.array {
            var all = true
            for e in events {
                guard let id = e["id"]?.string, isSafeId(LifeEvent.prefix + id), let date = e["date"]?.string, LifeDate.isDate(date) else { all = false; continue }
                let status = e["status"]?.string ?? "planned", kind = category(e["category"]?.string) ?? "events"
                let remind = e["remindOn"]?.string ?? e["remindDays"]?.whole.map { LifeDate.add(-$0, to: date) }
                var r: [String: JSON] = ["life": "event", "createdAt": stamp("life-calendar"), "date": .string(date), "cat": .string(kind)]
                r["title"] = text(e["title"]?.string)
                r["note"] = text(e["notes"]?.string)
                r["from"] = text(e["start"]?.whole.map(LifeDate.clock))
                r["to"] = text(e["end"]?.whole.map(LifeDate.clock))
                r["place"] = text(e["location"]?.string)
                r["status"] = .string(status == "planned" ? "open" : status)
                r["remind"] = text(remind)
                r["goal"] = full(LifeGoal.prefix, e["goal"]?.string)
                r["seen"] = JSON.bool(true).only(seen.contains("event:" + id))
                new(LifeEvent.prefix + id, r)
            }
            if all { finished.append("life-calendar") }
        }

        // MARK: habits
        let habits = life("life-habits")?["habits"]?.array
        if waits("life-habits"), let habits {
            var all = true
            for h in habits {
                guard let id = h["id"]?.string, isSafeId(LifeHabit.prefix + id) else { all = false; continue }
                let target = h["target"]?.whole ?? 1, minutes = h["unit"]?.string == "minutes", start = h["start"]?.string ?? ""
                let freq = ["weekdays": "days", "perWeek": "times", "everyDays": "every"][h["repeats"]?.string ?? ""] ?? "daily"
                let weekdays = (h["weekdays"]?.array ?? []).compactMap(\.whole).filter { (1...7).contains($0) }.map(LifeDate.shared(weekday:)).sorted()
                let schedule: [String: JSON] = ["freq": .string(freq), "n": .number(Double(max(1, h["every"]?.whole ?? 1))),
                                                "days": .array(weekdays.map { .number(Double($0)) })]
                // each pause: as usual until the day before it, then none until the day it went on again
                var past: [JSON] = [], last = LifeDate.add(-1, to: start), paused = false
                func until(_ day: String, paused: Bool) {
                    guard day > last else { return }
                    past.append(.object(schedule.merging(["paused": .bool(paused), "until": .string(day)]) { $1 }))
                    last = day
                }
                for p in h["pauses"]?.array ?? [] {
                    guard let from = p["from"]?.string else { continue }
                    until(LifeDate.add(-1, to: from), paused: false)
                    if let to = p["to"]?.string { until(LifeDate.add(-1, to: to), paused: true); paused = false } else { paused = true }
                }
                let kind = category(h["category"]?.string) ?? "personal"
                var r = schedule
                r["life"] = "habit"
                r["createdAt"] = stamp("life-habits")
                r["title"] = text(h["name"]?.string)
                r["note"] = text(h["notes"]?.string)
                r["plan"] = .string(kind)
                r["color"] = text(h["color"]?.string)
                r["target"] = number(!minutes && target == 1 ? 0 : target)
                r["unit"] = .string(minutes ? "min" : "times")
                r["start"] = text(start)
                r["end"] = text(h["end"]?.string)
                r["paused"] = .bool(paused)
                r["goal"] = full(LifeGoal.prefix, h["goal"]?.string)
                r["past"] = JSON.array(past).only(!past.isEmpty)
                new(LifeHabit.prefix + id, r)
            }
            if all { finished.append("life-habits") }
        }

        // MARK: what was done of them
        // (without the habits there is no telling when a day was complete)
        if old["life-habits"] == nil || habits != nil {
            let targets = Dictionary((habits ?? []).compactMap { h in h["id"]?.string.map { ($0, h["target"]?.whole ?? 1) } }) { a, _ in a }
            for id in old.keys.sorted() where id.hasPrefix("life-log-") && waits(id) {
                guard let counts = life(id)?["counts"]?.object else { continue }
                let month = String(id.dropFirst("life-log-".count)), new = LifeMonth.recordId(month), here = existing(new)
                var m = LifeMonth(raw: here ?? ["life": "month"])
                let have = m.habits
                for (habit, amounts) in counts.sorted(by: { $0.key < $1.key }) {
                    let full = LifeHabit.prefix + habit
                    // (of a habit that was deleted not even the name is left: its days stay in the old record)
                    guard !have.contains(full), let target = targets[habit] ?? existing(full)?["target"]?.whole else { continue }
                    for (date, n) in amounts.object ?? [:] where date.hasPrefix(month) && date.count == 10 {
                        guard let n = n.whole, n > 0 else { continue }
                        m.put(n >= max(1, target) ? "done" : "part", full, String(date.suffix(2)), n >= max(1, target) ? 1 : n)
                    }
                }
                if m.raw != here, !m.habits.isEmpty { put(new, m.raw) }
                finished.append(id)
            }
        }

        // MARK: goals
        if waits("life-goals"), let goals = life("life-goals")?["goals"]?.array {
            var all = true
            let names = Dictionary((was?["categories"]?.array ?? []).compactMap { c -> (String, String)? in
                guard let id = c["id"]?.string, let name = c["name"]?.string else { return nil }
                return (id, name)
            }) { a, _ in a }
            for g in goals {
                guard let id = g["id"]?.string, isSafeId(LifeGoal.prefix + id) else { all = false; continue }
                let level = ["year": "annual", "month": "monthly"][g["level"]?.string ?? ""]
                let status = g["status"]?.string ?? "idea", kind = g["category"]?.string
                let steps = (g["milestones"]?.array ?? []).map { m -> JSON in
                    let on = text(m["doneOn"]?.string)
                    var r: [String: JSON] = ["id": .string(m["id"]?.string ?? "s" + newId()), "title": .string(m["title"]?.string ?? "")]
                    r["done"] = .bool(on != nil)
                    r["doneOn"] = on
                    return .object(r)
                }
                let created = LifeDate.number(g["created"]?.string ?? today), priority = g["priority"]?.whole
                let name = kind.flatMap { k -> String? in names[k] ?? settings.category(category(k))?.name }
                var r: [String: JSON] = ["life": "goal", "createdAt": .number(Double(created) * 86_400_000), "status": .string(status)]
                r["title"] = text(g["title"]?.string)
                r["notes"] = text(g["notes"]?.string)
                r["cat"] = text(name)
                r["target"] = text(g["target"]?.string)
                r["doneOn"] = JSON.string(today).only(status == "completed")
                r["level"] = text(level)
                r["prio"] = text(priority == 2 ? "high" : priority == 0 ? "low" : "")
                r["parent"] = full(LifeGoal.prefix, g["parent"]?.string)
                r["progress"] = number(g["percent"]?.whole)
                r["milestones"] = JSON.array(steps).only(!steps.isEmpty)
                new(LifeGoal.prefix + id, r)
            }
            if all { finished.append("life-goals") }
        }

        // MARK: days
        for d in days where waits(d.id) {
            var all = true, tasks: [JSON] = [], extra: [String: JSON] = [:]
            let blocks = d.life["blocks"]?.array ?? []
            for t in d.tasks {
                guard let id = t["id"]?.string else { all = false; continue }
                let title = t["title"]?.string ?? "", steps = t["subtasks"]?.array ?? []
                let subs = steps.map { s -> JSON in
                    .object(["id": .string(s["id"]?.string ?? "s" + newId()), "title": .string(s["title"]?.string ?? ""),
                             "min": .number(Double(s["minutes"]?.whole ?? 0)), "done": .bool(s["done"]?.truthy ?? false)])
                }
                let together = steps.reduce(0) { $0 + max(0, $1["minutes"]?.whole ?? 0) }
                let alloc = blocks.filter { $0["task"]?.string == id }.compactMap { b -> JSON? in
                    guard let p = b["period"]?.whole, (0...4).contains(p) else { return nil }
                    let own = b["minutes"]?.whole ?? 0
                    let min = own > 0 ? own : together
                    return JSON.object(LifeAlloc(period: p, minutes: min).raw).only(min > 0)
                }
                let source = t["source"]?.string
                let record = source.flatMap { s -> String? in
                    if s.hasPrefix("event:") { return LifeEvent.prefix + s.dropFirst(6) }
                    return s.hasPrefix("habit:") ? LifeHabit.prefix + s.dropFirst(6) : nil
                }
                if let record, subs.isEmpty {
                    if !alloc.isEmpty { extra[record] = .object(["alloc": .array(alloc)]) }
                    continue
                }
                let state = t["state"]?.string
                var to: String?
                if state == "moved" {
                    to = days.first { n in n.date > d.date && n.tasks.contains { $0["title"]?.string == title && $0["from"]?.string == d.date } }?.date
                        ?? LifeDate.add(1, to: d.date)
                }
                let own = record == nil ? id : "t-" + id.replacingOccurrences(of: ":", with: "-")
                var r: [String: JSON] = ["id": .string(own), "title": .string(title)]
                r["area"] = .string(t["list"]?.string ?? "main")
                r["cat"] = .string(category(t["category"]?.string) ?? "")
                r["done"] = .bool(t["done"]?.truthy ?? false)
                r["subs"] = JSON.array(subs).only(!subs.isEmpty)
                r["alloc"] = JSON.array(alloc).only(!alloc.isEmpty)
                r["from"] = text(t["from"]?.string)
                r["to"] = text(to)
                r["drop"] = JSON.bool(true).only(state == "dropped")
                r["goal"] = full(LifeGoal.prefix, t["goal"]?.string)
                tasks.append(.object(r))
            }
            for s in d.life["hidden"]?.array?.compactMap(\.string) ?? [] {
                let id = s.hasPrefix("event:") ? LifeEvent.prefix + s.dropFirst(6) : s.hasPrefix("habit:") ? LifeHabit.prefix + s.dropFirst(6) : ""
                if !id.isEmpty { extra[id] = .object(["off": true]) }
            }
            var raw: [String: JSON] = ["life": "day", "date": .string(d.date)]
            if !tasks.isEmpty { raw["tasks"] = .array(tasks) }
            if !extra.isEmpty { raw["extra"] = .object(extra) }
            if d.life["wake"]?.object != nil || d.life["sleep"]?.object != nil {
                let p = settings.prayers(d.date, zone: zone(d.date)), usual = settings.bounds(nil, prayers: p)
                let wake = d.life["wake"]?.object == nil ? usual.wake : Bound(d.life["wake"], prayer: 0, offset: 0).time(p)
                var sleep = d.life["sleep"]?.object == nil ? usual.sleep : Bound(d.life["sleep"], prayer: 4, offset: 0).time(p)
                while sleep <= wake { sleep += 1440 }
                raw["wake"] = .number(Double(wake)); raw["sleep"] = .number(Double(sleep))
            }
            let id = LifeDay.recordId(d.date)
            if let here = existing(id) {
                let both = LifeJoin.day(here, adding: raw)
                if both != here { put(id, both) }
            } else if raw.count > 2 {
                put(id, raw)
            }
            if all { finished.append(d.id) }
        }

        records = order.map { Doc(raw: out[$0]!, strokes: []) }
        moved = finished
    }

    // MARK: the journal

    /// An entry of the old journal put on a page, below what is on it. nil: it is there already.
    /// `picture`: a picture file as a page keeps it ({w, h, src, …}); `height`: of a text box so wide.
    static func journal(_ entry: JSON, on page: Doc, date: String, picture: (String) -> JSON?, height: (String, Double) -> Double) -> Doc? {
        let words = "life-" + date + "-text", photos = entry["photos"]?.array?.compactMap(\.string) ?? []
        if page.blocks.contains(where: { $0["id"]?.string == words }) || page.images.contains(where: { i in photos.contains { pictureId($0) == i["id"]?.string } }) { return nil }
        var d = page
        var bottom = PageGeometry(doc: d, isPDFPage: false).pdfPages.map { $0.y + $0.h }.max() ?? 0
        for s in d.strokes where s.bounds.maxY.isFinite { bottom = max(bottom, s.bounds.maxY + s.width / 2) }
        for o in d.images { bottom = max(bottom, (o["y"]?.double ?? 0) + (o["h"]?.double ?? 0)) }
        for b in d.blocks { bottom = max(bottom, (b["y"]?.double ?? 0) + height(b["html"]?.string ?? "", b["w"]?.double ?? 680)) }
        var y = bottom > 0 ? bottom + 20 : 130

        let title = entry["title"]?.string ?? "", text = entry["text"]?.string ?? ""
        var html = title.isEmpty ? "" : "<h2 dir=\"auto\">\(HTML.escape(title))</h2>"
        if !text.isEmpty {
            html += text.components(separatedBy: "\n").map { "<div dir=\"auto\">\($0.isEmpty ? "<br>" : HTML.escape($0))</div>" }.joined()
        }
        if !html.isEmpty {
            d.raw["blocks"] = .array(d.blocks + [.object(["id": .string(words), "x": 60, "y": .number(y), "w": 680, "html": .string(html)])])
            y += height(html, 680) + 20
        }
        for p in photos {
            guard var o = picture(p)?.object, let w = o["w"]?.double, let h = o["h"]?.double, w > 0, h > 0 else { continue }
            let k = min(1, 680 / w, (Paper.a4Height - 40) / h), high = (h * k).rounded()
            // never over the line between two sheets
            let next = ((y / Paper.a4Height).rounded(.down) + 1) * Paper.a4Height
            if y + high > next { y = next + 20 }
            o["id"] = .string(pictureId(p)); o["x"] = 60; o["y"] = .number(y.rounded())
            o["w"] = .number((w * k).rounded()); o["h"] = .number(high)
            d.raw["images"] = .array(d.images + [.object(o)])
            y = y.rounded() + high + 20
        }
        return d
    }
    static func pictureId(_ file: String) -> String { "life-" + file }
}

extension Library {
    /// Every old Life record that is here.
    public func oldLife() -> [String: [String: JSON]] {
        var out: [String: [String: JSON]] = [:]
        for id in store.docIds() where LifeMove.isOld(id) { out[id] = doc(id)?.raw }
        return out
    }

    /// Turn the old records over (the journal apart: see `moveJournal`). Only once everything the server has is here,
    /// or days that came from another device would be taken for missing. Returns false when there was nothing to do.
    @discardableResult
    public func moveLife(today: String, defaults: LifeDefaults = .device, zone: (String) -> Int) throws -> Bool {
        let old = oldLife()
        guard old.contains(where: { !$0.key.hasPrefix(LifeMove.journalPrefix) && !LifeMove.isMoved($0.value) }) else { return false }
        let m = LifeMove(old: old, existing: { self.doc($0)?.raw }, today: today, defaults: defaults, zone: zone)
        // all that is new first: cut short here, it is done again and finds these
        for d in m.records { try saveLocal(d) }
        for id in m.moved { try markMoved(id) }
        return !m.records.isEmpty || !m.moved.isEmpty
    }

    private func markMoved(_ id: String) throws {
        guard var d = doc(id) else { return }
        d.raw["moved"] = 1
        try saveLocal(d)
    }

    /// One day of the old journal becomes its page. Returns the picture files that are not here yet: then nothing is
    /// done, and it is tried again once they are.
    public func moveJournal(_ id: String, picture: (String) -> JSON?, height: (String, Double) -> Double) throws -> [String] {
        guard let old = doc(id), !LifeMove.isMoved(old.raw), let entry = old.raw["life"], entry.object != nil else { return [] }
        let date = String(id.dropFirst(LifeMove.journalPrefix.count)), photos = entry["photos"]?.array?.compactMap(\.string) ?? []
        guard LifeDate.isDate(date) else { return [] }
        let missing = photos.filter { !store.hasFile(id: $0) }
        if !missing.isEmpty { return missing }
        if !(entry["title"]?.string ?? "").isEmpty || !(entry["text"]?.string ?? "").isEmpty || !photos.isEmpty {
            let page = LifeJournal.page(date)
            var d = doc(page) ?? Doc(id: page, device: device)
            if doc(page) == nil { d.raw["paper"] = .object(LifeJournal.paper) }
            if let full = LifeMove.journal(entry, on: d, date: date, picture: picture, height: height) { try saveLocal(full) }
            try openJournal(date)
            if var it = items[page] {
                let before = it.raw
                func fill(_ key: String, _ value: String?) { if it.raw[key] == nil, let value, !value.isEmpty { it.raw[key] = .string(value) } }
                fill("thumb", entry["thumbnail"]?.string.flatMap { photos.contains($0) ? LifeMove.pictureId($0) : nil })
                fill("event", entry["event"]?.string.map { LifeEvent.prefix + $0 })
                fill("goal", entry["goal"]?.string.map { LifeGoal.prefix + $0 })
                if it.raw != before { try update(it) }
            }
        }
        try markMoved(id)
        return []
    }
}
