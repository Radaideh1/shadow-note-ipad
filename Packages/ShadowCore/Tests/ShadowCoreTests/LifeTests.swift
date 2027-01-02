import XCTest
@testable import ShadowCore

final class LifeTests: XCTestCase {
    private func near(_ got: [Int], _ want: [Int], file: StaticString = #filePath, line: UInt = #line) {
        for (g, w) in zip(got, want) { XCTAssertLessThanOrEqual(abs(g - w), 3, "\(got) / \(want)", file: file, line: line) }
    }

    func testPrayerTimesInAmman() {
        let s = LifeSettings.standard
        near(s.prayers(year: 2027, month: 1, day: 2, deviceZone: 3), [370, 760, 925, 1068, 1150])
        near(s.prayers(year: 2027, month: 7, day: 1, deviceZone: 3), [234, 760, 980, 1191, 1286])
    }

    private let prayers = [370, 760, 925, 1068, 1150]

    func testDayFollowsThePrayers() {
        var s = LifeSettings.standard
        s.wake = LifeBound(prayer: 0, offset: -60)
        s.sleep = LifeBound(prayer: 4, offset: 60)
        let p = LifePlan(day: LifeDay(date: "2027-01-02"), settings: s, prayers: prayers)
        XCTAssertEqual(p.wake, 310)
        XCTAssertEqual(p.sleep, 1210)
        XCTAssertEqual(p.periods.map(\.length), [450, 165, 143, 82, 60])
        XCTAssertEqual(p.length, 900)
    }

    func testSleepAfterMidnightAndLateWake() {
        var day = LifeDay(date: "2027-01-02")
        day.sleep = LifeBound(fixed: true, clock: 60)
        day.wake = LifeBound(fixed: true, clock: 800)
        let p = LifePlan(day: day, settings: .standard, prayers: prayers)
        XCTAssertEqual(p.sleep, 1500)
        XCTAssertEqual(p.periods[0].length, 0)
        XCTAssertEqual(p.periods.map(\.length).reduce(0, +), 700)
    }

    func testTotalsCountABlockOnceAndShowOverbooking() {
        let parts = [LifeSubtask(title: "a", minutes: 60), LifeSubtask(title: "b", minutes: 90)]
        let study = LifeTask(id: "t1", title: "Study", list: .study, category: "study", subtasks: parts)
        let gym = LifeTask(id: "t2", title: "Gym", list: .side)
        var day = LifeDay(date: "2027-01-02", tasks: [study, gym])
        day.blocks = [LifeBlock(task: "t1", period: 1, minutes: 180),   // its own time, not 150 more
                      LifeBlock(task: "t1", period: 3, minutes: 0),     // none of its own: the parts
                      LifeBlock(task: "t2", period: 2, minutes: 30)]
        let p = LifePlan(day: day, settings: .standard, prayers: prayers)
        XCTAssertEqual(p.planned, 360)
        XCTAssertEqual(p.byCategory.map(\.id), ["study", ""])
        XCTAssertEqual(p.byCategory.map(\.minutes), [330, 30])
        XCTAssertEqual(p.periods[1].over, 15)
        XCTAssertEqual(p.periods[3].over, 68)
    }

    func testCarryOverKeepsUnfinishedTasks() {
        var old = LifeDay(date: "2027-01-01", tasks: [LifeTask(id: "a", title: "Left", list: .main),
                                                      LifeTask(id: "b", title: "Done", list: .main, done: true)])
        old.blocks = [LifeBlock(task: "a", period: 0, minutes: 30)]
        var today = LifeDay(date: "2027-01-02", tasks: [LifeTask(title: "Today", list: .main)])
        XCTAssertEqual(LifeCarry.open([today, old], before: today.date).map(\.task.id), ["a"])
        LifeCarry.move("a", from: &old, to: &today)
        XCTAssertEqual(today.tasks.map(\.title), ["Today", "Left"])
        XCTAssertEqual(today.tasks[1].from, "2027-01-01")
        XCTAssertTrue(old.blocks.isEmpty)
        XCTAssertTrue(LifeCarry.open([today, old], before: today.date).isEmpty)
    }

    func testRecordsComeBackFromTheStore() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let lib = Library(store: try FileStore(root: dir))
        var day = LifeDay(date: "2027-01-02", tasks: [LifeTask(title: "قراءة", list: .side, category: "reading")])
        day.wake = LifeBound(fixed: true, clock: 420)
        var doc = Doc(id: "life-day-2027-01-02", device: lib.device)
        doc.raw["life"] = try JSON.of(day)
        try lib.saveLocal(doc)
        XCTAssertTrue(lib.pendingDocs.contains(doc.id))
        let back = try XCTUnwrap(Library(store: lib.store).doc(doc.id)?.raw["life"]).decoded(as: LifeDay.self)
        XCTAssertEqual(back, day)
        XCTAssertEqual(try JSON.of(LifeSettings.standard).decoded(as: LifeSettings.self), .standard)
    }
}
