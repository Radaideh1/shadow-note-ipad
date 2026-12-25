import Foundation

/// Geometry for the pen tools: shapes, holding still to straighten, scribbling to erase, snapping to the ruler.
/// Everything is in page units and works on plain points, so it is tested without PencilKit.
public enum InkShapes {
    public struct P: Equatable, Sendable {
        public var x: Double, y: Double
        /// seconds since the stroke began (0 when unknown)
        public var t: Double
        public init(_ x: Double, _ y: Double, _ t: Double = 0) { self.x = x; self.y = y; self.t = t }
    }

    public enum Shape: String, CaseIterable, Sendable { case line, arrow, rectangle, ellipse }

    public static func length(_ pts: [P]) -> Double {
        guard pts.count > 1 else { return 0 }
        var l = 0.0
        for i in 1..<pts.count { l += hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y) }
        return l
    }

    public static func bounds(_ pts: [P]) -> (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        var a = Double.infinity, b = Double.infinity, c = -Double.infinity, d = -Double.infinity
        for p in pts { a = min(a, p.x); b = min(b, p.y); c = max(c, p.x); d = max(d, p.y) }
        return (a, b, c, d)
    }

    // MARK: shapes

    /// The lines that make a shape dragged from `a` to `b` (each inner array is one stroke).
    public static func shape(_ s: Shape, from a: P, to b: P, width: Double = 3) -> [[P]] {
        switch s {
        case .line:
            return [[a, b]]
        case .arrow:
            let len = hypot(b.x - a.x, b.y - a.y)
            guard len > 0.5 else { return [[a, b]] }
            let head = min(max(len * 0.22, 10 + width * 2), 34)
            let ang = atan2(b.y - a.y, b.x - a.x)
            let spread = 0.5 // about 28°
            let l = P(b.x - head * cos(ang - spread), b.y - head * sin(ang - spread))
            let r = P(b.x - head * cos(ang + spread), b.y - head * sin(ang + spread))
            return [[a, b], [l, b], [r, b]]
        case .rectangle:
            let x0 = min(a.x, b.x), x1 = max(a.x, b.x), y0 = min(a.y, b.y), y1 = max(a.y, b.y)
            let tl = P(x0, y0), tr = P(x1, y0), br = P(x1, y1), bl = P(x0, y1)
            return [[tl, tr], [tr, br], [br, bl], [bl, tl]]
        case .ellipse:
            let cx = (a.x + b.x) / 2, cy = (a.y + b.y) / 2, rx = abs(b.x - a.x) / 2, ry = abs(b.y - a.y) / 2
            let n = 72
            return [(0...n).map { i in
                let t = Double(i) / Double(n) * 2 * .pi
                return P(cx + rx * cos(t), cy + ry * sin(t))
            }]
        }
    }

    // MARK: hold at the end to straighten

    /// True when the pen stayed still at the end of a stroke long enough (the web app's hold-to-straighten).
    public static func heldStillAtEnd(_ pts: [P], hold: Double = 0.45, radius: Double = 4, minLength: Double = 28) -> Bool {
        guard let last = pts.last, pts.count >= 3, last.t >= hold + 0.1 else { return false }
        guard length(pts) >= minLength else { return false }
        let tail = pts.filter { $0.t >= last.t - hold }
        guard tail.count >= 2, let first = tail.first, last.t - first.t >= hold * 0.8 else { return false }
        return tail.allSatisfy { hypot($0.x - last.x, $0.y - last.y) <= radius }
    }

    /// Where the pen really stopped (ignores the shaky part while holding).
    public static func straight(_ pts: [P]) -> [P] {
        guard let a = pts.first, let b = pts.last else { return pts }
        return [a, b]
    }

    // MARK: scribble to erase

    /// A quick back-and-forth scribble (at least 4 turns along its long side).
    public static func isScribble(_ pts: [P]) -> Bool {
        guard pts.count >= 8 else { return false }
        let b = bounds(pts)
        let w = b.maxX - b.minX, h = b.maxY - b.minY
        let span = max(w, h)
        guard span >= 18, length(pts) >= 2.6 * span else { return false }
        let alongX = w >= h
        var turns = 0, dir = 0, travelled = 0.0
        for i in 1..<pts.count {
            let d = alongX ? pts[i].x - pts[i - 1].x : pts[i].y - pts[i - 1].y
            if abs(d) < 0.3 { continue }
            let s = d > 0 ? 1 : -1
            if dir == 0 { dir = s; travelled = abs(d); continue }
            if s == dir { travelled += abs(d) } else if travelled >= 5 { turns += 1; dir = s; travelled = abs(d) } else { travelled += abs(d) }
        }
        return turns >= 4
    }

    /// Indexes of the strokes a scribble covers: those with at least 40 % of their points under it.
    public static func covered(by scribble: [P], strokes: [[P]]) -> [Int] {
        let b = bounds(scribble)
        let x0 = b.minX - 4, x1 = b.maxX + 4, y0 = b.minY - 4, y1 = b.maxY + 4
        var out: [Int] = []
        for (i, s) in strokes.enumerated() where !s.isEmpty {
            let inside = s.filter { $0.x >= x0 && $0.x <= x1 && $0.y >= y0 && $0.y <= y1 }.count
            if Double(inside) >= 0.4 * Double(s.count) { out.append(i) }
        }
        return out
    }

    // MARK: lasso

    /// Is this point inside the loop (closed by itself from its end to its start)?
    public static func contains(_ loop: [P], _ x: Double, _ y: Double) -> Bool {
        var inside = false
        var j = loop.count - 1
        for i in loop.indices {
            let a = loop[i], b = loop[j]
            if (a.y > y) != (b.y > y), x < (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// Indexes of the strokes a lasso loop takes: at least half of the stroke is inside it.
    public static func lassoed(by loop: [P], strokes: [[P]]) -> [Int] {
        guard loop.count >= 3 else { return [] }
        let b = bounds(loop)
        var out: [Int] = []
        for (i, s) in strokes.enumerated() where !s.isEmpty {
            // measured along the stroke, so a long straight line of two points counts right too
            var inside = 0, all = 0
            func look(_ x: Double, _ y: Double) {
                all += 1
                if x >= b.minX, x <= b.maxX, y >= b.minY, y <= b.maxY, contains(loop, x, y) { inside += 1 }
            }
            look(s[0].x, s[0].y)
            for k in 1..<max(s.count, 1) {
                let a = s[k - 1], c = s[k]
                let n = max(1, min(200, Int(hypot(c.x - a.x, c.y - a.y) / 6)))
                for q in 1...n { let t = Double(q) / Double(n); look(a.x + (c.x - a.x) * t, a.y + (c.y - a.y) * t) }
            }
            if inside * 2 >= all { out.append(i) }
        }
        return out
    }

    /// The stroke closest to a tap, if it is within reach (the top one when several are as close).
    public static func nearest(_ x: Double, _ y: Double, strokes: [[P]], reach: Double) -> Int? {
        var best: (Int, Double)?
        for (i, s) in strokes.enumerated() {
            guard let first = s.first else { continue }
            var d = hypot(first.x - x, first.y - y)
            for k in 1..<max(s.count, 1) {
                let a = s[k - 1], b = s[k]
                let dx = b.x - a.x, dy = b.y - a.y
                let t = max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / max(dx * dx + dy * dy, 1e-9)))
                d = min(d, hypot(x - a.x - t * dx, y - a.y - t * dy))
            }
            if d <= reach, d <= (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }

    // MARK: ruler

    /// If a stroke starts close to the ruler's edge (the line through `e0`–`e1`), the straight line it should become,
    /// moved off the edge by `offset` on the side where the stroke started.
    public static func snap(_ pts: [P], edge e0: P, _ e1: P, reach: Double, offset: Double) -> [P]? {
        guard let a = pts.first, let z = pts.last else { return nil }
        let dx = e1.x - e0.x, dy = e1.y - e0.y
        let len = hypot(dx, dy)
        guard len > 1 else { return nil }
        let ux = dx / len, uy = dy / len
        // signed distance of a point from the edge
        func side(_ p: P) -> Double { (p.x - e0.x) * -uy + (p.y - e0.y) * ux }
        let d = side(a)
        guard abs(d) <= reach else { return nil }
        // only along the ruler, not far past its ends
        func along(_ p: P) -> Double { (p.x - e0.x) * ux + (p.y - e0.y) * uy }
        let s0 = along(a), s1 = along(z)
        guard s0 > -reach, s0 < len + reach else { return nil }
        let off = d >= 0 ? offset : -offset
        func at(_ s: Double) -> P { P(e0.x + ux * s - uy * off, e0.y + uy * s + ux * off) }
        return [at(s0), at(s1)]
    }
}
