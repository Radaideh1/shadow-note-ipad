import XCTest
@testable import ShadowCore

/// The old records of this app turned into the shared ones, and days changed on two devices.
final class LifeMoveTests: XCTestCase {
    private var dirs: [URL] = []
    override func tearDownWithError() throws { for d in dirs { try? FileManager.default.removeItem(at: d) } }
    private func library() throws -> Library {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("sn-move-" + UUID().uuidString)
        dirs.append(u)
        return Library(store: try FileStore(root: u))
    }
    private func json(_ s: String) -> JSON { try! JSON.parse(Data(s.utf8)) }
    private let amman = LifeDefaults(city: LifeCity.all[0], firstWeekday: 1)

    /// One of everything, as build 89ee162 wrote it.
    private let old: [String: String] = [
        "life-settings": ##"{"city":"Irbid","latitude":32.55,"longitude":35.85,"zone":3,"method":"jordan","wake":{"fixed":false,"prayer":0,"offset":-30,"clock":0},"sleep":{"fixed":false,"prayer":4,"offset":240,"clock":0},"categories":[{"id":"study","name":"Uni","color":"#111111"},{"id":"project","name":"Projects","color":"#986ee2"},{"id":"mine","name":"Mine","color":"#222222"}],"reviewed":"2026-12-20","hidePastEvents":true,"widgets":["prayers","tasks","events","planned"]}"##,
        "life-calendar": #"{"events":[{"id":"ev1","title":"Exam","notes":"bring a pen","date":"2027-01-18","start":540,"end":660,"location":"Hall 3","status":"planned","remindDays":7,"goal":"g1"},{"id":"ev2","title":"Visit","notes":"","date":"2027-01-05","location":"","status":"cancelled","category":"project"}]}"#,
        "life-habits": ##"{"habits":[{"id":"h1","name":"Walk","notes":"","color":"#57ab5a","repeats":"weekdays","weekdays":[1,7],"every":3,"target":1,"unit":"times","start":"2026-12-01","pauses":[{"from":"2026-12-10","to":"2026-12-15"},{"from":"2026-12-20","to":"2026-12-20"}]},{"id":"h2","name":"Read","notes":"n","color":"#57ab5a","category":"reading","repeats":"everyDays","weekdays":[],"every":2,"target":30,"unit":"minutes","start":"2026-12-01","pauses":[{"from":"2026-12-25"}]}]}"##,
        "life-log-2026-12": #"{"month":"2026-12","counts":{"h1":{"2026-12-05":1},"h2":{"2026-12-03":30,"2026-12-05":10},"gone":{"2026-12-05":1}}}"#,
        "life-goals": #"{"goals":[{"id":"g1","title":"Degree","notes":"why","category":"project","created":"2026-12-01","priority":2,"status":"active","level":"year","milestones":[{"id":"m1","title":"First","doneOn":"2026-12-20"},{"id":"m2","title":"Second"}]},{"id":"g2","title":"Done one","notes":"","created":"2026-12-02","priority":1,"status":"completed","level":"month","parent":"g1","milestones":[],"percent":60}]}"#,
        "life-day-2026-12-30": #"{"date":"2026-12-30","tasks":[{"id":"a","title":"Report","list":"study","category":"project","done":false,"subtasks":[{"id":"p","title":"part","minutes":40,"done":true}],"state":"moved","goal":"g1"},{"id":"b","title":"Gone","list":"main","done":false,"subtasks":[],"state":"dropped"},{"id":"c","title":"Later","list":"side","done":false,"subtasks":[],"state":"moved"}],"blocks":[]}"#,
        "life-day-2027-01-01": #"{"date":"2027-01-01","tasks":[{"id":"a2","title":"Report","list":"study","category":"project","done":true,"subtasks":[{"id":"p","title":"part","minutes":40,"done":true}],"state":"open","from":"2026-12-30"},{"id":"event:ev1","title":"Exam","list":"main","done":true,"subtasks":[],"state":"open","source":"event:ev1"},{"id":"habit:h1","title":"Walk","list":"side","done":false,"subtasks":[],"state":"open","source":"habit:h1"},{"id":"habit:h2","title":"Read","list":"side","done":false,"subtasks":[{"id":"x","title":"chapter","minutes":15,"done":false}],"state":"open","source":"habit:h2"}],"blocks":[{"id":"k1","task":"a2","period":2,"minutes":0},{"id":"k2","task":"habit:h1","period":1,"minutes":25},{"id":"k3","task":"habit:h2","period":4,"minutes":20}],"hidden":["event:ev2"],"sleep":{"fixed":true,"prayer":4,"offset":0,"clock":60}}"#,
        "life-journal-2027-01-01": #"{"date":"2027-01-01","title":"New <year>","text":"one\n\nthree","photos":["f1","f2"],"thumbnail":"f2","goal":"g1"}"#,
        "life-journal-2026-12-31": #"{"date":"2026-12-31","title":"","text":"","photos":[]}"#,
    ]
    private func fill(_ lib: Library, leaving out: Set<String> = []) throws {
        for (id, life) in old.sorted(by: { $0.key < $1.key }) where !out.contains(id) {
            try lib.saveLocal(Doc(raw: ["id": .string(id), "updatedAt": 1000, "life": json(life)], strokes: []))
        }
    }
    private func move(_ lib: Library) throws { try lib.moveLife(today: "2027-01-02", defaults: amman) { _ in 180 } }
    /// every shared record without its stamps
    private func shared(_ lib: Library) -> [String: JSON] {
        var out: [String: JSON] = [:]
        for id in lib.store.docIds() where !LifeMove.isOld(id) {
            out[id] = .object(lib.doc(id)!.raw.filter { !["updatedAt", "dev"].contains($0.key) })
        }
        return out
    }

