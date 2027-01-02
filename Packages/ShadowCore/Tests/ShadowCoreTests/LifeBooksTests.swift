import XCTest
@testable import ShadowCore

private func json(_ s: String) -> [String: JSON] { try! JSON.parse(Data(s.utf8)).object! }

final class LifeBooksTests: XCTestCase {
    private func log(_ done: [String: [String]]) -> LifeHabitLog {
        var l = LifeHabitLog()
        for (h, days) in done { for d in days {
            var m = LifeMonth(); m.put("done", h, String(d.suffix(2)), 1); l.add(m, month: LifeDate.month(d))
        } }
        return l
    }

    func testAnEventShowsFromItsReminder() {
        var e = LifeEvent(raw: json(#"{"id":"life-e-exam","title":"Exam","date":"2027-01-18","from":"09:00","to":"11:00","remind":"2027-01-11","status":"open"}"#))
        func days() -> [Int] { (1...31).filter { e.shows(on: LifeDate.key(2027, 1, $0)) } }
        XCTAssertEqual(days(), Array(11...18))
        XCTAssertEqual(e.start, 540)
        XCTAssertEqual(e.remindDays, 7)
        e.seen = true
        XCTAssertEqual(days(), [18])
        // the reminder goes along with its event, and counts again
        e.date = "2027-01-20"
        XCTAssertEqual(e.remind, "2027-01-13")
        XCTAssertFalse(e.seen)
        e.status = .done
        XCTAssertEqual(days(), [20])
        e.status = .cancelled
        XCTAssertEqual(days(), [])
    }

    func testEveryThirdDay() {
        let h = LifeHabit(raw: json(#"{"id":"life-h-a","freq":"every","n":3,"start":"2027-01-01"}"#))
        XCTAssertEqual((1...12).filter { h.isDue(on: LifeDate.key(2027, 1, $0), log: LifeHabitLog(), firstWeekday: 1) }, [1, 4, 7, 10])
    }

    func testTheScheduleItHadBefore() {
        let h = LifeHabit(raw: json(#"{"id":"life-h-sport","freq":"every","n":3,"days":[1,6],"start":"2026-12-01","past":[{"freq":"days","days":[1,6],"n":3,"paused":false,"until":"2027-01-01"}]}"#))
        func due(_ d: String) -> Bool { h.isDue(on: d, log: LifeHabitLog(), firstWeekday: 1) }
        // Mondays and Saturdays
        XCTAssertEqual((20...31).filter { due(LifeDate.key(2026, 12, $0)) }, [21, 26, 28])
        XCTAssertFalse(due("2027-01-01"))
        // then every third day from its start
        XCTAssertEqual((2...12).filter { due(LifeDate.key(2027, 1, $0)) }, (2...12).filter { (LifeDate.number(LifeDate.key(2027, 1, $0)) - LifeDate.number("2026-12-01")) % 3 == 0 })
    }

    func testAChangeKeepsThePast() {
        let before = LifeHabit(id: "life-h-a", name: "Walk", start: "2026-12-01")
        var h = before
        h.name = "Walking"
        XCTAssertNil(h.saved(over: before, today: "2027-01-02").raw["past"], "only a new schedule counts")
        h.paused = true
        h = h.saved(over: before, today: "2027-01-02")
        XCTAssertEqual(h.past.map(\.until), ["2027-01-01"])
        XCTAssertTrue(h.isDue(on: "2027-01-01", log: LifeHabitLog(), firstWeekday: 1))
        XCTAssertFalse(h.isDue(on: "2027-01-02", log: LifeHabitLog(), firstWeekday: 1))
        // changed again on the same day
        var again = h
        again.paused = false
        XCTAssertEqual(again.saved(over: h, today: "2027-01-02").past.count, 1)
        // one that only begins today has no past
        let new = LifeHabit(id: "life-h-b", name: "New", start: "2027-01-02")
        var other = new
        other.repeats = .perWeek
        XCTAssertNil(other.saved(over: new, today: "2027-01-02").raw["past"])
    }

    func testSoManyDaysAWeek() {
        let h = LifeHabit(id: "life-h-a", name: "Gym", repeats: .perWeek, every: 2, start: "2026-12-01")
        let l = log(["life-h-a": ["2026-12-28", "2026-12-30"]])
        func due(_ d: String) -> Bool { h.isDue(on: d, log: l, firstWeekday: 1) }
        XCTAssertFalse(due("2026-12-31"), "enough this week")
        XCTAssertTrue(due("2026-12-30"), "one of the days it was done on stays")
        XCTAssertTrue(due("2027-01-03"), "a new week")
    }

    func testAmounts() {
        let h = LifeHabit(id: "life-h-w", name: "Water", target: 8, start: "2027-01-01")
        var m = LifeMonth()
        m.set(h, on: "2027-01-02", amount: 3)
        XCTAssertEqual(m.raw["part"]?["life-h-w"]?["02"]?.double, 3)
        XCTAssertNil(m.raw["done"]?["life-h-w"]?["02"])
        func amount() -> Int { var l = LifeHabitLog(); l.add(m, month: "2027-01"); return l.amount(h, on: "2027-01-02") }
        XCTAssertEqual(amount(), 3)
        m.set(h, on: "2027-01-02", amount: 8)
        XCTAssertEqual(m.raw["done"]?["life-h-w"]?["02"]?.double, 1)
        XCTAssertEqual(amount(), 8)
        // the PC took the mark away: it is not complete, whatever `part` says
        m = LifeMonth(raw: json(#"{"done":{"life-h-w":{}},"part":{"life-h-w":{"02":9}}}"#))
        XCTAssertEqual(amount(), 7)
        m = LifeMonth(raw: json(#"{"done":{"life-h-w":{"02":1}},"part":{"life-h-w":{"02":2}}}"#))
        XCTAssertEqual(amount(), 8)
    }

    func testStatistics() {
        let h = LifeHabit(id: "life-h-a", name: "Walk", start: "2027-01-01")
        let l = log(["life-h-a": ["2027-01-01", "2027-01-02", "2027-01-04", "2027-01-05"]])
        let s = LifeHabitStats.of(h, log: l, days: LifeDate.days(ofMonth: "2027-01"), today: "2027-01-06", firstWeekday: 1)
        XCTAssertEqual(s.done, 4)
        XCTAssertEqual(s.expected, 5, "today is not missed yet")
        let k = LifeHabitStats.streaks(h, log: l, today: "2027-01-06", firstWeekday: 1)
        XCTAssertEqual(k.now, 2); XCTAssertEqual(k.best, 2)
        let w = LifeHabit(id: "life-h-a", name: "Gym", repeats: .perWeek, every: 2, start: "2026-12-27")
        let v = LifeHabitStats.streaks(w, log: l, today: "2027-01-06", firstWeekday: 1)
        XCTAssertEqual(v.now, 2)
    }

    func testAGoalsProgress() {
        var g = LifeGoal(title: "Rust")
        XCTAssertNil(g.progress)
        g.percent = 40
        XCTAssertEqual(g.progress, 0.4)
        g.milestones = [LifeMilestone(title: "a"), LifeMilestone(title: "b")]
        g.milestones[0].check(true, today: "2027-01-02")
        XCTAssertEqual(g.progress, 0.5)
        XCTAssertEqual(g.milestones[0].raw["doneOn"]?.string, "2027-01-02")
        g.status = .completed
        g = g.saved(today: "2027-01-02")
        XCTAssertEqual(g.progress, 1)
        XCTAssertEqual(g.raw["doneOn"]?.string, "2027-01-02")
        g.status = .active
        XCTAssertNil(g.saved(today: "2027-01-03").raw["doneOn"])
        g.priority = .high; g.level = .year
        XCTAssertEqual(g.raw["prio"]?.string, "high"); XCTAssertEqual(g.raw["level"]?.string, "annual")
        g.priority = .normal
        XCTAssertNil(g.raw["prio"])
        var child = LifeGoal(title: "c", parent: g.id)
        XCTAssertEqual(LifeGoals(goals: [g, child]).parents(for: g.id), [])
        child.raw["deleted"] = true
        XCTAssertEqual(LifeGoals(goals: [g, child]).goals.count, 1)
    }

    func testTheWeekToReview() {
        var s = LifeSettings(defaults: LifeDefaults(city: LifeCity.all[0], firstWeekday: 1))
        // asked on the last day of the week, and until the next one's
        XCTAssertEqual(LifeReview.week(today: "2027-01-02", settings: s), "2026-12-27")
        XCTAssertEqual(LifeReview.week(today: "2027-01-08", settings: s), "2026-12-27")
        XCTAssertEqual(LifeReview.week(today: "2027-01-09", settings: s), "2027-01-03")
        s.reviewsPrevious = true
        XCTAssertEqual(LifeReview.week(today: "2027-01-03", settings: s), "2026-12-27")
        s.reviewsPrevious = false
        s.reviewDay = 6
        XCTAssertEqual(s.raw["review"]?["day"]?.double, 5)
        XCTAssertEqual(LifeReview.week(today: "2027-01-01", settings: s), "2026-12-27")
        s.reviewOn = false
        XCTAssertNil(LifeReview.week(today: "2027-01-01", settings: s))
    }

    func testAReview() {
        var a = LifeDay(date: "2026-12-28", tasks: [LifeTask(id: "1", title: "done", list: .main, category: "study", done: true), LifeTask(id: "2", title: "open", list: .main),
                                                    LifeTask(id: "3", title: "moved", list: .main), LifeTask(id: "4", title: "dropped", list: .main)])
        a.setAlloc("1", [LifeAlloc(period: 1, minutes: 50)])
        a.change("3") { $0.raw["to"] = "2026-12-29" }
        a.remove("4", today: "2027-01-02")
        var later = LifeDay(date: "2027-01-02", tasks: [LifeTask(id: "5", title: "x", list: .main)])
        later.setAlloc("5", [LifeAlloc(period: 1, minutes: 500)])
        var g = LifeGoal(title: "G")
        g.milestones = [LifeMilestone(title: "m")]
        g.milestones[0].check(true, today: "2026-12-30")
        let events = [LifeEvent(title: "in", date: "2026-12-30"), LifeEvent(title: "after", date: "2027-01-05")]
        let r = LifeReview(week: "2026-12-27", records: [later, a], calendar: LifeCalendar(events: events), goals: LifeGoals(goals: [g]), today: "2027-01-01") { _ in [] }
        XCTAssertEqual(r.done.map(\.task.id), ["1"])
        XCTAssertEqual(r.open.map(\.task.id), ["2", "5"])
        XCTAssertEqual(r.carried.map(\.task.id), ["3"])
        XCTAssertEqual(r.dropped.map(\.task.id), ["4"])
        XCTAssertEqual(r.minutes, ["study": 50], "what is planned for later is not given yet")
        XCTAssertEqual(r.events.map(\.title), ["in"]); XCTAssertEqual(r.upcoming.map(\.title), ["after"])
        XCTAssertEqual(r.milestones, ["G: m"])
    }
}
