import XCTest
@testable import ShadowCore
#if canImport(PencilKit)
import PencilKit
#endif

final class GeometryTests: XCTestCase {
    func doc(_ s: String) -> Doc { Doc.from(try! JSON.parse(Data(s.utf8)))! }

    func testANormalPageIsSixByThreeA4() {
        let g = PageGeometry(doc: doc(#"{"id":"p","paper":{"orient":"p"},"strokes":[]}"#), isPDFPage: false)
        XCTAssertEqual(g.width, 6 * 794)
        XCTAssertEqual(g.height, 3 * 1123)
        XCTAssertEqual(g.columns, 6)
        XCTAssertEqual(g.rows, 3)
        XCTAssertEqual(g.cellNumber(column: 0, row: 0), 1)
        XCTAssertEqual(g.cellNumber(column: 0, row: 1), 2)
        XCTAssertEqual(g.cellNumber(column: 1, row: 0), 4)
    }

    func testLandscapeSwapsTheCells() {
        let g = PageGeometry(doc: doc(#"{"id":"p","paper":{"orient":"l"},"strokes":[]}"#), isPDFPage: false)
        XCTAssertEqual(g.width, 6 * 1123)
        XCTAssertEqual(g.height, 3 * 794)
    }

    func testOlderNotesFurtherOutGrowTheBoard() {
        let g = PageGeometry(doc: doc(#"{"id":"p","paper":{},"strokes":[{"id":"s","t":"pen","c":"auto","w":2,"p":[7000,100,0.5,7100,120,0.5]}]}"#), isPDFPage: false)
        XCTAssertEqual(g.width, 9 * 794)
        XCTAssertEqual(g.height, 3 * 1123)
    }

    func testPDFPagesAreStackedLikeTheWebApp() {
        let d = doc(#"{"id":"p","paper":{},"strokes":[],"pdfs":[{"id":"x","file":"f1","name":"a.pdf","x":40,"y":110,"w":794,"pages":[[595,842],[842,595]]}]}"#)
        let g = PageGeometry(doc: d, isPDFPage: true)
        XCTAssertTrue(g.isPDF)
        XCTAssertEqual(g.pdfPages.count, 2)
        XCTAssertEqual(g.pdfPages[0].y, 110)
        XCTAssertEqual(g.pdfPages[0].h, 842 * 794 / 595, accuracy: 0.001)
        XCTAssertEqual(g.pdfPages[1].y, 110 + 842 * 794 / 595 + 22, accuracy: 0.001)
        XCTAssertEqual(g.width, 40 * 2 + 794)
        // inside a normal page a PDF has a 36-unit title bar above it
        let g2 = PageGeometry(doc: d, isPDFPage: false)
        XCTAssertEqual(g2.pdfPages[0].y, 146)
        XCTAssertFalse(g2.isPDF)
    }

    func testRulesAndColours() {
        XCTAssertEqual(Paper.rule("grid-small"), Paper.Rule(spacing: 16, kind: .grid))
        XCTAssertEqual(Paper.rule(nil), Paper.Rule(spacing: 28, kind: .lines))
        XCTAssertEqual(Paper.rule("nonsense").spacing, 28)
        XCTAssertGreaterThan(Paper.lightness("#ffffff"), 0.9)
        XCTAssertLessThan(Paper.lightness("#101012"), 0.1)
    }
}

#if canImport(PencilKit)
final class InkTests: XCTestCase {
    let auto = InkConvert.color(hex: "#f2f2f2")!

    func web(_ s: String) -> Stroke { Stroke.from(try! JSON.parse(Data(s.utf8)))! }

    func testUntouchedStrokesComeBackExactly() {
        let strokes = [
            web(#"{"id":"a1","t":"pen","c":"auto","w":3.5,"p":[10,20,0.5,30.333,40.777,0.9,50,45,0.2]}"#),
            web(##"{"id":"a2","t":"pen","c":"#e5534b","w":2,"p":[100,100,0.5,180,120,0.5],"s":1,"later":"kept"}"##),
            web(##"{"id":"a3","t":"hl","c":"#ffe14d","w":18,"p":[0,200,0.5,300,200,0.5]}"##),
            web(#"{"id":"a4","t":"pen","c":"auto","w":3.5,"p":[500,500,0.5]}"#),
        ]
        let loaded = InkConvert.drawing(from: strokes, auto: auto)
        XCTAssertEqual(loaded.drawing.strokes.count, 4)
        let back = InkConvert.strokes(from: loaded.drawing, originals: loaded.originals, auto: auto).strokes
        XCTAssertEqual(Set(back.map(\.id)), ["a1", "a2", "a3", "a4"])
        for s in strokes { XCTAssertEqual(back.first(where: { $0.id == s.id }), s, "stroke \(s.id) must be unchanged") }
    }

    func testHighlightersAreDrawnUnderPens() {
        let loaded = InkConvert.drawing(from: [
            web(#"{"id":"p","t":"pen","c":"auto","w":3,"p":[0,0,0.5,10,10,0.5]}"#),
            web(##"{"id":"h","t":"hl","c":"#ffe14d","w":18,"p":[0,0,0.5,10,10,0.5]}"##),
        ], auto: auto)
        XCTAssertEqual(loaded.drawing.strokes.first?.ink.inkType, .marker)
        XCTAssertEqual(loaded.drawing.strokes.last?.ink.inkType, .pen)
    }

    func testHighlightersAreHiddenInPencilKitButKeepTheirColour() {
        let loaded = InkConvert.drawing(from: [web(##"{"id":"h","t":"hl","c":"#ffe14d","w":18,"p":[0,0,0.5,90,0,0.5]}"##)], auto: auto)
        var a: CGFloat = 0, r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        #if canImport(UIKit)
        loaded.drawing.strokes[0].ink.color.getRed(&r, green: &g, blue: &b, alpha: &a)
        #else
        loaded.drawing.strokes[0].ink.color.usingColorSpace(.sRGB)!.getRed(&r, green: &g, blue: &b, alpha: &a)
        #endif
        XCTAssertLessThan(a, 0.05, "PencilKit keeps it almost invisible; the app draws it as one layer")
        XCTAssertEqual(InkConvert.hex(loaded.drawing.strokes[0].ink.color), "#ffe14d")
        // a new highlighter stroke drawn with the hidden colour is saved with its real colour
        let fresh = PKStroke(ink: PKInk(.marker, color: InkConvert.color(hex: "#7dff9a")!.withAlphaComponent(InkConvert.hiddenHighlightAlpha)),
                             path: PKStrokePath(controlPoints: [PKStrokePoint(location: CGPoint(x: 0, y: 0), timeOffset: 0, size: CGSize(width: 18, height: 18), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
                                                                PKStrokePoint(location: CGPoint(x: 80, y: 0), timeOffset: 0.1, size: CGSize(width: 18, height: 18), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)],
                                                creationDate: Date()))
        let saved = InkConvert.strokes(from: PKDrawing(strokes: [fresh]), originals: [:], auto: auto).strokes
        XCTAssertEqual(saved.first?.tool, .hl)
        XCTAssertEqual(saved.first?.color, "#7dff9a")
    }

    func testANewPencilStrokeIsSaved() {
        var pts: [PKStrokePoint] = []
        for i in 0..<20 {
            pts.append(PKStrokePoint(location: CGPoint(x: 100 + Double(i) * 5, y: 300), timeOffset: Double(i) * 0.01,
                                     size: CGSize(width: InkConvert.pointSize(3), height: InkConvert.pointSize(3)), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2))
        }
        let red = PKStroke(ink: PKInk(.pen, color: InkConvert.color(hex: "#e5534b")!), path: PKStrokePath(controlPoints: pts, creationDate: Date()), transform: .identity, mask: nil)
        let white = PKStroke(ink: PKInk(.pen, color: auto), path: PKStrokePath(controlPoints: pts, creationDate: Date()), transform: CGAffineTransform(translationX: 0, y: 100), mask: nil)
        let marker = PKStroke(ink: PKInk(.marker, color: InkConvert.color(hex: "#ffe14d")!), path: PKStrokePath(controlPoints: pts, creationDate: Date()), transform: .identity, mask: nil)
        let saved = InkConvert.strokes(from: PKDrawing(strokes: [red, white, marker]), originals: [:], auto: auto)
        let out = saved.strokes
        // saving again keeps the same ids
        let again2 = InkConvert.strokes(from: PKDrawing(strokes: [red, white, marker]), originals: saved.originals, auto: auto).strokes
        XCTAssertEqual(again2.map(\.id), out.map(\.id))
        XCTAssertEqual(out.count, 3)
        XCTAssertEqual(out[0].tool, .pen)
        XCTAssertEqual(out[0].color, "#e5534b")
        XCTAssertEqual(out[0].width, 3, accuracy: 0.6)
        XCTAssertGreaterThan(out[0].pointCount, 10)
        XCTAssertEqual(out[0].points[0], 100, accuracy: 3)
        XCTAssertEqual(out[0].points[1], 300, accuracy: 3)
        XCTAssertEqual(out[1].color, "auto", "the paper's ink colour is saved as auto")
        XCTAssertEqual(out[1].points[1], 400, accuracy: 3, "a moved stroke is saved where it now is")
        XCTAssertEqual(out[2].tool, .hl)
        XCTAssertEqual(out[2].color, "#ffe14d")
        for s in out { XCTAssertTrue(isSafeId(s.id)) }
        // and it survives the trip to JSON and back
        let again = Stroke.from(out[0].json)
        XCTAssertEqual(again, out[0])
    }

    /// Every width is drawn as thick as it says, from a hairline to a thick pen (PencilKit's own sizes are not).
    func testPensAreDrawnAsThickAsSaved() throws {
        var seen: [Double] = []
        for width in [0.5, 0.7, 1.2, 2, 3.5, 6, 10, 16] {
            let s = InkConvert.pkStroke(Stroke(tool: .pen, color: "#000000", width: width, points: [10, 50, 0.5, 110, 50, 0.5], straight: true), auto: auto)!
            let img = PKDrawing(strokes: [s]).image(from: CGRect(x: 0, y: 0, width: 120, height: 100), scale: 4)
            #if canImport(UIKit)
            let made = img.cgImage
            #else
            let made = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
            #endif
            let cg = try XCTUnwrap(made)
            let ctx = try XCTUnwrap(CGContext(data: nil, width: 480, height: 400, bitsPerComponent: 8, bytesPerRow: 1920,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 480, height: 400))
            let px = ctx.data!.bindMemory(to: UInt8.self, capacity: 1920 * 400)
            var sum = 0.0
            for y in 0..<400 { sum += Double(px[y * 1920 + 240 * 4 + 3]) / 255 }
            print("PROBE saved \(width) is drawn \((sum / 4 * 100).rounded() / 100) wide")
            XCTAssertEqual(sum / 4, width, accuracy: max(0.35, width * 0.15))
            XCTAssertGreaterThan(sum / 4, seen.last ?? 0.1, "every step is thicker than the one before")
            seen.append(sum / 4)
        }
    }

    func testSelectedInkIsRecolouredMovedAndMadeThicker() {
        let loaded = InkConvert.drawing(from: [web(#"{"id":"a1","t":"pen","c":"auto","w":2,"p":[10,20,0.5,30,40,0.5,50,20,0.5]}"#)], auto: auto)
        let s = loaded.drawing.strokes[0]
        func saved(_ x: PKStroke) -> Stroke { InkConvert.strokes(from: PKDrawing(strokes: [x]), originals: loaded.originals, auto: auto).strokes[0] }
        // a new colour alone must be saved (the stroke is in the same place)
        let red = saved(InkConvert.restyled(s, color: InkConvert.color(hex: "#e5534b"), width: nil))
        XCTAssertEqual(red.color, "#e5534b")
        XCTAssertEqual(red.width, 2, accuracy: 0.05)
        XCTAssertEqual(saved(InkConvert.restyled(s, color: nil, width: 6)).width, 6, accuracy: 0.1)
        // twice as big around (0, 0), and 100 to the right
        let big = saved(InkConvert.moved(s, by: CGAffineTransform(scaleX: 2, y: 2).concatenating(CGAffineTransform(translationX: 100, y: 0))))
        XCTAssertEqual(big.points[0], 120, accuracy: 1)
        XCTAssertEqual(big.points[1], 40, accuracy: 1)
        XCTAssertEqual(big.width, 4, accuracy: 0.1)
        XCTAssertEqual(big.color, "auto")
    }

    func testAnErasedPartIsNotSaved() {
        var pts: [PKStrokePoint] = []
        for i in 0..<40 {
            pts.append(PKStrokePoint(location: CGPoint(x: Double(i) * 10, y: 50), timeOffset: Double(i) * 0.01,
                                     size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2))
        }
        #if canImport(UIKit)
        let mask = UIBezierPath(rect: CGRect(x: -10, y: 0, width: 150, height: 100))
        #else
        let mask = NSBezierPath(rect: CGRect(x: -10, y: 0, width: 150, height: 100))
        #endif
        let pk = PKStroke(ink: PKInk(.pen, color: auto), path: PKStrokePath(controlPoints: pts, creationDate: Date()), transform: .identity, mask: mask)
        let out = InkConvert.webStrokes(pk, auto: auto)
        XCTAssertEqual(out.count, 1)
        let xs = stride(from: 0, to: out[0].points.count, by: 3).map { out[0].points[$0] }
        XCTAssertLessThanOrEqual(xs.max() ?? 999, 141)
    }

    func testLargePagesConvertQuickly() {
        var strokes: [Stroke] = []
        for k in 0..<3000 {
            var p: [Double] = []
            for i in 0..<60 { p += [Double(k % 60) * 70 + Double(i) * 1.5, Double(k / 60) * 60 + sin(Double(i) / 5) * 8, 0.5] }
            strokes.append(Stroke(tool: k % 10 == 0 ? .hl : .pen, color: k % 3 == 0 ? "auto" : "#4f8ff7", width: 3, points: p))
        }
        let t0 = Date()
        let loaded = InkConvert.drawing(from: strokes, auto: auto)
        let back = InkConvert.strokes(from: loaded.drawing, originals: loaded.originals, auto: auto).strokes
        let seconds = Date().timeIntervalSince(t0)
        XCTAssertEqual(back.count, strokes.count)
        XCTAssertEqual(Set(back.map(\.id)), Set(strokes.map(\.id)), "every untouched stroke is recognised")
        XCTAssertLessThan(seconds, 4, "3000 strokes took \(seconds) s")
        print("PERF: 3000 strokes there and back in \(String(format: "%.3f", seconds)) s")
    }
}
#endif

final class ExportTests: XCTestCase {
    private func doc() -> Doc { Doc(id: "d", device: "t") }

    func testOnlyPagesWithWritingInColumnOrder() {
        var d = doc()
        // something on A4 1 (top-left), A4 5 (column 2, middle) and A4 3 (column 1, bottom)
        d.strokes = [Stroke(tool: .pen, color: "auto", width: 3, points: [100, 100, 0.5, 200, 120, 0.5]),
                     Stroke(tool: .pen, color: "auto", width: 3, points: [900, 1300, 0.5, 950, 1350, 0.5]),
                     Stroke(tool: .pen, color: "auto", width: 3, points: [300, 2400, 0.5, 320, 2500, 0.5])]
        let g = PageGeometry(doc: d, isPDFPage: false)
        let cells = g.exportCells(doc: d)
        XCTAssertEqual(cells.map(\.number), [1, 3, 5], "down each column first: 1 2 3 / 4 5 6")
        XCTAssertEqual(cells[0].pointWidth, 595.28); XCTAssertEqual(cells[0].pointHeight, 841.89)
        XCTAssertEqual(cells[2].x, 794); XCTAssertEqual(cells[2].y, 1123)
    }

    func testAStrokeAcrossTwoPagesPrintsBoth() {
        var d = doc()
        d.strokes = [Stroke(tool: .pen, color: "auto", width: 3, points: [700, 100, 0.5, 900, 100, 0.5])]
        XCTAssertEqual(PageGeometry(doc: d, isPDFPage: false).exportCells(doc: d).map(\.number), [1, 4])
    }

    func testEmptyTextIsLeftOut() {
        var d = doc()
        d.raw["blocks"] = .array([.object(["id": "a", "x": 100, "y": 100, "w": 300, "html": "<p> </p>"]),
                                  .object(["id": "b", "x": 900, "y": 100, "w": 300, "html": "<p>Hi</p>"])])
        XCTAssertEqual(PageGeometry(doc: d, isPDFPage: false).exportCells(doc: d).map(\.number), [4])
    }

    func testAPDFPagePrintsAllItsPagesAtTheirOwnSize() {
        var d = doc()
        d.raw["pdfs"] = .array([Library.pdfEntry(fileId: "f1", name: "L", x: 40, y: 110, w: 794, pages: [[612, 792], [842, 595]])])
        let cells = PageGeometry(doc: d, isPDFPage: true).exportCells(doc: d)
        XCTAssertEqual(cells.map(\.number), [1, 2])
        XCTAssertEqual(cells[1].pointWidth, 842); XCTAssertEqual(cells[1].pointHeight, 595)
        XCTAssertTrue(cells.allSatisfy(\.isPDFPage))
    }

    func testColoursOnWhitePaper() {
        let white = Paper.printColor(0.95, 0.95, 0.95)
        XCTAssertEqual(white.0, 29 / 255, accuracy: 0.001)
        let red = Paper.printColor(0.9, 0.33, 0.29)
        XCTAssertEqual(red.0, 0.9, accuracy: 0.001, "strong colours stay")
        let pale = Paper.printColor(1, 0.9, 0.95)
        XCTAssertLessThan(pale.0, 0.6, "very light colours get darker")
        let yellow = Paper.printColor(1, 0.88, 0.3)
        XCTAssertEqual(yellow.1, 0.88, accuracy: 0.001, "a yellow highlighter stays yellow")
    }
}
