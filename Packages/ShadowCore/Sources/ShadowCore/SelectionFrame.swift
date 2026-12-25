import Foundation
import CoreGraphics

/// The frame around selected ink and how it moves, grows and turns. Page units, no rounding, so a drag follows
/// the finger exactly. `transform(from:)` is what happened to the ink since an earlier frame.
public struct SelectionFrame: Equatable, Sendable {
    public var cx: Double, cy: Double
    /// size at scale 1
    public let w: Double, h: Double
    public private(set) var scale = 1.0
    /// degrees, clockwise
    public private(set) var r = 0.0

    public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
        cx = (minX + maxX) / 2; cy = (minY + maxY) / 2
        w = max(maxX - minX, 1); h = max(maxY - minY, 1)
    }

    public func transform(from a: SelectionFrame) -> CGAffineTransform {
        CGAffineTransform(translationX: -a.cx, y: -a.cy)
            .concatenating(CGAffineTransform(rotationAngle: (r - a.r) * .pi / 180))
            .concatenating(CGAffineTransform(scaleX: scale / a.scale, y: scale / a.scale))
            .concatenating(CGAffineTransform(translationX: cx, y: cy))
    }

    private func place(_ x: Double, _ y: Double) -> (Double, Double) {
        let (ox, oy) = PictureBox.rot(x * scale, y * scale, r)
        return (cx + ox, cy + oy)
    }

    /// top-left, top-right, bottom-right, bottom-left, with some room around the ink
    public func corners(room: Double = 0) -> [(Double, Double)] {
        let x = w / 2 + room / scale, y = h / 2 + room / scale
        return [place(-x, -y), place(x, -y), place(x, y), place(-x, y)]
    }

    public func rotateHandle(distance: Double) -> (Double, Double) { place(0, -h / 2 - distance / scale) }

    public func moved(dx: Double, dy: Double) -> SelectionFrame { var b = self; b.cx += dx; b.cy += dy; return b }

    private func scaled(_ k: Double) -> SelectionFrame {
        var b = self
        // never so small that it cannot be touched, never endless
        let side = max(w, h) * scale
        b.scale = scale * min(max(k, min(1, 8 / side)), max(1, 6000 / side))
        return b
    }

    /// Dragging a corner: grows about the opposite corner and keeps its shape.
    public func resized(corner: Int, from p0: (Double, Double), to p: (Double, Double)) -> SelectionFrame {
        let o = corners()[(corner + 2) % 4]
        let k = hypot(p.0 - o.0, p.1 - o.1) / max(hypot(p0.0 - o.0, p0.1 - o.1), 1)
        var b = scaled(k)
        let real = b.scale / scale
        b.cx = o.0 + (cx - o.0) * real
        b.cy = o.1 + (cy - o.1) * real
        return b
    }

    /// Turning by the handle; pulls gently to 15° steps.
    public func rotated(from p0: (Double, Double), to p: (Double, Double)) -> SelectionFrame {
        turned(to: r + (atan2(p.1 - cy, p.0 - cx) - atan2(p0.1 - cy, p0.0 - cx)) * 180 / .pi, pull: 3)
    }

    public func pinched(scale k: Double, turn: Double, dx: Double, dy: Double) -> SelectionFrame {
        scaled(k).turned(to: r + turn, pull: 3).moved(dx: dx, dy: dy)
    }

    public func turned(by deg: Double) -> SelectionFrame { turned(to: r + deg, pull: 0) }

    private func turned(to a: Double, pull: Double) -> SelectionFrame {
        let near = (a / 15).rounded() * 15
        var b = self
        b.r = abs(a - near) < pull ? near : a
        return b
    }
}
