import XCTest
@testable import ShadowCore

// MARK: - a copy of the PC server (server/shadow-sync.js), in memory

final class FakeServer {
    var code = "111111-222222"
    var rev = 0.0
    var recs: [String: [String: (rev: Double, rec: JSON)]] = ["items": [:], "docs": [:]]
    var files: [String: (rev: Double, name: String, type: String, data: String)] = [:]
    var links: [FakeLink] = []

    func newer(_ a: JSON, than b: JSON?) -> Bool {
        guard let b else { return true }
        return isNewer(updatedAt: a["updatedAt"]?.double ?? 0, dev: a["dev"]?.string ?? "",
                       than: b["updatedAt"]?.double ?? 0, dev: b["dev"]?.string ?? "")
    }

    @discardableResult
    func put(_ kind: String, _ rec: JSON) -> Bool {
        guard let id = rec["id"]?.string, isSafeId(id) else { return false }
        if !newer(rec, than: recs[kind]?[id]?.rec) { return false }
        rev += 1
        recs[kind]![id] = (rev, rec)
        return true
    }

    func putFile(id: String, name: String, data: String) {
        guard files[id] == nil else { return }
        rev += 1
        files[id] = (rev, name, "application/pdf", data)
    }

    private func text(_ j: JSON) -> String { String(data: try! j.data(), encoding: .utf8)! }

    func handle(_ raw: String, from link: FakeLink) {
        guard let m = try? JSON.parse(Data(raw.utf8)) else { return }
        if !link.authed {
            if m["t"]?.string == "hello", m["code"]?.string == code {
                link.authed = true
                let since = m["since"]?.double ?? 0
                var items: [JSON] = [], docs: [JSON] = [], fl: [JSON] = []
                for (_, v) in recs["items"]! where v.rev > since { items.append(v.rec) }
                for (_, v) in recs["docs"]! where v.rev > since { docs.append(v.rec) }
                for (id, f) in files where f.rev > since { fl.append(.object(["id": .string(id), "name": .string(f.name), "type": .string(f.type), "size": 1])) }
                if !items.isEmpty || !docs.isEmpty || !fl.isEmpty {
                    link.deliver(text(.object(["t": "batch", "items": .array(items), "docs": .array(docs), "files": .array(fl)])))
                }
                link.deliver(text(.object(["t": "welcome", "rev": .number(rev)])))
            } else {
                link.deliver(text(.object(["t": "error", "msg": "Wrong pairing code"])))
            }
            return
        }
        switch m["t"]?.string {
        case "push":
            var acc: [String: [JSON]] = ["items": [], "docs": []]
            var done: [String: [JSON]] = ["items": [], "docs": [], "files": []]
            var newerOnServer: [String: [JSON]] = ["items": [], "docs": []]
            var newFiles: [JSON] = []
            for kind in ["items", "docs"] {
                for rec in m[kind]?.array ?? [] {
                    guard let id = rec["id"]?.string else { continue }
                    done[kind]!.append(.string(id))
                    if put(kind, rec) { acc[kind]!.append(rec) } else if let cur = recs[kind]![id] { newerOnServer[kind]!.append(cur.rec) }
                }
            }
            for f in m["files"]?.array ?? [] {
                guard let id = f["id"]?.string else { continue }
                done["files"]!.append(.string(id))
                if files[id] == nil {
                    putFile(id: id, name: f["name"]?.string ?? "f", data: f["data"]?.string ?? "")
                    newFiles.append(.object(["id": .string(id), "name": .string(files[id]!.name), "type": "application/pdf", "size": 1]))
                }
            }
            link.deliver(text(.object(["t": "ack", "rev": .number(rev),
                                       "done": .object(done.mapValues(JSON.array)),
                                       "newer": .object(newerOnServer.mapValues(JSON.array))])))
            if !acc["items"]!.isEmpty || !acc["docs"]!.isEmpty || !newFiles.isEmpty {
                let out = text(.object(["t": "changes", "items": .array(acc["items"]!), "docs": .array(acc["docs"]!),
                                        "files": .array(newFiles), "rev": .number(rev)]))
                for l in links where l !== link && l.authed { l.deliver(out) }
            }
        case "getfile":
            if let id = m["id"]?.string, let f = files[id] {
                link.deliver(text(.object(["t": "file", "id": .string(id), "name": .string(f.name), "type": .string(f.type),
                                           "size": 1, "data": .string(f.data)])))
            }
        default:
            break
        }
    }
}

