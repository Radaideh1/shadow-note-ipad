import XCTest
@testable import ShadowCore

private let amman = LifeDefaults(city: LifeCity.all[0], firstWeekday: 1)
private func json(_ s: String) -> [String: JSON] { try! JSON.parse(Data(s.utf8)).object! }

/// The planner over the shared records.
final class LifeTests: XCTestCase {
    private func settings(_ raw: String = "{}") -> LifeSettings { LifeSettings(raw: json(raw), defaults: amman) }

    // the same numbers the PC's formulas give, to the minute
    func testPrayerTimesAreThePCs() {
        func at(_ city: String, _ date: String, _ zone: Int, _ change: (inout LifeSettings) -> Void = { _ in }) -> [Int] {
            var s = settings()
            s.choose(LifeCity.all.first { $0.name == city }!)
            change(&s)
            return s.prayers(date, zone: zone)
        }
        XCTAssertEqual(at("Amman", "2027-01-02", 180), [370, 761, 925, 1069, 1151])
        XCTAssertEqual(at("Amman", "2027-07-01", 180), [234, 761, 980, 1191, 1286])
        XCTAssertEqual(at("Irbid", "2027-01-02", 180), [371, 761, 924, 1067, 1150])
        XCTAssertEqual(at("Makkah", "2027-03-20", 180), [309, 749, 953, 1112, 1202])
        XCTAssertEqual(at("New York", "2027-01-02", -300), [358, 721, 862, 1000, 1082])
        XCTAssertEqual(at("Stockholm", "2027-06-21", 120), [114, 770, 1050, 1328, 1420])
        XCTAssertEqual(at("Amman", "2027-01-02", 180) { $0.hanafi = true; $0.offsets = [0, 0, 0, -3, 10] }, [370, 761, 966, 1066, 1161])
    }

