import XCTest
@testable import ShadowCore

/// Records exactly as the web version writes them.
private let webItem = #"{"id":"lq9x2abc1234","type":"page","parentId":"sec01abcdefg","order":3,"title":"Kirchhoff كيرشوف","color":null,"collapsed":false,"deleted":false,"createdAt":1733800000000,"updatedAt":1733800123456,"dev":"web-ab12","links":[{"id":"l1","p":"pg2","b":"","label":"next"}],"future":{"x":1}}"#

private let webDoc = #"""
{"id":"lq9x2abc1234","updatedAt":1733800123456,"dev":"web-ab12",
 "paper":{"rule":"grid-small","color":"green","a4":true,"orient":"p","margin":true,"bg":null},
 "blocks":[{"id":"b1","x":104,"y":150,"w":580,"html":"<h1>Ohm قانون</h1><p><span class=\"todo\" contenteditable=\"false\" data-on=\"1\"></span>V = IR</p>"}],
 "images":[{"id":"i1","x":10,"y":20,"w":100,"h":80,"r":0,"back":false,"src":"data:image/svg+xml;base64,PHN2Zy8+","tpl":1,"keep":1,"lock":1}],
 "pdfs":[],
 "strokes":[{"id":"s1","t":"pen","c":"auto","w":2.5,"p":[10,20,0.5,30.25,40,0.75]},
            {"id":"s2","t":"hl","c":"#ffe14d","w":18,"p":[0,0,0.5,100,0,0.5],"s":1,"np":1,"later":"kept"}],
 "tl":["b-plane"]}