final class FakeLink: SyncTransport {
    let server: FakeServer
    let engine: SyncEngine
    var authed = false
    var toServer: [String] = []
    var toDevice: [String] = []
    var sentCount = 0

    init(server: FakeServer, engine: SyncEngine) { self.server = server; self.engine = engine }

    func send(_ text: String) { toServer.append(text); sentCount += 1 }
    func deliver(_ text: String) { toDevice.append(text) }

    func connect(code: String? = nil) {
        authed = false
        server.links.append(self)
        engine.transport = self
        engine.opened(code: code ?? server.code)
    }

    func disconnect() {
        server.links.removeAll { $0 === self }
        engine.transport = nil
        engine.closed()
        toServer.removeAll(); toDevice.removeAll()
    }
}

/// Deliver every waiting message, both ways, until everything is quiet.
func pump(_ links: [FakeLink]) {
    for _ in 0..<1000 {
        var moved = false
        for l in links where l.server.links.contains(where: { $0 === l }) {
            while !l.toServer.isEmpty { l.server.handle(l.toServer.removeFirst(), from: l); moved = true }
            while !l.toDevice.isEmpty { l.engine.receive(l.toDevice.removeFirst()); moved = true }
        }
        if !moved { return }
    }
    XCTFail("messages never stopped")
}

// MARK: - tests

final class SyncTests: XCTestCase {
    var dirs: [URL] = []

    override func tearDownWithError() throws {
        for d in dirs { try? FileManager.default.removeItem(at: d) }
    }

