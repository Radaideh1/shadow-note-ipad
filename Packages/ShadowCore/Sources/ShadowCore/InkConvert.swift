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
    }

    static func fingerprint(_ s: PKStroke) -> Fingerprint {
        let p = s.path
        func r(_ v: CGFloat) -> Int { Int((v * 10).rounded()) }
        guard let f = p.first, let l = p.last else {
            return Fingerprint(marker: false, count: 0, ax: 0, ay: 0, bx: 0, by: 0, width: 0, masked: false)
        }
        let a = f.location.applying(s.transform), b = l.location.applying(s.transform)
        return Fingerprint(marker: s.ink.inkType == .marker, count: p.count, ax: r(a.x), ay: r(a.y), bx: r(b.x), by: r(b.y),
                           width: r(f.size.width), masked: s.mask != nil)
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
            let w = CGFloat(even ? s.width : pressureWidth(s.width, pr))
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

    /// One PencilKit stroke as saved strokes (several if part of it was erased).
    public static func webStrokes(_ pk: PKStroke, auto: InkColor) -> [Stroke] {
        let isHL = pk.ink.inkType == .marker
        let colorName = same(pk.ink.color, auto) ? "auto" : hex(pk.ink.color)
        var runs: [[(CGPoint, CGFloat)]] = [[]]
        for p in pk.path.interpolatedPoints(by: .distance(2)) {
            var visible = true
            if let m = pk.mask { visible = m.contains(p.location) }
            if visible {
                runs[runs.count - 1].append((p.location.applying(pk.transform), p.size.width))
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
