import XCTest
@testable import ShadowCore

final class LifeBooksTests: XCTestCase {
    func testDates() {
        XCTAssertEqual(LifeDate.number("1970-01-01"), 0)
        XCTAssertEqual(LifeDate.weekday("2027-01-02"), 7)
        XCTAssertEqual(LifeDate.add(1, to: "2028-02-28"), "2028-02-29")
        XCTAssertEqual(LifeDate.add(-7, to: "2027-01-07"), "2026-12-31")
        XCTAssertEqual(LifeDate.week(of: "2027-01-02", first: 1).first, "2026-12-27")
        XCTAssertEqual(LifeDate.days(ofMonth: "2027-02").count, 28)
        XCTAssertEqual(LifeDate.addMonths(-1, to: "2027-01"), "2026-12")
        XCTAssertEqual(LifeDate.addMonths(1, to: "2026-12"), "2027-01")
        for n in stride(from: -1000, to: 40000, by: 13) { XCTAssertEqual(LifeDate.number(LifeDate.key(n)), n) }
    }

    /// The record the first version wrote has none of the new fields.
    func testOldRecordsStillOpen() throws {
        let day = #"{"date":"2027-01-02","tasks":[{"id":"a","title":"x","list":"main","done":false,"subtasks":[],"state":"open"}],"blocks":[]}"#
        XCTAssertEqual(try JSONDecoder().decode(LifeDay.self, from: Data(day.utf8)).tasks.count, 1)
        let s = #"{"city":"Amman","latitude":31.95,"longitude":35.93,"zone":3,"method":"jordan","wake":{"fixed":false,"prayer":0,"offset":0,"clock":0},"sleep":{"fixed":false,"prayer":4,"offset":240,"clock":0},"categories":[]}"#
        XCTAssertEqual(try JSONDecoder().decode(LifeSettings.self, from: Data(s.utf8)).firstWeekday, 1)
    }

    func testReminderShowsInThePlannerAndTheEventStays() {
        let e = LifeEvent(id: "e", title: "Exam", date: "2027-01-07", remindDays: 7)
        let cal = LifeCalendar(events: [e])
        XCTAssertEqual(e.reminder, "2026-12-31")
        let empty = LifeDay(date: "2026-12-31")
        func show(_ d: LifeDay, _ c: LifeCalendar) -> LifeDay { d.merged(calendar: c, habits: [], due: [], done: [], today: "2026-12-31") }
        let day = show(empty, cal)
        XCTAssertEqual(day.open(.main).map(\.title), ["Exam"])
        XCTAssertEqual(day.kept(from: day), empty, "looking at it saves nothing")
        // given time: kept, and it follows the event's name
        var planned = day
        planned.blocks.append(LifeBlock(task: "event:e", period: 1, minutes: 30))
        let saved = planned.kept(from: day)
        XCTAssertEqual(saved.tasks.count, 1)
        var renamed = cal
        renamed.events[0].title = "Final exam"
        XCTAssertEqual(show(saved, renamed).tasks.map(\.title), ["Final exam"])
        // the event deleted: nothing is left hanging
        XCTAssertTrue(show(saved, LifeCalendar()).tasks.isEmpty)
        XCTAssertTrue(show(saved, LifeCalendar()).blocks.isEmpty)
        // taken off the day: it does not come back, and the event is untouched
        var off = day
        off.remove(task: "event:e")
        XCTAssertTrue(show(off.kept(from: day), cal).tasks.isEmpty)
        XCTAssertEqual(cal.events.count, 1)
        // not carried over like a task
        XCTAssertTrue(LifeCarry.open([saved], before: "2027-01-01").isEmpty)
    }

    func testHabitSchedules() {
        var h = LifeHabit(id: "h", name: "Gym", repeats: .weekdays, weekdays: [7], start: "2026-12-01")
        XCTAssertTrue(h.scheduled(on: "2027-01-02"))
        XCTAssertFalse(h.scheduled(on: "2027-01-03"))
        h.repeats = .everyDays; h.every = 3
        XCTAssertTrue(h.scheduled(on: "2026-12-04"))
        XCTAssertFalse(h.scheduled(on: "2026-12-05"))
        h.repeats = .perWeek; h.every = 2
        let counts = ["h": ["2026-12-27": 1, "2026-12-28": 1]]
        XCTAssertTrue(LifeHabitStats.due([h], on: "2026-12-28", counts: counts, firstWeekday: 1).count == 1)
        XCTAssertTrue(LifeHabitStats.due([h], on: "2026-12-30", counts: counts, firstWeekday: 1).isEmpty, "enough for this week")
        XCTAssertTrue(LifeHabitStats.due([h], on: "2027-01-03", counts: counts, firstWeekday: 1).count == 1, "a new week")
        h.repeats = .daily
        h.setPaused(true, today: "2027-01-02")
        XCTAssertTrue(h.paused && h.scheduled(on: "2027-01-01") && !h.scheduled(on: "2027-01-02"))
        h.setPaused(false, today: "2027-01-05")
        XCTAssertTrue(!h.paused && !h.scheduled(on: "2027-01-04") && h.scheduled(on: "2027-01-05"))
    }

