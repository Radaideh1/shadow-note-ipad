#if canImport(PencilKit)
import Foundation
import CoreGraphics
import PencilKit
#if canImport(UIKit)
import UIKit
public typealias InkColor = UIColor
#else
import AppKit
public typealias InkColor = NSColor
#endif

/// Turns Shadow Note strokes into PencilKit strokes and back.
///
/// Strokes you do not touch come back exactly as they were (same id, same points, same extra fields):
/// each PencilKit stroke made from a saved stroke is remembered by a fingerprint, and only strokes that
/// are new or changed are converted.
public enum InkConvert {
    /// The web app's width for a pressure (0…1): `w × clamp(0.35 + 1.3·p, 0.35, 1.65)`.
    public static func pressureWidth(_ w: Double, _ pressure: Double) -> Double {
        w * min(max(0.35 + 1.3 * pressure, 0.35), 1.65)
    }

    /// PencilKit's pen does not draw a point as wide as its size: 3 is drawn 2 wide, 12 is drawn 20 wide, and 2 or less
    /// cannot be seen at all (measured: `testPensAreDrawnAsThickAsSaved`). These two go from the width you see to the
    /// size PencilKit needs, and back. Highlighters are drawn by the app, at their size.
    public static func pointSize(_ width: CGFloat, marker: Bool = false) -> CGFloat { marker ? width : max(width, 0) / 2 + 2 }
    public static func visibleWidth(_ size: CGFloat, marker: Bool = false) -> CGFloat { marker ? size : max(size * 2 - 4, 0.1) }