    func testEverythingIsTurnedOver() throws {
        let lib = try library()
        try fill(lib)
        try move(lib)
        let new = shared(lib)
        XCTAssertEqual(Set(new.keys), ["life-set", "life-w-2026-12-20", "life-e-ev1", "life-e-ev2", "life-h-h1", "life-h-h2", "life-m-2026-12",
                                       "life-g-g1", "life-g-g2", "life-d-2026-12-30", "life-d-2027-01-01"])

        let s = LifeSettings(raw: new["life-set"]!.object!, defaults: amman)
        XCTAssertEqual(s.city, "Irbid"); XCTAssertEqual(s.method, "jordan")
        XCTAssertEqual(s.categories.map(\.id), ["study", "projects", "mine", "events"])
        XCTAssertEqual(s.categories[0].name, "Uni")
        XCTAssertEqual(s.dayMode, .relative)
        XCTAssertEqual(s.wakeAt, .init(prayer: 0, minutes: -30)); XCTAssertEqual(s.sleepAt, .init(prayer: 4, minutes: 240))
        XCTAssertEqual(s.raw["weekDay"]?.double, 7)
        XCTAssertEqual(s.raw["review"], .object(["on": true, "when": "end", "day": 6]))
        XCTAssertTrue(s.weather); XCTAssertEqual(s.past, .hide)
        XCTAssertEqual(s.dash, ["now", "tasks", "upcoming", "plan", "review"])
        XCTAssertEqual(new["life-w-2026-12-20"]?["done"]?.bool, true)

        let e = LifeEvent(raw: new["life-e-ev1"]!.object!)
        XCTAssertEqual(e.remind, "2027-01-11"); XCTAssertEqual(e.raw["from"]?.string, "09:00"); XCTAssertEqual(e.raw["to"]?.string, "11:00")
        XCTAssertEqual(e.location, "Hall 3"); XCTAssertEqual(e.goal, "life-g-g1"); XCTAssertEqual(e.status, .open); XCTAssertEqual(e.category, "events")
        XCTAssertTrue(e.seen, "its reminder was checked in the planner")
        XCTAssertEqual(new["life-e-ev2"]?["status"]?.string, "cancelled"); XCTAssertEqual(new["life-e-ev2"]?["cat"]?.string, "projects")

        let walk = LifeHabit(raw: new["life-h-h1"]!.object!), read = LifeHabit(raw: new["life-h-h2"]!.object!)
        XCTAssertEqual(walk.raw["days"], .array([6, 7])); XCTAssertEqual(walk.weekdays, [1, 7])
        XCTAssertEqual(walk.target, 0); XCTAssertFalse(walk.paused); XCTAssertEqual(walk.category, "personal")
        // (the pause of no days made only the usual days before it)
        XCTAssertEqual(walk.past.map(\.until), ["2026-12-09", "2026-12-14", "2026-12-19"])
        XCTAssertEqual(walk.past.map(\.paused), [false, true, false])
        XCTAssertFalse(walk.isDue(on: "2026-12-12", log: LifeHabitLog(), firstWeekday: 1)); XCTAssertTrue(walk.isDue(on: "2026-12-19", log: LifeHabitLog(), firstWeekday: 1))
        XCTAssertEqual(read.repeats, .everyDays); XCTAssertEqual(read.every, 2); XCTAssertEqual(read.unit, .minutes); XCTAssertEqual(read.target, 30)
        XCTAssertTrue(read.paused); XCTAssertEqual(read.past.map(\.until), ["2026-12-24"])
        XCTAssertEqual(new["life-m-2026-12"]?["done"], .object(["life-h-h1": .object(["05": 1]), "life-h-h2": .object(["03": 1])]))
        XCTAssertEqual(new["life-m-2026-12"]?["part"], .object(["life-h-h2": .object(["05": 10])]))

        let g = LifeGoal(raw: new["life-g-g1"]!.object!), g2 = LifeGoal(raw: new["life-g-g2"]!.object!)
        XCTAssertEqual(g.category, "Projects"); XCTAssertEqual(g.priority, .high); XCTAssertEqual(g.level, .year); XCTAssertEqual(g.progress, 0.5)
        XCTAssertEqual(g.milestones[0].doneOn, "2026-12-20"); XCTAssertEqual(g.created, 1_796_083_200_000)
        XCTAssertEqual(g2.parent, "life-g-g1"); XCTAssertEqual(g2.raw["doneOn"]?.string, "2027-01-02"); XCTAssertEqual(g2.raw["progress"]?.double, 60); XCTAssertNil(g2.raw["prio"])

        let a = LifeDay(raw: new["life-d-2026-12-30"]!.object!), b = LifeDay(raw: new["life-d-2027-01-01"]!.object!)
        XCTAssertEqual(a.tasks.map(\.to), ["2027-01-01", nil, "2026-12-31"]); XCTAssertEqual(a.tasks.map(\.dropped), [false, true, false])
        XCTAssertEqual(a.tasks[0].category, "projects"); XCTAssertEqual(a.tasks[0].goal, "life-g-g1"); XCTAssertEqual(a.tasks[0].subtasks[0].minutes, 40)
        XCTAssertEqual(b.tasks.map(\.title), ["Report", "Read"])
        XCTAssertEqual(b.tasks[0].alloc.map(\.raw), [["p": "asr", "min": 40]], "a block without a time had its steps'")
        XCTAssertEqual(b.tasks[1].alloc.map(\.raw), [["p": "isha", "min": 20]])
        XCTAssertEqual(b.extra, ["life-h-h1": .object(["alloc": .array([.object(["p": "dhuhr", "min": 25])])]), "life-e-ev2": .object(["off": true])])
        let p = s.prayers("2027-01-01", zone: 180)
        XCTAssertTrue(b.own! == (p[0] - 30, 1500))
        for id in old.keys where !id.hasPrefix("life-journal-") {
            XCTAssertTrue(LifeMove.isMoved(lib.doc(id)!.raw), id)
            XCTAssertEqual(lib.doc(id)!.raw["life"], json(old[id]!), "the old one is kept as it was")
        }
    }