    func testAMethodThatIsNotKnownStays() {
        var s = settings(#"{"place":{"name":"X","lat":31.95,"lon":35.93},"method":"moon"}"#)
        let p = s.prayers("2027-01-02", zone: 180)
        s.weather = true
        XCTAssertEqual(s.raw["method"]?.string, "moon")
        s.method = "mwl"
        XCTAssertEqual(s.prayers("2027-01-02", zone: 180), p)
        XCTAssertEqual(settings(#"{"place":{"name":"X","lat":1,"lon":2}}"#).method, "mwl", "a place without a method")
        XCTAssertEqual(settings().method, "jordan", "the device's city comes with its own")
    }

    func testWeekdaysBothWays() {
        XCTAssertEqual((1...7).map(LifeDate.shared(weekday:)), [7, 1, 2, 3, 4, 5, 6])
        XCTAssertEqual((1...7).map(LifeDate.weekday(shared:)), [2, 3, 4, 5, 6, 7, 1])
        for d in 1...7 { XCTAssertEqual(LifeDate.weekday(shared: LifeDate.shared(weekday: d)), d) }
    }

    /// Every example of the shared format: one field changed, all else as it was, also what nobody here knows.
    func testOnlyTheChangedFieldIsWritten() {
        func keeps<T: LifeRecord>(_ type: T.Type, _ text: String, _ key: String, _ change: (inout T) -> Void, line: UInt = #line) {
            let before = json(text)
            var r = T(raw: before)
            change(&r)
            XCTAssertNotEqual(r.raw[key], before[key], line: line)
            XCTAssertEqual(r.raw.filter { $0.key != key }, before.filter { $0.key != key }, line: line)
            // and back again changes nothing at all when it was there
            XCTAssertEqual(T(raw: before).raw, before, line: line)
        }
        keeps(LifeSettings.self, #"{"id":"life-set","life":"settings","method":"jordan","place":{"lat":31.95,"lon":35.93,"name":"Amman","odd":1},"weekDay":7,"odd":{"a":[1]}}"#, "weekDay") { $0.firstWeekday = 2 }
        keeps(LifeEvent.self, #"{"id":"life-e-exam","life":"event","createdAt":1767340000000,"title":"Exam","date":"2027-01-18","from":"09:00","to":"11:00","remind":"2027-01-11","cat":"events","status":"open","place":"Hall 3","odd":[{"x":1}]}"#, "place") { $0.location = "Hall 4" }
        keeps(LifeHabit.self, ##"{"id":"life-h-sport","life":"habit","createdAt":1767340000000,"title":"Exercise","plan":"personal","cat":"Body","color":"#3fbf7f","freq":"every","n":3,"days":[1,6],"target":30,"unit":"min","start":"2026-12-01","paused":false,"past":[{"freq":"days","days":[1,6],"n":3,"paused":false,"until":"2027-01-01","odd":2}],"odd":1}"##, "target") { $0.target = 45 }
        keeps(LifeGoal.self, #"{"id":"life-g-rust","life":"goal","createdAt":1767340000000,"title":"Learn Rust","cat":"Skills","status":"active","milestones":[{"id":"s1","title":"Finish the book","done":true,"doneOn":"2027-01-02","odd":1},{"id":"s2","title":"Write a tool","done":false}],"odd":null}"#, "title") { $0.title = "Rust" }
        keeps(LifeWeek.self, #"{"id":"life-w-2026-12-27","life":"review","note":"calm week","done":true,"doneOn":"2027-01-02","odd":true}"#, "note") { $0.note = "a calm week" }
        keeps(LifeMonth.self, #"{"id":"life-m-2027-01","life":"month","done":{"life-h-sport":{"02":1}},"odd":{"z":9}}"#, "done") {
            $0.set(LifeHabit(raw: ["id": "life-h-sport", "target": 30]), on: "2027-01-03", amount: 30)
        }

        // inside a task, its steps and its time too
        let day = json(#"{"id":"life-d-2027-01-02","life":"day","date":"2027-01-02","wake":370,"sleep":1500,"odd":1,"tasks":[{"id":"tform","area":"main","cat":"","title":"Hand in the form","from":"2027-01-01","odd":2},{"id":"tdata","area":"study","cat":"study","title":"Big Data","min":0,"goal":"life-g-rust","odd":{"k":3},"subs":[{"id":"s1","title":"Assignment","min":60,"done":false,"odd":4},{"id":"s2","title":"Lecture","min":30,"done":false}],"alloc":[{"p":"asr","min":60,"sub":"s1","odd":5},{"p":"maghrib","min":30}]}],"extra":{"life-h-sport":{"alloc":[{"p":"dhuhr","min":30,"odd":6}],"odd":7}}}"#)
        var d = LifeDay(raw: day)
        d.change("tdata") { $0.subtasks[1].done = true }
        var want = day
        var tasks = want["tasks"]!.array!, task = tasks[1].object!, subs = task["subs"]!.array!, sub = subs[1].object!
        sub["done"] = true; subs[1] = .object(sub); task["subs"] = .array(subs); tasks[1] = .object(task); want["tasks"] = .array(tasks)
        XCTAssertEqual(d.raw, want)
        d.setAlloc("life-h-sport", d.alloc("life-h-sport").map { $0.changed(period: 2, minutes: 45, part: nil) })
        XCTAssertEqual(d.raw["extra"]?["life-h-sport"]?["odd"]?.double, 7)
        XCTAssertEqual(d.raw["extra"]?["life-h-sport"]?["alloc"]?.array?.first, .object(["p": "asr", "min": 45, "odd": 6]))
    }

    func testNothingUnknownMakesARecordUnreadable() {
        let d = LifeDay(raw: json(#"{"id":"life-d-2027-01-02","tasks":[{"id":"a","area":"new","min":"x","alloc":[{"p":"noon","min":5}]},7]}"#))
        XCTAssertEqual(d.date, "2027-01-02")
        XCTAssertEqual(d.tasks.count, 1)
        XCTAssertEqual(d.tasks[0].list, .main)
        XCTAssertNil(d.tasks[0].alloc[0].period)
        XCTAssertEqual(settings(#"{"dayMode":"other","past":4,"dash":"x","weekDay":99}"#).dayMode, .dynamic)
        XCTAssertEqual(LifeEvent(raw: [:]).status, .open)
        XCTAssertEqual(LifeHabit(raw: ["freq": "hourly"]).repeats, .daily)
    }

    func testDefaults() {
        let s = settings()
        XCTAssertEqual(s.categories.map(\.id), ["study", "projects", "personal", "reading", "events"])
        XCTAssertEqual(s.city, "Amman")
        XCTAssertEqual(s.past, .fade); XCTAssertEqual(s.lead, 7); XCTAssertFalse(s.weather); XCTAssertEqual(s.weatherDays, 5)
        XCTAssertTrue(s.reviewOn); XCTAssertFalse(s.reviewsPrevious); XCTAssertNil(s.reviewDay)
        XCTAssertEqual(s.dash.count, 9); XCTAssertTrue(s.variedPictures)
        XCTAssertTrue(s.raw.isEmpty)
    }

    private let prayers = [370, 761, 925, 1069, 1151]

    func testTheDaysEnds() {
        var s = settings()
        XCTAssertTrue(s.bounds(nil, prayers: prayers) == (370, 1211))
        s.dayMode = .relative
        s.wakeAt = .init(prayer: 0, minutes: -60); s.sleepAt = .init(prayer: 4, minutes: 120)
        XCTAssertTrue(s.bounds(nil, prayers: prayers) == (310, 1271))
        XCTAssertEqual(s.raw["wakeAt"], .object(["p": "fajr", "min": -60]))
        s.dayMode = .custom
        s.wake = 480; s.sleep = 30
        XCTAssertTrue(s.bounds(nil, prayers: prayers) == (480, 1470), "to bed after midnight")
        var d = LifeDay(date: "2027-01-02")
        d.setOwn((wake: 840, sleep: 1500))
        XCTAssertTrue(s.bounds(d, prayers: prayers) == (840, 1500))
        let p = LifePlan([], bounds: s.bounds(d, prayers: prayers), prayers: prayers)
        XCTAssertEqual(p.periods[0].length, 0)
        XCTAssertEqual(p.periods.map(\.length).reduce(0, +), 660)
        d.setOwn(nil)
        XCTAssertNil(d.raw["wake"])
    }

    func testTheDayLastsUntilItsTimeToSleep() {
        XCTAssertEqual(LifeSettings.today(date: "2027-01-03", minute: 20, sleepBefore: 1470), "2027-01-02")
        XCTAssertEqual(LifeSettings.today(date: "2027-01-03", minute: 40, sleepBefore: 1470), "2027-01-03")
        XCTAssertEqual(LifeSettings.today(date: "2027-01-03", minute: 730, sleepBefore: 3000), "2027-01-03", "never past noon")
        XCTAssertEqual(LifeSettings.today(date: "2027-01-03", minute: 0, sleepBefore: 1211), "2027-01-03")
    }

    func testWhatADayHolds() {
        var d = LifeDay(date: "2027-01-18", tasks: [
            LifeTask(id: "t1", title: "Data", list: .study, category: "study", subtasks: [LifeSubtask(title: "a", minutes: 60), LifeSubtask(title: "b", minutes: 30)]),
            LifeTask(id: "t2", title: "Door", list: .side, minutes: 20)])
        d.setAlloc("t1", [LifeAlloc(period: 1, minutes: 180)])
        d.setAlloc("life-e-x", [LifeAlloc(period: 2, minutes: 30)])
        let exam = LifeEvent(id: "life-e-x", title: "Exam", date: "2027-01-18", start: 540, end: 660)
        let water = LifeHabit(id: "life-h-w", name: "Water", target: 8, start: "2027-01-01")
        let items = LifeItem.all(d, events: [exam], habits: [water], log: LifeHabitLog(), firstWeekday: 1)
        XCTAssertEqual(items.map(\.id), ["life-e-x", "t1", "t2", "life-h-w"])
        XCTAssertEqual(items.map(\.minutes), [120, 90, 20, 0])
        XCTAssertEqual(d.tasks.count, 2, "events and habits are never written among the tasks")
        let s = settings(), p = LifePlan(items, bounds: s.bounds(d, prayers: prayers), prayers: prayers)
        XCTAssertEqual(p.planned, 210)
        XCTAssertEqual(p.byCategory.map(\.id), ["study", "events"])
        XCTAssertEqual(p.periods[1].over, 180 - 164)
        d.takeOff("life-h-w")
        XCTAssertEqual(LifeItem.all(d, events: [exam], habits: [water], log: LifeHabitLog(), firstWeekday: 1).count, 3)
    }

    func testAStepThatIsGoneLeavesItsTime() {
        var d = LifeDay(date: "2027-01-02", tasks: [LifeTask(id: "t", title: "T", list: .main, subtasks: [LifeSubtask(id: "s1", title: "a")])])
        d.setAlloc("t", [LifeAlloc(period: 0, minutes: 30, part: "s1")])
        d.change("t") { $0.subtasks = [] }
        XCTAssertNil(d.task("t")!.alloc[0].part)
        XCTAssertEqual(d.task("t")!.alloc[0].minutes, 30)
    }

    func testMovingAndRemoving() {
        let today = "2027-01-02"
        var old = LifeDay(date: "2027-01-01", tasks: [LifeTask(id: "a", title: "Left", list: .main), LifeTask(id: "b", title: "B", list: .main)])
        old.setAlloc("a", [LifeAlloc(period: 0, minutes: 30)])
        var now = LifeDay(date: today)
        XCTAssertEqual(LifeCarry.open([now, old], before: today).map(\.task.id), ["a", "b"])
        LifeDay.move("a", from: &old, to: &now, today: today)
        XCTAssertEqual(now.tasks.map(\.id), ["a"], "under the same id")
        XCTAssertEqual(now.tasks[0].from, "2027-01-01")
        XCTAssertTrue(now.tasks[0].alloc.isEmpty)
        XCTAssertEqual(old.tasks[0].to, today)
        XCTAssertEqual(LifeCarry.open([now, old], before: today).map(\.task.id), ["b"])
        // from today on: nothing stays behind, and the first day is kept
        var next = LifeDay(date: "2027-01-03", tasks: [LifeTask(id: "a", title: "older copy", list: .main)])
        LifeDay.move("a", from: &now, to: &next, today: today)
        XCTAssertTrue(now.tasks.isEmpty)
        XCTAssertEqual(next.tasks.map(\.title), ["Left"])
        XCTAssertEqual(next.tasks[0].from, "2027-01-01")
        old.remove("b", today: today)
        XCTAssertTrue(old.tasks[1].dropped)
        next.remove("a", today: today)
        XCTAssertTrue(next.tasks.isEmpty)
        XCTAssertTrue(LifeCarry.open([old, now, next], before: "2027-01-09").isEmpty)
    }

    func testDatesAreCounted() {
        XCTAssertEqual(LifeDate.number("1970-01-01"), 0)
        XCTAssertEqual(2440588 + LifeDate.number("2027-01-02"), 2461408)
        XCTAssertEqual(LifeDate.add(1, to: "2028-02-28"), "2028-02-29")
        XCTAssertEqual(LifeDate.weekday("2027-01-02"), 7)
        XCTAssertEqual(LifeDate.week(of: "2027-01-02", first: 1)[0], "2026-12-27")
        XCTAssertFalse(LifeDate.isDate("2027-02-30"))
        XCTAssertEqual(LifeDate.clock(545), "09:05")
        XCTAssertEqual(LifeDate.minutes("09:05"), 545)
        XCTAssertNil(LifeDate.minutes("25:00"))
    }

    func testAnId() { for p in [LifeEvent.prefix, LifeHabit.prefix, LifeGoal.prefix] { XCTAssertTrue(isSafeId(p + newId())) } }

    // MARK: the journal

    func testADaysPage() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sn-life-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = Library(store: try FileStore(root: dir))
        let id = try lib.openJournal("2027-01-02")
        XCTAssertEqual(id, "life-j-2027-01-02")
        XCTAssertEqual(lib.items["life-bag"]?.raw["parentId"], .null)
        XCTAssertEqual(lib.items["life-bag"]?.order, -1)
        XCTAssertEqual(lib.items["life-journal"]?.title, "Memories")
        XCTAssertEqual(lib.items["life-y-2027"]?.order, -2027)
        XCTAssertEqual(lib.items[id]?.title, "Saturday, 2 January 2027")
        XCTAssertEqual(lib.items[id]?.order, -2461408)
        XCTAssertEqual(lib.doc(id)?.paper["rule"]?.string, "lines-college")
        XCTAssertEqual(lib.doc(id)?.paper["a4"]?.bool, true)
        var d = lib.doc(id)!
        d.raw["blocks"] = .array([.object(["id": "b", "html": "x"])])
        try lib.saveLocal(d)
        var it = lib.items[id]!
        it.deleted = true
        try lib.update(it)
        try lib.openJournal("2027-01-02")
        XCTAssertFalse(lib.items[id]!.deleted)
        XCTAssertEqual(lib.doc(id)?.blocks.count, 1, "its content is never written over")
        XCTAssertEqual(lib.items.count, 4)
        XCTAssertEqual(LifeJournal.date(id), "2027-01-02")
        XCTAssertNil(LifeJournal.date("life-journal"))
    }
}
