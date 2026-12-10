import XCTest
@testable import ShadowCore

final class InkShapesTests: XCTestCase {
    typealias P = InkShapes.P

    func testShapes() {
        let a = P(100, 100), b = P(300, 200)
        XCTAssertEqual(InkShapes.shape(.line, from: a, to: b), [[a, b]])
        let rect = InkShapes.shape(.rectangle, from: b, to: a)
        XCTAssertEqual(rect.count, 4)
        XCTAssertEqual(rect[0], [P(100, 100), P(300, 100)])
        XCTAssertEqual(rect[2], [P(300, 200), P(100, 200)])
        let arrow = InkShapes.shape(.arrow, from: a, to: b)
        XCTAssertEqual(arrow.count, 3)
        XCTAssertEqual(arrow[1].last, b)
        XCTAssertEqual(arrow[2].last, b)
        // the head points back towards the start
        XCTAssertLessThan(arrow[1][0].x, b.x)
        let ell = InkShapes.shape(.ellipse, from: a, to: b)[0]
        XCTAssertEqual(ell.first!.x, ell.last!.x, accuracy: 0.001)
        let bb = InkShapes.bounds(ell)
        XCTAssertEqual(bb.minX, 100, accuracy: 0.5); XCTAssertEqual(bb.maxX, 300, accuracy: 0.5)
        XCTAssertEqual(bb.minY, 100, accuracy: 0.5); XCTAssertEqual(bb.maxY, 200, accuracy: 0.5)
    }

    func testHoldingStillAtTheEndStraightens() {
        var pts: [P] = []
        for i in 0..<30 { pts.append(P(Double(i) * 6, sin(Double(i)) * 5, Double(i) * 0.01)) }
        let end = pts.last!
        XCTAssertFalse(InkShapes.heldStillAtEnd(pts), "a normal stroke is left alone")
        // then the pen rests for half a second, trembling a little
        for k in 1...30 { pts.append(P(end.x + (k % 2 == 0 ? 1 : -1), end.y + 0.5, end.t + Double(k) * 0.02)) }
        XCTAssertTrue(InkShapes.heldStillAtEnd(pts))
        XCTAssertEqual(InkShapes.straight(pts).count, 2)
        // a tiny tap is never straightened
        XCTAssertFalse(InkShapes.heldStillAtEnd([P(0, 0, 0), P(1, 1, 0.3), P(1, 1, 0.9)]))
    }

    func testScribbleIsRecognisedAndFindsWhatItCovers() {
        var scribble: [P] = []
        for i in 0..<12 { scribble.append(P(i % 2 == 0 ? 100 : 180, 300 + Double(i) * 2)) }
        XCTAssertTrue(InkShapes.isScribble(scribble))
        let word = (0..<10).map { P(110 + Double($0) * 6, 310) }
        let other = (0..<10).map { P(400 + Double($0) * 6, 310) }
        XCTAssertEqual(InkShapes.covered(by: scribble, strokes: [word, other]), [0])
        // a wavy line is not a scribble
        let wave = (0..<40).map { P(Double($0) * 8, 300 + sin(Double($0) / 2) * 10) }
        XCTAssertFalse(InkShapes.isScribble(wave))
        let straightish = (0..<20).map { P(Double($0) * 10, 50) }
        XCTAssertFalse(InkShapes.isScribble(straightish))
    }

    func testRulerSnapping() {
        // a horizontal ruler edge from (0,100) to (500,100)
        let e0 = P(0, 100), e1 = P(500, 100)
        let wobbly = [P(50, 92), P(120, 95), P(200, 90), P(260, 93)]
        let s = InkShapes.snap(wobbly, edge: e0, e1, reach: 20, offset: 2)
        XCTAssertNotNil(s)
        XCTAssertEqual(s![0].x, 50, accuracy: 0.001)
        XCTAssertEqual(s![1].x, 260, accuracy: 0.001)
        XCTAssertEqual(s![0].y, 98, accuracy: 0.001, "kept on the side where the pen was")
        XCTAssertEqual(s![1].y, 98, accuracy: 0.001)
        XCTAssertNil(InkShapes.snap([P(50, 40), P(200, 40)], edge: e0, e1, reach: 20, offset: 2), "too far from the ruler")
        // a ruler turned 90°
        let v = InkShapes.snap([P(105, 10), P(108, 200)], edge: P(100, 0), P(100, 400), reach: 20, offset: 0)
        XCTAssertEqual(v![0].x, 100, accuracy: 0.001)
        XCTAssertEqual(v![1].y, 200, accuracy: 0.001)
    }
}