    func testTwiceOrCutShortGivesTheSame() throws {
        let whole = try library()
        try fill(whole); try move(whole)
        let want = shared(whole)
        try move(whole)
        XCTAssertEqual(shared(whole), want)
        for stop in [1, 4, 8, 10] {
            let lib = try library()
            try fill(lib)
            let m = LifeMove(old: lib.oldLife(), existing: { lib.doc($0)?.raw }, today: "2027-01-02", defaults: amman) { _ in 180 }
            for d in m.records.prefix(stop) { try lib.saveLocal(d) }
            if stop == 10 { var s = lib.doc("life-settings")!; s.raw["moved"] = 1; try lib.saveLocal(s) }
            try move(lib)
            // (each library here got its old records at another moment, and that is when an event or a habit was made)
            func timeless(_ r: [String: JSON]) -> [String: JSON] {
                r.mapValues { v in
                    guard var o = v.object else { return v }
                    o["createdAt"] = nil
                    return .object(o)
                }
            }
            XCTAssertEqual(timeless(shared(lib)), timeless(want), "cut short after \(stop)")
        }
    }

    func testAFixedEndBecomesSoLongAfterItsPrayer() throws {
        let lib = try library()
        func put(_ wake: String, _ sleep: String) throws {
            try lib.saveLocal(Doc(raw: ["id": "life-settings", "life": json("{\"city\":\"Amman\",\"latitude\":31.95,\"longitude\":35.93,\"method\":\"jordan\",\"wake\":\(wake),\"sleep\":\(sleep),\"categories\":[]}")], strokes: []))
        }
        try put(#"{"fixed":false,"prayer":0,"offset":0,"clock":0}"#, #"{"fixed":true,"prayer":4,"offset":0,"clock":30}"#)
        try move(lib)
        let s = LifeSettings(raw: lib.doc("life-set")!.raw, defaults: amman)
        XCTAssertEqual(s.sleepAt, .init(prayer: 4, minutes: 1470 - 1151))
        XCTAssertEqual(s.bounds(nil, prayers: s.prayers("2027-01-02", zone: 180)).sleep, 1470)
    }

    func testADayThePCAlreadyHas() throws {
        let lib = try library()
        try fill(lib)
        let pc = json(#"{"id":"life-d-2027-01-01","updatedAt":5000,"dev":"pc","life":"day","date":"2027-01-01","odd":1,"wake":300,"sleep":1400,"tasks":[{"id":"t9","area":"main","title":"From the PC","odd":2}],"extra":{"life-h-h1":{"alloc":[{"p":"fajr","min":5}]}}}"#)
        try lib.merge(Doc.from(pc)!)
        // an event deleted there does not come back
        try lib.merge(Doc.from(json(#"{"id":"life-e-ev1","updatedAt":5000,"dev":"pc","life":"event","deleted":true}"#))!)
        try move(lib)
        let d = LifeDay(raw: lib.doc("life-d-2027-01-01")!.raw)
        XCTAssertEqual(d.tasks.map(\.title), ["From the PC", "Report", "Read"])
        XCTAssertEqual(JSON.object(d.tasks[0].raw), pc["tasks"]!.array![0])
        XCTAssertEqual(d.raw["odd"]?.double, 1); XCTAssertTrue(d.own! == (300, 1400))
        XCTAssertEqual(d.extra["life-h-h1"], pc["extra"]!["life-h-h1"])
        XCTAssertTrue(d.isOff("life-e-ev2"))
        XCTAssertTrue(LifeEvent(raw: lib.doc("life-e-ev1")!.raw).deleted)
    }

    func testARecordThatCannotBeReadIsLeft() throws {
        let lib = try library()
        try fill(lib, leaving: ["life-calendar"])
        try lib.saveLocal(Doc(raw: ["id": "life-calendar", "life": "broken"], strokes: []))
        try move(lib)
        XCTAssertFalse(LifeMove.isMoved(lib.doc("life-calendar")!.raw))
        XCTAssertTrue(LifeMove.isMoved(lib.doc("life-goals")!.raw))
    }

    // MARK: the journal

    private func picture(_ id: String) -> JSON? { .object(["id": "new", "w": 1360, "h": 1000, "r": 0, "src": "data:x"]) }

    func testTheJournalBecomesPages() throws {
        let lib = try library()
        try fill(lib)
        let id = "life-journal-2027-01-01", page = "life-j-2027-01-01"
        func run() throws -> [String] { try lib.moveJournal(id, picture: picture) { _, _ in 100 } }
        XCTAssertEqual(try run(), ["f1", "f2"])
        XCTAssertNil(lib.items[page], "nothing until its pictures are here")
        for f in ["f1", "f2"] { try lib.store.saveFile(FileMeta(id: f, name: "p.jpg", type: "image/jpeg", size: 1), bytes: Data([1])) }
        XCTAssertEqual(try run(), [])
        let d = lib.doc(page)!
        XCTAssertEqual(d.blocks.count, 1)
        XCTAssertEqual(d.blocks[0]["html"]?.string, "<h2 dir=\"auto\">New &lt;year&gt;</h2><div dir=\"auto\">one</div><div dir=\"auto\"><br></div><div dir=\"auto\">three</div>")
        // 680 wide and 500 high: the second does not fit on the first sheet
        XCTAssertEqual(d.images.map { $0["y"]?.double }, [250, 1143])
        XCTAssertEqual(d.images.map { $0["w"]?.double }, [680, 680]); XCTAssertEqual(d.images.map { $0["h"]?.double }, [500, 500])
        XCTAssertEqual(lib.items[page]?.raw["thumb"]?.string, d.images[1]["id"]?.string)
        XCTAssertEqual(lib.items[page]?.raw["goal"]?.string, "life-g-g1")
        XCTAssertTrue(LifeMove.isMoved(lib.doc(id)!.raw))
        XCTAssertTrue(lib.store.hasFile(id: "f1"))
        // cut short before the mark: not twice on the page
        var o = lib.doc(id)!; o.raw["moved"] = nil; try lib.saveLocal(o)
        _ = try run()
        XCTAssertEqual(lib.doc(page)?.blocks.count, 1); XCTAssertEqual(lib.doc(page)?.images.count, 2)
        // one with nothing in it makes no page
        XCTAssertEqual(try lib.moveJournal("life-journal-2026-12-31", picture: picture) { _, _ in 0 }, [])
        XCTAssertNil(lib.items["life-j-2026-12-31"])
        XCTAssertTrue(LifeMove.isMoved(lib.doc("life-journal-2026-12-31")!.raw))
    }

    func testTheJournalGoesBelowWhatIsThere() throws {
        let lib = try library()
        try fill(lib)
        for f in ["f1", "f2"] { try lib.store.saveFile(FileMeta(id: f, name: "p.jpg", type: "image/jpeg", size: 1), bytes: Data([1])) }
        let page = try lib.openJournal("2027-01-01")
        var d = lib.doc(page)!
        d.strokes = [Stroke(tool: .pen, color: "auto", width: 2, points: [10, 10, 0.5, 20, 400, 0.5])]
        try lib.saveLocal(d)
        _ = try lib.moveJournal("life-journal-2027-01-01", picture: picture) { _, _ in 100 }
        XCTAssertEqual(lib.doc(page)?.strokes.count, 1)
        XCTAssertEqual(lib.doc(page)?.blocks[0]["y"]?.double, 421)
    }

    // MARK: with the server

    func testNothingIsTurnedOverBeforeTheServersCopiesAreHere() throws {
        let server = FakeServer(), lib = try library(), engine = SyncEngine(library: lib), link = FakeLink(server: server, engine: engine)
        try fill(lib)
        server.put("docs", json(#"{"id":"life-d-2027-01-01","updatedAt":10,"dev":"pc","life":"day","date":"2027-01-01","tasks":[{"id":"t9","area":"main","title":"From the PC"}]}"#))
        var caughtUp = 0
        engine.onCaughtUp = {
            caughtUp += 1
            XCTAssertNotNil(lib.doc("life-d-2027-01-01"), "the server's day is here first")
            try? self.move(lib)
        }
        link.connect()
        XCTAssertEqual(caughtUp, 0)
        pump([link])
        XCTAssertEqual(caughtUp, 1)
        let there = LifeDay(raw: server.recs["docs"]!["life-d-2027-01-01"]!.rec.object!)
        XCTAssertEqual(there.tasks.map(\.title), ["From the PC", "Report", "Read"])
        XCTAssertNotNil(server.recs["docs"]!["life-e-ev1"])
        XCTAssertFalse(lib.hasPending)
    }

    /// Two devices change one day, and one month, while they cannot reach each other.
    func testBothSidesOfADayAreKept() throws {
        // (the PC's newer than the iPad's, or older; while connected an older one would have come here at once)
        for (later, whenSending) in [(60_000.0, false), (60_000.0, true), (0.5, false)] {
            do {
                let server = FakeServer(), lib = try library(), engine = SyncEngine(library: lib), link = FakeLink(server: server, engine: engine)
                try lib.saveLocal(Doc(raw: LifeDay(date: "2027-01-02", tasks: [LifeTask(id: "a", title: "both", list: .main)]).raw.merging(["id": "life-d-2027-01-02"]) { $1 }, strokes: []))
                try lib.saveLocal(Doc(raw: ["id": "life-m-2027-01", "life": "month", "done": .object(["life-h-a": .object(["01": 1])])], strokes: []))
                link.connect(); pump([link])
                if !whenSending { link.disconnect() }

                var day = server.recs["docs"]!["life-d-2027-01-02"]!.rec.object!, month = server.recs["docs"]!["life-m-2027-01"]!.rec.object!
                day["tasks"] = .array(day["tasks"]!.array! + [.object(["id": "pc", "title": "PC"])])
                day["extra"] = .object(["life-h-a": .object(["off": true])])
                month["done"] = .object(["life-h-a": .object(["01": 1, "03": 1]), "life-h-b": .object(["03": 1])])
                for var o in [day, month] { o["dev"] = "pc"; o["updatedAt"] = .number(o["updatedAt"]!.double! + later); XCTAssertTrue(server.put("docs", .object(o))) }

                var mine = LifeDay(raw: lib.doc("life-d-2027-01-02")!.raw)
                mine.tasks.append(LifeTask(id: "pad", title: "iPad", list: .side))
                var m = LifeMonth(raw: lib.doc("life-m-2027-01")!.raw)
                m.put("done", "life-h-a", "02", 1)
                for raw in [mine.raw, m.raw] { try lib.saveLocal(Doc(raw: raw, strokes: [])) }
                if whenSending { engine.push() } else { link.connect() }
                pump([link])

                let name = "\(later) \(whenSending)"
                for raw in [lib.doc("life-d-2027-01-02")!.raw, server.recs["docs"]!["life-d-2027-01-02"]!.rec.object!] {
                    XCTAssertEqual(Set(LifeDay(raw: raw).tasks.map(\.id)), ["a", "pc", "pad"], name)
                    XCTAssertTrue(LifeDay(raw: raw).isOff("life-h-a"), name)
                }
                for raw in [lib.doc("life-m-2027-01")!.raw, server.recs["docs"]!["life-m-2027-01"]!.rec.object!] {
                    XCTAssertEqual(raw["done"], .object(["life-h-a": .object(["01": 1, "02": 1, "03": 1]), "life-h-b": .object(["03": 1])]), name)
                }
                XCTAssertFalse(lib.hasPending, name)
                XCTAssertEqual(engine.status, .ok)
            }
        }
    }
}