    func newDir() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("sn-sync-" + UUID().uuidString)
        dirs.append(u)
        return u
    }

    func device(_ dir: URL, _ server: FakeServer) throws -> (Library, SyncEngine, FakeLink) {
        let lib = Library(store: try FileStore(root: dir))
        let eng = SyncEngine(library: lib)
        return (lib, eng, FakeLink(server: server, engine: eng))
    }

    func json(_ s: String) -> JSON { try! JSON.parse(Data(s.utf8)) }

    /// The web app's library, already on the PC server.
    func seed(_ s: FakeServer) {
        s.put("items", json(##"{"id":"bag1","type":"bag","parentId":null,"order":1,"title":"University","updatedAt":100,"dev":"web-1","createdAt":100,"deleted":false,"collapsed":false,"color":"#e5534b"}"##))
        s.put("items", json(#"{"id":"book1","type":"book","parentId":"bag1","order":1,"title":"Digital Logic","updatedAt":100,"dev":"web-1"}"#))
        s.put("items", json(#"{"id":"sec1","type":"section","parentId":"book1","order":1,"title":"Week 1","updatedAt":100,"dev":"web-1"}"#))
        s.put("items", json(#"{"id":"pg1","type":"page","parentId":"sec1","order":1,"title":"K-maps خرائط","updatedAt":100,"dev":"web-1"}"#))
        s.put("items", json(#"{"id":"pg2","type":"page","parentId":"sec1","order":2,"title":"Lecture PDF","kind":"pdf","updatedAt":100,"dev":"web-1"}"#))
        s.put("docs", json(#"{"id":"pg1","updatedAt":100,"dev":"web-1","paper":{"rule":"grid-small"},"blocks":[],"images":[],"pdfs":[],"strokes":[{"id":"s1","t":"pen","c":"auto","w":2,"p":[1,2,0.5,3,4,0.5]}]}"#))
        s.put("docs", json(#"{"id":"pg2","updatedAt":100,"dev":"web-1","paper":{},"blocks":[],"images":[],"pdfs":[{"id":"p1","file":"file1","name":"L.pdf","x":0,"y":0,"w":794,"pages":[[595,842]]}],"strokes":[]}"#))
        s.putFile(id: "file1", name: "L.pdf", data: Data("%PDF-1.4 hello".utf8).base64EncodedString())
    }

    func testFirstSyncBringsEverythingFromTheServer() throws {
        let server = FakeServer(); seed(server)
        let (lib, eng, link) = try device(newDir(), server)
        link.connect(); pump([link])
        XCTAssertEqual(eng.status, .ok)
        XCTAssertEqual(lib.items.count, 5)
        XCTAssertEqual(lib.children(of: "sec1").map(\.title), ["K-maps خرائط", "Lecture PDF"])
        XCTAssertEqual(lib.store.loadDoc(id: "pg1")?.strokes.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(lib.store.fileURL(id: "file1"))), Data("%PDF-1.4 hello".utf8))
        XCTAssertEqual(lib.state.syncRev, server.rev)
        XCTAssertFalse(lib.hasPending, "what came from the server is not sent back")
        XCTAssertEqual(server.recs["items"]!.count, 5)
    }

    func testChangesReachTheOtherDevice() throws {
        let server = FakeServer(); seed(server)
        let (a, ea, la) = try device(newDir(), server)
        let (b, _, lb) = try device(newDir(), server)
        la.connect(); lb.connect(); pump([la, lb])

        let page = try a.add(.page, under: "sec1", title: "Flip-flops")
        var bag = try XCTUnwrap(a.items["bag1"]); bag.title = "Yarmouk"; try a.update(bag)
        ea.push(); pump([la, lb])

        XCTAssertEqual(b.items[page.id]?.title, "Flip-flops")
        XCTAssertNotNil(b.store.loadDoc(id: page.id), "the new page's content travels too")
        XCTAssertEqual(b.items["bag1"]?.title, "Yarmouk")
        XCTAssertFalse(a.hasPending)
        XCTAssertEqual(ea.status, .ok)
    }

    func testOfflineChangesWaitAndSurviveARestart() throws {
        let server = FakeServer(); seed(server)
        let dir = newDir()
        do {
            let (a, _, la) = try device(dir, server)
            la.connect(); pump([la]); la.disconnect()
            try a.add(.page, under: "sec1", title: "Written offline")
            XCTAssertTrue(a.hasPending)
        }
        // the app is closed and opened again, then the PC comes back online
        let (a2, ea2, la2) = try device(dir, server)
        XCTAssertTrue(a2.hasPending, "unsent changes are remembered")
        la2.connect(); pump([la2])
        XCTAssertTrue(server.recs["items"]!.values.contains { $0.rec["title"]?.string == "Written offline" })
        XCTAssertFalse(a2.hasPending)
        XCTAssertEqual(ea2.status, .ok)
    }

    func testNewestCopyWinsAndUnsentEditsAreKept() throws {
        let server = FakeServer(); seed(server)
        let (a, _, la) = try device(newDir(), server)
        la.connect(); pump([la]); la.disconnect()

        // the PC renamed the book later than this iPad did
        var mine = try XCTUnwrap(a.items["book1"]); mine.title = "iPad name"; try a.update(mine)
        var theirs = server.recs["items"]!["book1"]!.rec.object!
        theirs["title"] = "PC name"; theirs["updatedAt"] = .number(nowMillis() + 60_000); theirs["dev"] = "web-1"
        server.put("items", .object(theirs))

        la.connect(); pump([la])
        XCTAssertEqual(a.items["book1"]?.title, "PC name", "the newer copy wins on both sides")
        XCTAssertEqual(server.recs["items"]!["book1"]!.rec["title"]?.string, "PC name")
        XCTAssertFalse(a.hasPending)
    }

    func testAWrongCodeIsReported() throws {
        let server = FakeServer(); seed(server)
        let (lib, eng, link) = try device(newDir(), server)
        link.connect(code: "000000-000000"); pump([link])
        XCTAssertEqual(eng.status, .error("Wrong pairing code"))
        XCTAssertTrue(lib.items.isEmpty)
    }

    func testFilesTravelBothWays() throws {
        let server = FakeServer()
        let (a, ea, la) = try device(newDir(), server)
        let (b, _, lb) = try device(newDir(), server)
        la.connect(); lb.connect(); pump([la, lb])
        try a.addFile(FileMeta(id: "newpdf", name: "Notes.pdf", type: "application/pdf", size: 3), bytes: Data([7, 8, 9]))
        ea.push(); pump([la, lb])
        XCTAssertNotNil(server.files["newpdf"])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(b.store.fileURL(id: "newpdf"))), Data([7, 8, 9]))
    }

    func testOnlyNewThingsAreSentAfterReconnecting() throws {
        let server = FakeServer(); seed(server)
        let (a, _, la) = try device(newDir(), server)
        la.connect(); pump([la]); la.disconnect()
        let revBefore = a.state.syncRev
        // nothing changed anywhere: reconnecting sends only the hello
        la.sentCount = 0
        la.connect(); pump([la])
        XCTAssertEqual(la.sentCount, 1)
        XCTAssertEqual(a.state.syncRev, revBefore)
    }

    func testBackgroundSavingIsSafe() throws {
        let dir = newDir()
        let lib = Library(store: try FileStore(root: dir))
        let page = try lib.add(.page, under: nil, title: "P")
        var d = try XCTUnwrap(lib.doc(page.id))
        d.strokes = [Stroke(tool: .pen, color: "auto", width: 3, points: [1, 2, 0.5, 3, 4, 0.5])]
        var finished = false
        let saved = lib.saveLocalInBackground(d) { ok in XCTAssertTrue(ok); finished = true }
        // straight away, before the file is written, the newest copy is what you get
        XCTAssertEqual(lib.doc(page.id)?.strokes.count, 1)
        XCTAssertEqual(lib.doc(page.id)?.updatedAt, saved.updatedAt)
        XCTAssertTrue(lib.isPending(.docs, page.id))
        lib.finishWrites()
        let end = Date().addingTimeInterval(5)
        while !finished && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(finished)
        XCTAssertEqual(lib.store.loadDoc(id: page.id)?.strokes.count, 1)
        XCTAssertEqual(Library(store: try FileStore(root: dir)).doc(page.id)?.strokes.count, 1, "on disk after a restart")
    }

    func testMoveAndShiftKeepOrder() throws {
        let lib = Library(store: try FileStore(root: newDir()))
        let bag = try lib.add(.bag, under: nil, title: "Bag")
        let b1 = try lib.add(.book, under: bag.id, title: "One")
        let b2 = try lib.add(.book, under: bag.id, title: "Two")
        let b3 = try lib.add(.book, under: bag.id, title: "Three")
        try lib.shift(b3.id, by: -1)
        XCTAssertEqual(lib.children(of: bag.id).map(\.title), ["One", "Three", "Two"])
        try lib.move(b2.id, under: bag.id, at: 0)
        XCTAssertEqual(lib.children(of: bag.id).map(\.title), ["Two", "One", "Three"])
        let other = try lib.add(.bag, under: nil, title: "Other")
        try lib.move(b1.id, under: other.id)
        XCTAssertEqual(lib.children(of: other.id).map(\.title), ["One"])
        try lib.move(bag.id, under: b3.id) // would put a bag inside its own book: ignored
        XCTAssertNil(lib.items[bag.id]?.parentId)
        var gone = try XCTUnwrap(lib.items[b3.id]); gone.deleted = true; try lib.update(gone)
        XCTAssertEqual(lib.deletedItems().map(\.title), ["Three"])
        try lib.restore(b3.id)
        XCTAssertTrue(lib.deletedItems().isEmpty)
        XCTAssertEqual(lib.path(of: b1.id), ["Other", "One"])
    }

    /// Dragging in the lists: where things may go, and that they land there.
    func testDragToAnotherPlace() throws {
        let lib = Library(store: try FileStore(root: newDir()))
        func make(_ t: ItemType, _ p: String?, _ n: String) throws -> String { try lib.add(t, under: p, title: n).id }
        func names(_ p: String?) -> [String] { lib.children(of: p).map(\.title) }
        func drag(_ id: String, over: String, _ part: Double) throws { if let d = lib.drop(id, over: over, part: part) { try lib.place(id, d) } }
        let bag = try make(.bag, nil, "Bag"), bag2 = try make(.bag, nil, "Bag 2")
        let group = try make(.group, bag, "Group"), a = try make(.book, bag, "A"), b = try make(.book, bag, "B"), group2 = try make(.group, bag, "Group 2")
        // into a group, out of it at its edge, into another bag
        try drag(b, over: group, 0.5)
        XCTAssertEqual(names(group), ["B"])
        try drag(a, over: b, 0.2)
        XCTAssertEqual(names(group), ["A", "B"])
        try drag(b, over: group, 0.1)
        XCTAssertEqual(names(bag), ["B", "Group", "Group 2"])
        try drag(b, over: bag2, 0.9)
        XCTAssertEqual(names(bag2), ["B"])
        // an open group's lower edge is still the group; over a book in another group, a group goes after that one
        XCTAssertEqual(lib.drop(b, over: group, part: 0.95), TreeDrop(id: group, side: .inside))
        XCTAssertEqual(lib.drop(b, over: group2, part: 0.95), TreeDrop(id: group2, side: .after))
        XCTAssertEqual(lib.drop(group2, over: a, part: 0.1), TreeDrop(id: group, side: .after))
        XCTAssertNil(lib.drop(group, over: a, part: 0.1), "not beside itself")
        // bags
        try drag(bag2, over: bag, 0.1)
        XCTAssertEqual(names(nil), ["Bag 2", "Bag"])
        XCTAssertNil(lib.drop(bag, over: group, part: 0.5))
        // sections and pages
        let s1 = try make(.section, a, "S1"), s2 = try make(.section, a, "S2")
        let p1 = try make(.page, s1, "1"), p2 = try make(.page, s1, "2"), p3 = try make(.page, s1, "3")
        try drag(p3, over: p1, 0.3)
        XCTAssertEqual(names(s1), ["3", "1", "2"])
        try drag(p1, over: s2, 0.5)
        XCTAssertEqual(names(s2), ["1"])
        try drag(p2, over: s2, 0.5)
        XCTAssertEqual(names(s2), ["2", "1"], "right under the name of an open section")
        try drag(s1, over: p1, 0.5)
        XCTAssertEqual(names(a), ["S2", "S1"], "a section over another one's pages goes after it")
        XCTAssertNil(lib.drop(p1, over: a, part: 0.5), "a page needs a section")
        try drag(s1, over: b, 0.5)
        XCTAssertEqual(names(b), ["S1"])
        // the empty place under a list
        try lib.place(p2, try XCTUnwrap(lib.dropAtEnd(p2, of: a)))
        XCTAssertEqual(names(s2), ["1", "2"])
        XCTAssertNil(lib.dropAtEnd(p2, of: a), "it is there already")
        try lib.place(bag2, try XCTUnwrap(lib.dropAtEnd(bag2, of: nil)))
        XCTAssertEqual(names(nil), ["Bag", "Bag 2"])
        // let go where it was: nothing changes, nothing is sent
        let was = lib.items[p1]?.updatedAt
        try drag(p1, over: p2, 0.1)
        XCTAssertEqual(lib.items[p1]?.updatedAt, was)
        // all with the same number: there is still a place between them
        for n in ["x", "y", "z"] { let i = try make(.page, s1, n); var m = try XCTUnwrap(lib.items[i]); m.order = 5; try lib.update(m) }
        let same = names(s1)
        try lib.move(p1, under: s1, at: 2)
        XCTAssertEqual(names(s1), Array(same[..<2]) + ["1"] + Array(same[2...]))
    }

    func testSavedPageStaysInMemory() throws {
        let dir = newDir()
        let lib = Library(store: try FileStore(root: dir))
        var pages: [Item] = []
        for i in 0..<10 { pages.append(try lib.add(.page, under: nil, title: "P\(i)")) }
        var d = try XCTUnwrap(lib.doc(pages[0].id))
        d.strokes = [Stroke(tool: .pen, color: "auto", width: 3, points: [1, 2, 0.5, 3, 4, 0.5])]
        var finished = false
        lib.saveLocalInBackground(d) { _ in finished = true }
        lib.finishWrites()
        let end = Date().addingTimeInterval(5)
        while !finished && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(finished)
        // after its own save the open page is not read from disk again
        XCTAssertEqual(lib.cachedDoc(pages[0].id)?.strokes.count, 1)
        XCTAssertEqual(lib.store.loadDoc(id: pages[0].id)?.strokes.count, 1)
        // saving many other pages lets the oldest one go (it is still on disk)
        for p in pages.dropFirst() {
            var x = try XCTUnwrap(lib.doc(p.id))
            x.strokes = []
            try lib.saveLocal(x)
        }
        XCTAssertNil(lib.cachedDoc(pages[0].id))
        XCTAssertEqual(lib.doc(pages[0].id)?.strokes.count, 1)
    }

    func testMessagesMadeInTheBackgroundStayInOrderAndOnTheirConnection() throws {
        final class Collect: SyncTransport {
            var got: [String] = []
            func send(_ text: String) { got.append(text) }
        }
        let lib = Library(store: try FileStore(root: newDir()))
        let engine = SyncEngine(library: lib)
        let t = Collect()
        engine.transport = t
        engine.encodeQueue = DispatchQueue(label: "test-encode")
        func spin(until n: Int) {
            let end = Date().addingTimeInterval(5)
            while t.got.count < n && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        engine.opened(code: "1")
        spin(until: 1)
        engine.receive(#"{"t":"welcome","rev":0}"#)
        _ = try lib.add(.page, under: nil, title: "P")
        engine.push()
        engine.closed()          // the connection drops before the push is written out
        engine.opened(code: "2")
        spin(until: 2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let kinds = t.got.compactMap { try? JSON.parse(Data($0.utf8))["t"]?.string }
        let codes = t.got.compactMap { try? JSON.parse(Data($0.utf8))["code"]?.string }
        // the first hello went out; the push made for the closed connection did not reach the new one
        XCTAssertEqual(kinds, ["hello", "hello"])
        XCTAssertEqual(codes, ["1", "2"])
    }

    func testAPageChangedWhileOnItsWayIsSentAgain() throws {
        let server = FakeServer()
        let (a, eng, la) = try device(newDir(), server)
        la.connect(); pump([la])
        let page = try a.add(.page, under: nil, title: "P")
        eng.push()                                  // the page is on its way…
        Thread.sleep(forTimeInterval: 0.01)
        var d = try XCTUnwrap(a.doc(page.id))
        d.strokes = [Stroke(tool: .pen, color: "auto", width: 3, points: [1, 2, 0.5, 3, 4, 0.5])]
        try a.saveLocal(d)                          // …and changes again before the server answers
        pump([la])
        XCTAssertFalse(a.hasPending)
        let onServer = try XCTUnwrap(server.recs["docs"]![page.id]?.rec)
        XCTAssertEqual(Doc.from(onServer)?.strokes.count, 1, "the newer copy was sent after the first one was confirmed")
    }

    func testPushesMadeInTheBackgroundCarryPagesAndFiles() throws {
        let server = FakeServer()
        let (a, eng, la) = try device(newDir(), server)
        eng.encodeQueue = DispatchQueue(label: "test-encode-push")
        // messages are made in the background and handed over on the main thread
        func settle(_ done: () -> Bool) {
            let end = Date().addingTimeInterval(5)
            while Date() < end {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                pump([la])
                if done() { return }
            }
        }
        la.connect()
        settle { eng.status == .ok }
        XCTAssertEqual(eng.status, .ok)
        let page = try a.add(.page, under: nil, title: "P")
        var d = try XCTUnwrap(a.doc(page.id))
        d.strokes = [Stroke(tool: .pen, color: "auto", width: 3, points: [1, 2, 0.5, 3, 4, 0.5])]
        try a.saveLocal(d)
        try a.addFile(FileMeta(id: "fpdf1", name: "x.pdf", type: "application/pdf", size: 4), bytes: Data("%PDF".utf8))
        eng.push()
        settle { !a.hasPending && !eng.busy }
        XCTAssertFalse(a.hasPending, "everything was sent and confirmed")
        XCTAssertEqual(Doc.from(try XCTUnwrap(server.recs["docs"]![page.id]?.rec))?.strokes.count, 1)
        XCTAssertNotNil(server.files["fpdf1"])
    }

    func testChildrenListsFollowEveryChange() throws {
        let lib = Library(store: try FileStore(root: newDir()))
        let bag = try lib.add(.bag, under: nil, title: "Bag")
        let a = try lib.add(.book, under: bag.id, title: "A")
        XCTAssertEqual(lib.children(of: bag.id).map(\.title), ["A"])
        let b = try lib.add(.book, under: bag.id, title: "B")
        XCTAssertEqual(lib.children(of: bag.id).map(\.title), ["A", "B"])
        var it = try XCTUnwrap(lib.items[a.id]); it.deleted = true; try lib.update(it)
        XCTAssertEqual(lib.children(of: bag.id).map(\.title), ["B"])
        try lib.move(b.id, under: nil)
        XCTAssertEqual(lib.children(of: bag.id).map(\.title), [])
        XCTAssertEqual(lib.children(of: nil).map(\.title), ["Bag", "B"])
    }

    func testPageStampsTellWhatChanged() throws {
        let lib = Library(store: try FileStore(root: newDir()))
        let page = try lib.add(.page, under: nil, title: "P")
        var d = try XCTUnwrap(lib.doc(page.id))
        XCTAssertEqual(lib.docStamp(page.id), d.updatedAt, "a page saved here is known without reading it")
        XCTAssertNil(Library(store: lib.store).docStamp(page.id), "after a restart nothing has changed yet")
        d.raw["updatedAt"] = .number(d.updatedAt + 1000); d.raw["dev"] = "web-1"
        XCTAssertTrue(try lib.merge(d))
        XCTAssertEqual(lib.docStamp(page.id), d.updatedAt, "a page from the server too")
    }
}

