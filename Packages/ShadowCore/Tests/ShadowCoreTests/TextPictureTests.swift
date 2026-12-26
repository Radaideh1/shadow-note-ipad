import XCTest
@testable import ShadowCore

/// Pictures among the words of a box, and the rules of pages from OneNote.
final class TextPictureTests: XCTestCase {
    private let html = "<div dir=\"auto\" data-id=\"l1\">before</div>"
        + "<div dir=\"rtl\" style=\"text-align:center\" data-id=\"l2\"><img data-id=\"x-p1\" width=\"300\" height=\"150\"></div>"
        + "<div dir=\"auto\" data-id=\"l3\">after</div>"
    private func record(_ id: String, box: String?) -> JSON {
        var m: [String: JSON] = ["id": .string(id), "x": 100, "y": 178, "w": 300, "h": 150, "r": 0, "src": "data:image/png;base64,AA"]
        if let box { m["in"] = .string(box) }
        return .object(m)
    }
    private func block(_ id: String, _ html: String) -> JSON { .object(["id": .string(id), "x": 64, "y": 100, "w": 460, "html": .string(html)]) }

    func testTheTag() {
        XCTAssertEqual(TextPictures.tags(html), [.init(id: "p1", w: 300, h: 150)])
        XCTAssertTrue(html.contains(TextPictures.tags(html)[0].html))
        XCTAssertEqual(TextPictures.tags("<div><img src=\"a.png\" width=\"3\" height=\"3\"><img data-id=\"l9\" width=\"3\" height=\"3\"></div>"), [])
        XCTAssertEqual(PasteHTML.withoutIds(html).components(separatedBy: "data-id").count, 2, "only the picture's own id stays")
        XCTAssertNil(TextPictures.only(html))
        XCTAssertEqual(TextPictures.only("<div dir=\"rtl\"><img data-id=\"x-p1\" width=\"30.5\" height=\"15\"></div>")?.w, 30.5)
    }

    func testAPictureIsNotNothing() {
        let table = "<table><tbody><tr><td>a</td></tr></tbody></table>"
        let one = "<div dir=\"ltr\"><img data-id=\"x-p1\" width=\"30\" height=\"15\"></div>"
        XCTAssertEqual(HTML.parts(table + one).count, 2)
        guard case .table(let t)? = HTML.parts("<table><tbody><tr><td dir=\"rtl\"><img data-id=\"x-p1\" width=\"30\" height=\"15\"></td></tr></tbody></table>").first else { return XCTFail("no table") }
        XCTAssertFalse(t.cells[0].isEmpty)
        XCTAssertEqual(TextPictures.tags(t.html).count, 1)
    }

    func testOpenedAndSynced() {
        var d = Doc(id: "page", device: "t")
        d.raw["blocks"] = .array([block("b1", html)])
        d.raw["images"] = .array([record("p1", box: "b1"), record("p2", box: "b1"), record("p3", box: "gone"), record("p4", box: nil)])
        let o = TextPictures.opened(d)
        XCTAssertEqual(o.images.map { TextPictures.box($0) }, ["b1", nil, nil, nil], "what no text names is a picture of the page, never lost")
        XCTAssertEqual(o.images.count, 4)

        // its tag was deleted here: the record goes too; the free ones stay
        let without = TextPictures.synced(o.images, blocks: [block("b1", "<div>before</div>")]) { _ in nil }
        XCTAssertEqual(without.compactMap { $0["id"]?.string }, ["p2", "p3", "p4"])
        // back again, and one whose picture nobody has only keeps its room
        let back = TextPictures.synced(without, blocks: [block("b1", html + "<div><img data-id=\"x-no\" width=\"9\" height=\"9\"></div>")]) { $0 == "p1" ? self.record("p1", box: nil) : nil }
        XCTAssertEqual(back.count, 4)
        XCTAssertEqual(back.last.flatMap(TextPictures.box), "b1")

        let placed = TextPictures.placed(o.images, at: ["p1": .init(x: 70.4, y: 130.2, w: 299.8, h: 150), "p4": .init(x: 1, y: 1, w: 1, h: 1)])
        XCTAssertEqual(placed[0]["x"]?.double, 70)
        XCTAssertEqual(placed[0]["w"]?.double, 300)
        XCTAssertEqual(placed[3]["x"]?.double, 100, "a free picture stays where it is")
    }

    func testSizes() {
        XCTAssertEqual(TextPictures.firstSize(1600, 800, room: 2000).w, 620)
        XCTAssertEqual(TextPictures.firstSize(1600, 800, room: 300).h, 150)
        XCTAssertEqual(TextPictures.firstSize(100, 50, room: 300).w, 100)
        XCTAssertEqual(TextPictures.resized(300, 150, corner: 2, dx: 300, dy: 150, most: 2400).w, 600)
        XCTAssertEqual(TextPictures.resized(300, 150, corner: 0, dx: 1000, dy: 1000, most: 2400).w, 24)
        XCTAssertEqual(TextPictures.resized(300, 150, corner: 1, dx: 300, dy: -150, most: 400).h, 200)
    }

    func testPastedPictures() {
        let web = "<p>one</p><p><img alt=\"x\" src=\"data:image/png;base64,AAAA\" width=\"80\"></p><img src=\"https://example.com/a.png\"><p>two</p>"
        var asked: [Double?] = []
        let own = TextPictures.embedded(web) { _, w in asked.append(w); return .init(id: "n1", w: 80, h: 40) }
        XCTAssertEqual(asked, [80])
        let clean = Markdown.pasted(text: "one two", html: own, pictures: ["n1"])
        XCTAssertEqual(TextPictures.tags(clean), [.init(id: "n1", w: 80, h: 40)])
        XCTAssertFalse(clean.contains("src="))
        XCTAssertEqual(TextPictures.tags(Markdown.pasted(text: "one two", html: own)), [], "a picture that is not ours is not taken")
        let out = PasteHTML.forOthers(TextPictures.withSources(html) { _ in "data:image/png;base64,AA" })
        XCTAssertTrue(out.contains("<img src=\"data:image/png;base64,AA\" width=\"300\""))
        XCTAssertFalse(out.contains("data-id"))
    }

    func testRulesOfImportedPages() {
        XCTAssertEqual(Paper.spacing(["rule": "lines-college", "gap": 23.5]), 23.5)
        XCTAssertEqual(Paper.spacing(["rule": "lines-wide"]), 40)
        XCTAssertNotNil(Paper.ownLine(["line": "#d0d0d8"], page: (1, 1, 1)))
        XCTAssertNil(Paper.ownLine(["line": "#d0d0d8"], page: (0.1, 0.1, 0.1)), "on a page made dark the light rules would glare")
        XCTAssertNil(Paper.ownLine([:], page: (1, 1, 1)))
    }
}
