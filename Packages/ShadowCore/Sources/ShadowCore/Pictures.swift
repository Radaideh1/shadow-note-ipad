import Foundation

/// A picture or template on a page (`images` in a doc), and how it moves, grows and turns — the same rules as the web app.
public struct PictureBox: Equatable, Sendable {
    public var x: Double, y: Double, w: Double, h: Double
    /// degrees, clockwise
    public var r: Double

    public init(x: Double, y: Double, w: Double, h: Double, r: Double = 0) { self.x = x; self.y = y; self.w = w; self.h = h; self.r = r }

    public init(_ o: JSON) {
        self.init(x: o["x"]?.double ?? 0, y: o["y"]?.double ?? 0, w: max(10, o["w"]?.double ?? 10), h: max(10, o["h"]?.double ?? 10), r: o["r"]?.double ?? 0)
    }

    public var cx: Double { x + w / 2 }
    public var cy: Double { y + h / 2 }

    /// Put this box into a picture's JSON (everything else kept).
    public func apply(to o: JSON) -> JSON {
        var m = o.object ?? [:]
        m["x"] = .number(x); m["y"] = .number(y); m["w"] = .number(w); m["h"] = .number(h); m["r"] = .number(r)
        return .object(m)
    }

    static func rot(_ x: Double, _ y: Double, _ deg: Double) -> (Double, Double) {
        let t = deg * .pi / 180
        return (x * cos(t) - y * sin(t), x * sin(t) + y * cos(t))
    }

    /// Is this point (page units) on the picture (turned pictures too)?
    public func contains(_ px: Double, _ py: Double, slop: Double = 0) -> Bool {
        let (lx, ly) = Self.rot(px - cx, py - cy, -r)
        return abs(lx) <= w / 2 + slop && abs(ly) <= h / 2 + slop
    }

    /// The corners in order: top-left, top-right, bottom-right, bottom-left (page units, turned).
    public var corners: [(Double, Double)] {
        let signs: [(Double, Double)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        return signs.map { s -> (Double, Double) in
            let (ox, oy) = Self.rot(s.0 * w / 2, s.1 * h / 2, r)
            return (cx + ox, cy + oy)
        }
    }

    /// Where the turning handle sits: above the middle of the top edge.
    public func rotateHandle(distance: Double) -> (Double, Double) {
        let (ox, oy) = Self.rot(0, -h / 2 - distance, r)
        return (cx + ox, cy + oy)
    }

    public func moved(dx: Double, dy: Double) -> PictureBox {
        var b = self; b.x = (x + dx).rounded(); b.y = (y + dy).rounded(); return b
    }

    /// Dragging a corner (0 tl, 1 tr, 2 br, 3 bl) from p0 to p: grows about the opposite corner, keeping its shape.
    public func resized(corner: Int, from p0: (Double, Double), to p: (Double, Double)) -> PictureBox {
        let sx: Double = corner == 0 || corner == 3 ? 1 : -1, sy: Double = corner <= 1 ? 1 : -1
        let (ox, oy) = Self.rot(sx * w / 2, sy * h / 2, r)
        let O = (cx + ox, cy + oy)
        var k = hypot(p.0 - O.0, p.1 - O.1) / max(hypot(p0.0 - O.0, p0.1 - O.1), 1)
        k = max(k, 30 / min(w, h))
        var b = self
        b.w = (w * k).rounded(); b.h = (h * k).rounded()
        b.x = (O.0 + (cx - O.0) * k - b.w / 2).rounded()
        b.y = (O.1 + (cy - O.1) * k - b.h / 2).rounded()
        return b
    }

    /// Turning by the handle from p0 to p, snapping to 15° steps when close.
    public func rotated(from p0: (Double, Double), to p: (Double, Double)) -> PictureBox {
        var a = r + (atan2(p.1 - cy, p.0 - cx) - atan2(p0.1 - cy, p0.0 - cx)) * 180 / .pi
        let sn = (a / 15).rounded() * 15
        if abs(a - sn) < 4 { a = sn }
        var b = self; b.r = (a * 10).rounded() / 10
        return b
    }

    /// Two fingers: `scale` and `turn` (degrees) since they touched, the middle between them moved by dx, dy.
    public func pinched(scale: Double, turn: Double, dx: Double, dy: Double) -> PictureBox {
        let k = max(scale, 30 / min(w, h))
        var a = r + turn
        let sn = (a / 15).rounded() * 15
        if abs(a - sn) < 3 { a = sn }
        var b = self
        b.w = (w * k).rounded(); b.h = (h * k).rounded()
        b.x = (cx + dx - b.w / 2).rounded(); b.y = (cy + dy - b.h / 2).rounded()
        b.r = (a * 10).rounded() / 10
        return b
    }

    /// The rotate-left / rotate-right / straighten buttons.
    public func turned(by deg: Double) -> PictureBox { var b = self; b.r = (r + deg).truncatingRemainder(dividingBy: 360); return b }
}
