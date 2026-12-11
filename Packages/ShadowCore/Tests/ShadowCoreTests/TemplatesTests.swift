#if canImport(CoreGraphics) && canImport(CoreText)
import XCTest
import CoreGraphics
@testable import ShadowCore

final class TemplatesTests: XCTestCase {
    func testMyTemplateFromInkPictureAndText() throws {
        let pen = Stroke(tool: .pen, color: "auto", width: 3, points: [100, 100, 0.5, 140, 120, 0.6, 180, 100, 0.9])
        let red = Stroke(tool: .pen, color: "#ff3b30", width: 2, points: [100, 160, 0.5, 200, 160, 0.5], noPressure: true)
        let hl = Stroke(tool: .hl, color: "#ffd60a", width: 16, points: [100, 200, 0.5, 220, 200, 0.5])
        let png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAEUlEQVR4XmP8z4AATEhsPBwAM9EBB8XE3yEAAAAASUVORK5CYII="
        let pic: JSON = .object(["id": "i1", "x": 240, "y": 90, "w": 40, "h": 40, "r": 90, "src": .string(png)])
        let text = Templates.TextPart(x: 100, y: 230, w: 100, h: 60, lines: Templates.lines(html: "<div>Ohm &amp; law</div><div>قانون أوم</div>"))
        XCTAssertEqual(text.lines, ["Ohm & law", "قانون أوم"])

        let made = try XCTUnwrap(Templates.make(strokes: [pen, red, hl], images: [pic], texts: [text]))
        // from x 86 (the highlighter's edge at 92, minus the margin) to 286 (picture right edge 280 + 6)
        XCTAssertEqual(made.w, 200)
        XCTAssertTrue(made.svg.contains("translate(-86 -84)"), made.svg.prefix(300).description)
        XCTAssertTrue(made.svg.contains("stroke=\"#f2f2f2\""), "auto ink saved light, like the web")
        XCTAssertTrue(made.svg.contains("<g opacity=\".38\">"))
        XCTAssertTrue(made.svg.contains("rotate(90 260 110)"))
        XCTAssertTrue(made.svg.contains("Ohm &amp; law"))
        XCTAssertTrue(made.svg.contains("direction=\"rtl\""))

        // it draws, and the result is what the web would load
        let svg = try XCTUnwrap(SVGImage(dataURL: made.src))
        XCTAssertEqual(Int(svg.width), made.w)
        XCTAssertNotNil(svg.image(scale: 1))
        XCTAssertNil(Templates.make(strokes: [], images: [], texts: []))

        // a template made around a placed template draws the inner one too
        let inner = SVGImage.dataURL(svg: "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\" height=\"10\" viewBox=\"0 0 10 10\"><rect width=\"10\" height=\"10\" fill=\"#00ff00\"/></svg>")
        let outer = try XCTUnwrap(Templates.make(strokes: [], images: [.object(["x": 0, "y": 0, "w": 40, "h": 40, "src": .string(inner), "tpl": 1])], texts: []))
        let img = try XCTUnwrap(SVGImage(dataURL: outer.src)?.image(scale: 1))
        XCTAssertGreaterThan(green(img, 20, 20), 200, "the inner template is drawn")
    }