    public static func color(hex: String) -> InkColor? {
        guard let (r, g, b) = Paper.rgb(hex) else { return nil }
        return InkColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1)
    }

    /// 0…1 sRGB components.
    public static func components(_ c: InkColor) -> (Double, Double, Double)? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        #if canImport(UIKit)
        guard c.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        #else
        guard let s = c.usingColorSpace(.sRGB) else { return nil }
        s.getRed(&r, green: &g, blue: &b, alpha: &a)
        #endif
        let f = { (v: CGFloat) in min(max(Double(v), 0), 1) }
        return (f(r), f(g), f(b))
    }

    public static func hex(_ c: InkColor) -> String {
        guard let (r, g, b) = components(c) else { return "#000000" }
        func two(_ v: Double) -> String {
            let s = String(Int((v * 255).rounded()), radix: 16)
            return s.count == 1 ? "0" + s : s
        }
        return "#" + two(r) + two(g) + two(b)
    }

    static func same(_ a: InkColor, _ b: InkColor) -> Bool {
        guard let x = components(a), let y = components(b) else { return false }
        return abs(x.0 - y.0) < 0.02 && abs(x.1 - y.1) < 0.02 && abs(x.2 - y.2) < 0.02
    }

    /// Stays the same while a stroke is untouched (moving or erasing part of it changes it).
    /// A small value, not text: it is taken for every stroke on the page at every save.
    public struct Fingerprint: Hashable, Sendable {
        let marker: Bool
        let count: Int
        let ax: Int, ay: Int, bx: Int, by: Int
        let width: Int
        let masked: Bool
        /// red, green and blue in one number: a stroke given another colour is a changed stroke
        let color: Int
    }

    static func packed(_ c: InkColor) -> Int {
        guard let (r, g, b) = components(c) else { return -1 }
        return Int((r * 255).rounded()) << 16 | Int((g * 255).rounded()) << 8 | Int((b * 255).rounded())
    }

    static func fingerprint(_ s: PKStroke) -> Fingerprint {
        let p = s.path
        func r(_ v: CGFloat) -> Int { Int((v * 10).rounded()) }
        guard let f = p.first, let l = p.last else {
            return Fingerprint(marker: false, count: 0, ax: 0, ay: 0, bx: 0, by: 0, width: 0, masked: false, color: 0)
        }
        let a = f.location.applying(s.transform), b = l.location.applying(s.transform)
        return Fingerprint(marker: s.ink.inkType == .marker, count: p.count, ax: r(a.x), ay: r(a.y), bx: r(b.x), by: r(b.y),
                           width: r(f.size.width), masked: s.mask != nil, color: packed(s.ink.color))
    }

    /// One saved stroke as a PencilKit stroke.
    /// Highlighters are kept in PencilKit almost invisible (so erasing, lasso and undo work on them) and drawn
    /// by the app as one even layer under the writing; the colour's red, green and blue are what is saved.
    public static let hiddenHighlightAlpha: CGFloat = 0.01

    public static func pkStroke(_ s: Stroke, auto: InkColor) -> PKStroke? {
        let n = s.points.count / 3
        guard n >= 1 else { return nil }
        var inkColor: InkColor = s.color == "auto" ? auto : (InkConvert.color(hex: s.color) ?? auto)
        if s.tool == .hl { inkColor = inkColor.withAlphaComponent(hiddenHighlightAlpha) }
        let type: PKInk.InkType = s.tool == .hl ? .marker : .pen
        let even = s.tool == .hl || s.noPressure || s.straight
        var pts: [PKStrokePoint] = []
        pts.reserveCapacity(max(n, 2))
        for i in 0..<n {
            let pr = s.points[i * 3 + 2]
            let w = pointSize(CGFloat(even ? s.width : pressureWidth(s.width, pr)), marker: s.tool == .hl)
            pts.append(PKStrokePoint(location: CGPoint(x: s.points[i * 3], y: s.points[i * 3 + 1]),
                                     timeOffset: TimeInterval(i) * 0.008,
                                     size: CGSize(width: w, height: w),
                                     opacity: 1, force: CGFloat(pr), azimuth: 0, altitude: .pi / 2))
        }
        if pts.count == 1, let p = pts.first {
            // a single tap: give it a second point so it shows as a dot
            pts.append(PKStrokePoint(location: CGPoint(x: p.location.x + 0.05, y: p.location.y), timeOffset: 0.008,
                                     size: p.size, opacity: 1, force: p.force, azimuth: 0, altitude: .pi / 2))
        }
        let path = PKStrokePath(controlPoints: pts, creationDate: Date(timeIntervalSince1970: 0))
        return PKStroke(ink: PKInk(type, color: inkColor), path: path, transform: .identity, mask: nil)
    }

    /// fingerprint → for each PencilKit stroke with that fingerprint, the saved strokes it stands for
    public typealias Originals = [Fingerprint: [[Stroke]]]

    public struct Loaded {
        public let drawing: PKDrawing
        public let originals: Originals
    }

    public struct Saved {
        public let strokes: [Stroke]
        /// use this for the next save, so strokes saved now keep their ids
        public let originals: Originals
    }

    /// A page's strokes as a PencilKit drawing (highlighters first, so pens sit on top as on the web).
    public static func drawing(from strokes: [Stroke], auto: InkColor) -> Loaded {
        var out: [PKStroke] = []
        var sources: [Stroke] = []
        out.reserveCapacity(strokes.count)
        let ordered = strokes.filter { $0.tool == .hl } + strokes.filter { $0.tool != .hl }
        for s in ordered {
            guard let pk = pkStroke(s, auto: auto) else { continue }
            out.append(pk)
            sources.append(s)
        }
        let drawing = PKDrawing(strokes: out)
        // fingerprints are taken from the drawing itself, exactly as PencilKit will hand the strokes back
        var originals: Originals = [:]
        for (pk, s) in zip(drawing.strokes, sources) { originals[fingerprint(pk), default: []].append([s]) }
        return Loaded(drawing: drawing, originals: originals)
    }

    /// The drawing as saved strokes: untouched ones exactly as they were, the rest converted.
    public static func strokes(from drawing: PKDrawing, originals: Originals, auto: InkColor) -> Saved {
        var pool = originals
        var out: [Stroke] = []
        var next: Originals = [:]
        // each read of `drawing.strokes` builds the whole list again: read it once
        let all = drawing.strokes
        out.reserveCapacity(all.count)
        next.reserveCapacity(all.count)
        for pk in all {
            let fp = fingerprint(pk)
            let group: [Stroke]
            if var list = pool[fp], !list.isEmpty {
                group = list.removeFirst()
                pool[fp] = list
            } else {
                group = webStrokes(pk, auto: auto)
            }
            out.append(contentsOf: group)
            next[fp, default: []].append(group)
        }
        return Saved(strokes: out, originals: next)
    }

    // MARK: changing selected ink

    private static func rebuilt(_ s: PKStroke, ink: PKInk, by t: CGAffineTransform, widths k: CGFloat) -> PKStroke {
        let marker = ink.inkType == .marker
        let pts = s.path.map { p in
            let w = pointSize(visibleWidth(p.size.width, marker: marker) * k, marker: marker)
            return PKStrokePoint(location: p.location.applying(t), timeOffset: p.timeOffset,
                          size: CGSize(width: w, height: w),
                          opacity: p.opacity, force: p.force, azimuth: p.azimuth, altitude: p.altitude)
        }
        let path = PKStrokePath(controlPoints: pts, creationDate: s.path.creationDate)
        guard let old = s.mask else { return PKStroke(ink: ink, path: path, transform: .identity, mask: nil) }
        // the part the eraser left moves with the stroke
        #if canImport(UIKit)
        let mask = UIBezierPath(cgPath: old.cgPath)
        mask.apply(t)
        #else
        let mask = old.copy() as! NSBezierPath
        mask.transform(using: AffineTransform(m11: t.a, m12: t.b, m21: t.c, m22: t.d, tX: t.tx, tY: t.ty))
        #endif
        return PKStroke(ink: ink, path: path, transform: .identity, mask: mask)
    }

    /// The stroke moved, turned or made bigger (its thickness grows with it).
    public static func moved(_ s: PKStroke, by t: CGAffineTransform) -> PKStroke {
        let k = sqrt(abs(t.a * t.d - t.b * t.c))
        let own = s.transform
        return rebuilt(s, ink: s.ink, by: own.concatenating(t), widths: k * sqrt(abs(own.a * own.d - own.b * own.c)))
    }

    /// The stroke in another colour, or with another thickness (its own thick and thin parts stay).
    public static func restyled(_ s: PKStroke, color: InkColor?, width: CGFloat?) -> PKStroke {
        var ink = s.ink
        if let color { ink = PKInk(ink.inkType, color: ink.inkType == .marker ? color.withAlphaComponent(hiddenHighlightAlpha) : color) }
        let now = medianWidth(s)
        let t = s.transform
        let k = sqrt(abs(t.a * t.d - t.b * t.c))
        return rebuilt(s, ink: ink, by: t, widths: width.map { $0 / max(now, 0.01) } ?? k)
    }

    /// How thick the stroke looks (the middle one of its points).
    public static func medianWidth(_ s: PKStroke) -> CGFloat {
        let w = s.path.map(\.size.width).sorted()
        return w.isEmpty ? 3 : visibleWidth(w[w.count / 2], marker: s.ink.inkType == .marker)
    }

    /// One PencilKit stroke as saved strokes (several if part of it was erased).
    public static func webStrokes(_ pk: PKStroke, auto: InkColor) -> [Stroke] {
        let isHL = pk.ink.inkType == .marker
        let colorName = same(pk.ink.color, auto) ? "auto" : hex(pk.ink.color)
        var runs: [[(CGPoint, CGFloat)]] = [[]]
        for p in pk.path.interpolatedPoints(by: .distance(2)) {
            var visible = true
            if let m = pk.mask { visible = m.contains(p.location) }
            if visible {
                runs[runs.count - 1].append((p.location.applying(pk.transform), visibleWidth(p.size.width, marker: isHL)))
            } else if !(runs.last?.isEmpty ?? true) {
                runs.append([])
            }
        }
        var out: [Stroke] = []
        for run in runs where !run.isEmpty {
            let sizes = run.map { Double($0.1) }.sorted()
            let w = max(0.3, min(60, sizes[sizes.count / 2]))
            var pts: [Double] = []
            pts.reserveCapacity(run.count * 3)
            for (loc, size) in run {
                let pr = isHL ? 0.5 : min(max((Double(size) / w - 0.35) / 1.3, 0), 1)
                pts.append(round2(Double(loc.x))); pts.append(round2(Double(loc.y))); pts.append(round2(pr))
            }
            if pts.count == 3 { pts += [pts[0] + 0.05, pts[1], pts[2]] }
            out.append(Stroke(tool: isHL ? .hl : .pen, color: colorName, width: round2(w), points: pts))
        }
        return out
    }

    static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
}
#endif