    func testHabitNumbers() {
        let h = LifeHabit(id: "h", name: "Read", target: 10, unit: .minutes, start: "2027-01-01")
        // the 3rd is missed, the 4th is too little, today (the 7th) is still open
        let counts = ["2027-01-01": 10, "2027-01-02": 20, "2027-01-04": 5, "2027-01-05": 10, "2027-01-06": 10]
        let days = LifeDate.days(ofMonth: "2027-01")
        let s = LifeHabitStats.of(h, counts: counts, days: days, today: "2027-01-07", firstWeekday: 1)
        XCTAssertEqual([s.done, s.expected, s.missed], [4, 6, 2])
        let k = LifeHabitStats.streaks(h, counts: counts, from: "2027-01-01", today: "2027-01-07", firstWeekday: 1)
        XCTAssertEqual([k.now, k.best], [2, 2])
        let w = LifeHabit(id: "w", name: "Gym", repeats: .perWeek, every: 3, start: "2027-01-03")
        let week = LifeDate.week(of: "2027-01-03", first: 1)
        let t = LifeHabitStats.of(w, counts: ["2027-01-03": 1, "2027-01-05": 1], days: week, today: "2027-01-10", firstWeekday: 1)
        XCTAssertEqual([t.done, t.expected], [2, 3])
    }

    func testHabitDoneComesFromItsLog() {
        let h = LifeHabit(id: "h", name: "Read", start: "2027-01-01")
        let d = LifeDay(date: "2027-01-02").merged(calendar: LifeCalendar(), habits: [h], due: [h], done: ["h"], today: "2027-01-02")
        XCTAssertEqual(d.tasks.map(\.done), [true])
        XCTAssertTrue(d.kept(from: d).tasks.isEmpty)
    }

    func testGoals() {
        var g = LifeGoal(id: "a", title: "Year", created: "2027-01-01")
        XCTAssertNil(g.progress)
        g.percent = 40
        XCTAssertEqual(g.progress, 0.4)
        g.milestones = [LifeMilestone(title: "1", doneOn: "2027-01-01"), LifeMilestone(title: "2")]
        XCTAssertEqual(g.progress, 0.5)
        var all = LifeGoals(goals: [g, LifeGoal(id: "b", title: "Month", created: "", parent: "a"), LifeGoal(id: "c", title: "Other", created: "")])
        XCTAssertEqual(all.parents(for: "a").map(\.id), ["c"])
        all.remove("a")
        XCTAssertNil(all.goals[0].parent)
    }

    func testShiftStaysInItsList() {
        var d = LifeDay(date: "2027-01-02", tasks: [LifeTask(id: "a", title: "", list: .main), LifeTask(id: "x", title: "", list: .side), LifeTask(id: "b", title: "", list: .main)])
        d.shift("b", by: -1)
        XCTAssertEqual(d.open(.main).map(\.id), ["b", "a"])
        d.shift("b", by: -1)
        XCTAssertEqual(d.open(.main).map(\.id), ["b", "a"])
    }

    func testReview() {
        var s = LifeSettings.standard
        // (Saturday, the last day of a week from Sunday)
        XCTAssertTrue(LifeReview.isDue(today: "2027-01-02", settings: s))
        XCTAssertFalse(LifeReview.isDue(today: "2027-01-01", settings: s))
        let week = LifeReview.week(today: "2027-01-02", settings: s)
        s.reviewed = week[0]
        XCTAssertFalse(LifeReview.isDue(today: "2027-01-02", settings: s))
        s.reviewsPrevious = true; s.reviewDay = 1
        XCTAssertEqual(LifeReview.week(today: "2027-01-03", settings: s), week)

        var day = LifeDay(date: "2026-12-30", tasks: [LifeTask(id: "a", title: "Done", list: .main, category: "study", done: true),
                                                      LifeTask(title: "Left", list: .side), LifeTask(title: "Moved", list: .side, state: .moved)])
        day.blocks = [LifeBlock(task: "a", period: 0, minutes: 50)]
        let cal = LifeCalendar(events: [LifeEvent(title: "In", date: "2026-12-29"), LifeEvent(title: "Next", date: "2027-01-05")])
        let r = LifeReview(days: week, records: [day], settings: s, calendar: cal, goals: LifeGoals(), today: "2027-01-02")
        XCTAssertEqual([r.done.count, r.open.count, r.carried.count], [1, 1, 1])
        XCTAssertEqual(r.minutes, ["study": 50])
        XCTAssertEqual(r.events.map(\.title), ["In"])
        XCTAssertEqual(r.upcoming.map(\.title), ["Next"])
    }

    func testThumbnailNeverTouchesThePage() {
        var e = LifeEntry(date: "2027-01-02", photos: ["a", "b", "c"])
        XCTAssertEqual(e.listPhoto(), "a")
        XCTAssertEqual(e.listPhoto(turn: 4), "b")
        e.thumbnail = "c"
        XCTAssertEqual(e.listPhoto(turn: 4), "c")
        XCTAssertEqual(e.photos, ["a", "b", "c"])
        e.photos = ["a"]
        XCTAssertEqual(e.listPhoto(), "a")
    }
}
