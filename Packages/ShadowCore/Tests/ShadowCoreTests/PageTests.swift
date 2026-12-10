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

    func testANewPencilStrokeIsSaved() {
        var pts: [PKStrokePoint] = []
        for i in 0..<20 {
            pts.append(PKStrokePoint(location: CGPoint(x: 100 + Double(i) * 5, y: 300), timeOffset: Double(i) * 0.01,
                                     size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2))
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