    private func green(_ img: CGImage, _ x: Int, _ y: Int) -> Int {
        var px = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ctx = CGContext(data: &px, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return Int(px[(y * img.width + x) * 4 + 1])
    }

    func testTheLibraryDocLikeTheWeb() throws {
        var lib = Doc(id: Templates.libraryId, device: "ipad")
        let made = try XCTUnwrap(Templates.make(strokes: [Stroke(tool: .pen, color: "auto", width: 2, points: [0, 0, 0.5, 30, 30, 0.5])], images: [], texts: []))
        let a = Templates.addMine(made, name: "  ", to: &lib)
        let b = Templates.addMine(made, name: "Bridge", to: &lib)
        XCTAssertEqual(Templates.mine(lib).map { $0["name"]?.string }, ["My template", "Bridge"])
        XCTAssertEqual(Templates.mine(lib).first?["tpl"]?.truthy, true)

        Templates.remove([a, "b-k2"], builtIn: ["b-k2", "b-k3"], from: &lib)
        XCTAssertEqual(Templates.hidden(lib), ["b-k2"])
        XCTAssertEqual(Templates.mine(lib).count, 1)
        XCTAssertEqual(Templates.removedMine(lib).count, 1)

        Templates.restore("b-k2", in: &lib)
        Templates.restore(a, in: &lib)
        XCTAssertEqual(Templates.hidden(lib), [])
        XCTAssertEqual(Templates.mine(lib).count, 2)

        Templates.deleteForever(b, in: &lib)
        XCTAssertEqual(Templates.mine(lib).map { $0["id"]?.string }, [a])
        // the doc keeps the web's shape
        let back = try XCTUnwrap(Doc.from(lib.json))
        XCTAssertEqual(back.images.count, 1)
    }

    func testPlacedInTheMiddleAndNotOnTopOfAnother() {
        let v = (x: 0.0, y: 0.0, w: 1000.0, h: 800.0)
        let p = Templates.place(w: 400, h: 300, visible: v, existing: [])
        XCTAssertEqual(p.x, 300); XCTAssertEqual(p.y, 250); XCTAssertEqual(p.w, 400)
        let q = Templates.place(w: 400, h: 300, visible: v, existing: [.object(["x": 300, "y": 250])])
        XCTAssertEqual(q.x, 328); XCTAssertEqual(q.y, 278)
        // too big for the screen: made smaller (80%)
        let big = Templates.place(w: 2000, h: 400, visible: v, existing: [])
        XCTAssertEqual(big.w, 800); XCTAssertEqual(big.h, 160)
    }

    func testPicturesMoveGrowAndTurnLikeTheWeb() {
        let b = PictureBox(x: 100, y: 100, w: 200, h: 100)
        XCTAssertTrue(b.contains(150, 120)); XCTAssertFalse(b.contains(90, 120))
        // dragging the bottom-right corner out: top-left stays put, shape kept
        let big = b.resized(corner: 2, from: (300, 200), to: (500, 300))
        XCTAssertEqual(big.x, 100); XCTAssertEqual(big.y, 100); XCTAssertEqual(big.w, 400); XCTAssertEqual(big.h, 200)
        // dragging the top-left corner in: bottom-right stays put, never smaller than 30
        let small = b.resized(corner: 0, from: (100, 100), to: (299, 199))
        XCTAssertEqual(small.h, 30); XCTAssertEqual(small.x + small.w, 300); XCTAssertEqual(small.y + small.h, 200)
        // turning snaps to 15° near it
        let t = b.rotated(from: (200, 0), to: (300 + 1, 150 - 100 + 2))
        XCTAssertEqual(t.r, 45)
        let turned = PictureBox(x: 0, y: 0, w: 100, h: 20, r: 90)
        XCTAssertTrue(turned.contains(50, 50)); XCTAssertFalse(turned.contains(5, 10))
        XCTAssertEqual(turned.corners[0].0, 60, accuracy: 0.001)
        // two fingers: twice as big, moved
        let p = b.pinched(scale: 2, turn: 2, dx: 10, dy: 0)
        XCTAssertEqual(p.w, 400); XCTAssertEqual(p.cx, 210); XCTAssertEqual(p.r, 0)
        XCTAssertEqual(b.turned(by: -90).r, -90)
        XCTAssertEqual(b.moved(dx: 5.4, dy: -3).x, 105)
        let o = big.apply(to: .object(["id": "a", "src": "data:x", "tpl": 1]))
        XCTAssertEqual(o["w"]?.double, 400); XCTAssertEqual(o["tpl"]?.truthy, true); XCTAssertEqual(PictureBox(o), big)
    }

    func testInvertedColoursMatchTheWeb() {
        // the web's invCol(255,255,255) and invCol(63,72,89) (grid colour on a dark page)
        let w = SVGImage.inverted(1, 1, 1)
        XCTAssertEqual(w.0, 0); XCTAssertEqual(w.1, 0); XCTAssertEqual(w.2, 0)
        let g = SVGImage.inverted(63 / 255, 72 / 255, 89 / 255)
        XCTAssertEqual(Int((g.0 * 255).rounded()), 175)
        XCTAssertEqual(Int((g.1 * 255).rounded()), 184)
        XCTAssertEqual(Int((g.2 * 255).rounded()), 201)
    }
}
#endif