"""#

final class ShadowCoreTests: XCTestCase {
    var tmp: URL!

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("sn-test-" + UUID().uuidString)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    func testItemReadsWebRecord() throws {
        let it = try XCTUnwrap(Item.from(JSON.parse(Data(webItem.utf8))))
        XCTAssertEqual(it.id, "lq9x2abc1234")
        XCTAssertEqual(it.type, .page)
        XCTAssertEqual(it.parentId, "sec01abcdefg")
        XCTAssertEqual(it.title, "Kirchhoff كيرشوف")
        XCTAssertEqual(it.order, 3)
        XCTAssertNil(it.color)
        XCTAssertFalse(it.deleted)
        XCTAssertEqual(it.updatedAt, 1733800123456)
    }

    func testItemRoundTripKeepsEverything() throws {
        let original = try JSON.parse(Data(webItem.utf8))
        let it = try XCTUnwrap(Item.from(original))
        let again = try JSON.parse(it.json.data())
        XCTAssertEqual(again, original, "a record must come back out exactly as it went in")
        XCTAssertEqual(again["future"]?["x"]?.double, 1)
    }

    func testBooleansAndNumbersStayApart() throws {
        let j = try JSON.parse(Data(#"{"a":true,"b":1,"c":0,"d":false,"e":1.5}"#.utf8))
        XCTAssertEqual(j["a"], .bool(true))
        XCTAssertEqual(j["b"], .number(1))
        XCTAssertEqual(j["c"], .number(0))
        XCTAssertEqual(j["d"], .bool(false))
        let text = try XCTUnwrap(String(data: j.data(), encoding: .utf8))
        XCTAssertTrue(text.contains("\"b\":1"), text)
        XCTAssertTrue(text.contains("\"a\":true"), text)
        XCTAssertFalse(text.contains("1.0"), text)
    }

    func testDocReadsWebRecord() throws {
        let d = try XCTUnwrap(Doc.from(JSON.parse(Data(webDoc.utf8))))
        XCTAssertEqual(d.strokes.count, 2)
        XCTAssertEqual(d.strokes[0].tool, .pen)
        XCTAssertEqual(d.strokes[0].color, "auto")
        XCTAssertEqual(d.strokes[0].pointCount, 2)
        XCTAssertEqual(d.strokes[0].points[3], 30.25)
        XCTAssertEqual(d.strokes[1].tool, .hl)
        XCTAssertTrue(d.strokes[1].straight)
        XCTAssertTrue(d.strokes[1].noPressure)
        XCTAssertEqual(d.paper["rule"]?.string, "grid-small")
        XCTAssertEqual(d.blocks.count, 1)
        XCTAssertEqual(d.images.first?["lock"]?.double, 1)
    }

    func testDocRoundTripKeepsEverything() throws {
        let original = try JSON.parse(Data(webDoc.utf8))
        let d = try XCTUnwrap(Doc.from(original))
        XCTAssertEqual(try JSON.parse(d.json.data()), original)
    }

    func testStrokeBounds() {
        let s = Stroke(tool: .pen, color: "auto", width: 2, points: [10, 50, 0.5, 30, 20, 0.5, 5, 40, 0.5])
        let b = s.bounds
        XCTAssertEqual(b.minX, 5); XCTAssertEqual(b.maxX, 30); XCTAssertEqual(b.minY, 20); XCTAssertEqual(b.maxY, 50)
    }

    func testBrokenRecordsAreRejected() throws {
        XCTAssertNil(Item.from(try JSON.parse(Data(#"{"id":"../evil","type":"page"}"#.utf8))))
        XCTAssertNil(Item.from(try JSON.parse(Data(#"{"id":"ok1","type":"spaceship"}"#.utf8))))
        XCTAssertNil(Doc.from(.string("nope")))
        XCTAssertNil(Stroke.from(try JSON.parse(Data(#"{"p":[1,2]}"#.utf8))))
    }

    func testStoreSavesAndReads() throws {
        let store = try FileStore(root: tmp)
        let it = try XCTUnwrap(Item.from(JSON.parse(Data(webItem.utf8))))
        let d = try XCTUnwrap(Doc.from(JSON.parse(Data(webDoc.utf8))))
        try store.save(it)
        try store.save(d)
        XCTAssertEqual(store.loadItems().first, it)
        XCTAssertEqual(store.loadDoc(id: d.id), d)
        XCTAssertEqual(store.docIds(), [d.id])

        let meta = FileMeta(id: "pdf1", name: "Lecture 3.pdf", type: "application/pdf", size: 4)
        try store.saveFile(meta, bytes: Data([1, 2, 3, 4]))
        XCTAssertTrue(store.hasFile(id: "pdf1"))
        XCTAssertEqual(store.fileMeta(id: "pdf1"), meta)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(store.fileURL(id: "pdf1"))), Data([1, 2, 3, 4]))
    }

    func testAnUnreadableFileIsSkipped() throws {
        let store = try FileStore(root: tmp)
        try Data("{ not json".utf8).write(to: tmp.appendingPathComponent("items/broken.json"))
        let it = try XCTUnwrap(Item.from(JSON.parse(Data(webItem.utf8))))
        try store.save(it)
        XCTAssertEqual(store.loadItems().map(\.id), [it.id])
    }

    func testStateKeepsTheDeviceId() throws {
        let a = try FileStore(root: tmp).loadState()
        let b = try FileStore(root: tmp).loadState()
        XCTAssertEqual(a.device, b.device)
        XCTAssertTrue(a.device.hasPrefix("ipad-"))
    }

    func testLibraryTreeAndNewerWins() throws {
        let lib = Library(store: try FileStore(root: tmp))
        let bag = try lib.add(.bag, under: nil, title: "University")
        let book = try lib.add(.book, under: bag.id, title: "Digital Logic")
        let sec = try lib.add(.section, under: book.id, title: "Week 1")
        let p1 = try lib.add(.page, under: sec.id, title: "K-maps")
        let p2 = try lib.add(.page, under: sec.id, title: "Flip-flops")
        XCTAssertEqual(lib.children(of: nil).map(\.title), ["University"])
        XCTAssertEqual(lib.children(of: sec.id).map(\.title), ["K-maps", "Flip-flops"])
        XCTAssertNotNil(lib.store.loadDoc(id: p1.id), "a new page gets an empty doc")

        // an older copy from the server does not replace ours; a newer one does
        var old = p2; old.raw["updatedAt"] = .number(p2.updatedAt - 1000); old.title = "OLD"
        XCTAssertFalse(try lib.merge(old))
        var new = p2; new.raw["updatedAt"] = .number(p2.updatedAt + 1000); new.title = "Flip-flops (PC)"
        XCTAssertTrue(try lib.merge(new))
        XCTAssertEqual(lib.items[p2.id]?.title, "Flip-flops (PC)")

        // everything is still there after a restart
        let again = Library(store: try FileStore(root: tmp))
        XCTAssertEqual(again.children(of: sec.id).map(\.title), ["K-maps", "Flip-flops (PC)"])
        XCTAssertEqual(again.device, lib.device)

        // deleted pages leave the tree
        var gone = try XCTUnwrap(again.items[p1.id]); gone.deleted = true
        try again.update(gone)
        XCTAssertEqual(again.children(of: sec.id).map(\.title), ["Flip-flops (PC)"])
    }

    func testNewPagesUseTheChosenPaper() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("paper-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = Library(store: try FileStore(root: dir))
        let bag = try lib.add(.bag, under: nil, title: "B"), book = try lib.add(.book, under: bag.id, title: "K")
        let sec = try lib.add(.section, under: book.id, title: "S")
        let plain = try lib.add(.page, under: sec.id, title: "")
        XCTAssertEqual(lib.doc(plain.id)?.paper["rule"]?.string, "lines-college")
        lib.defaultPaper = ["rule": "grid-small", "color": "green", "a4": true, "orient": "p", "margin": false, "bg": "#0f1b2d"]
        let p = try lib.add(.page, under: sec.id, title: "")
        let paper = try XCTUnwrap(lib.doc(p.id)?.paper)
        XCTAssertEqual(paper["rule"]?.string, "grid-small")
        XCTAssertEqual(paper["bg"]?.string, "#0f1b2d")
        XCTAssertGreaterThan(p.createdAt, 0)
    }
}
