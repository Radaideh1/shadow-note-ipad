import UIKit
import UIKit.UIGestureRecognizerSubclass
import PencilKit
import ShadowCore

/// One place the pen passed, in page units.
struct PenPoint {
    var x: CGFloat, y: CGFloat
    /// seconds since the stroke began
    var t: TimeInterval
    /// how thick the line is here, in page units
    var width: CGFloat
}

/// Writing with a pen. PencilKit's own pen writes almost the same thickness whatever size it is given (measured: a
/// size of 1.5 and of 12 differ by half a point), so the app takes the pen's points itself, shows the line at its
/// true thickness while you write, and hands the finished stroke to PencilKit.
/// It never takes the touch away from the other gestures (the wheel, taps).
final class PenRecognizer: UIGestureRecognizer {
    /// how thick, in page units, at a normal hand's pressure
    var width: CGFloat = 2
    var zoom: () -> CGFloat = { 1 }
    var onBegin: (() -> Void)?
    /// the points so far, and where the pen will probably be a moment later (only for showing)
    var onMove: (([PenPoint], [PenPoint]) -> Void)?
    var onEnd: (([PenPoint]) -> Void)?
    var onCancel: (() -> Void)?

    private var pts: [PenPoint] = []
    private var tracked: UITouch?
    private var start: TimeInterval = 0
    private var pressure: CGFloat = 0.5

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        cancelsTouchesInView = false
    }

    convenience init() { self.init(target: nil, action: nil) }

    /// A gentle feel of pressure: between about 0.75 and 1.35 of the pen's thickness, so the six sizes stay apart.
    private func thickness(_ t: UITouch) -> CGFloat {
        guard t.type == .pencil, t.maximumPossibleForce > 0 else { return width }
        let p = min(max(0.5 + 0.22 * (t.force - 0.8), 0.31), 0.77)
        pressure += (p - pressure) * 0.3
        return CGFloat(InkConvert.pressureWidth(Double(width), Double(pressure)))
    }

    private func point(_ t: UITouch) -> PenPoint {
        let z = max(zoom(), 0.01)
        let l = t.preciseLocation(in: view)
        return PenPoint(x: l.x / z, y: l.y / z, t: t.timestamp - start, width: thickness(t))
    }

    private func add(_ t: UITouch, last: Bool = false) {
        let p = point(t)
        guard let q = pts.last else { pts.append(p); return }
        // points on top of each other add nothing; a pen held still still counts (hold to straighten)
        if last || hypot(p.x - q.x, p.y - q.y) * zoom() > 0.7 || p.t - q.t > 0.08 { pts.append(p) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // a second finger means scrolling or zooming; the hand resting beside the pencil means nothing
        if let now = tracked {
            if now.type != .pencil { cancel() }
            return
        }
        guard let t = touches.first, !somethingIsOpen else { return }
        if t.type != .pencil, (event.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 1) > 1 { return }
        tracked = t
        start = t.timestamp
        pressure = 0.5
        pts = []
        onBegin?()
        add(t)
        onMove?(pts, [])
    }

    /// A window over the page (pen sizes, page colour, an alert): the tap that closes it must not leave a dot.
    private var somethingIsOpen: Bool {
        guard let w = view?.window else { return true }
        if w.rootViewController?.presentedViewController != nil { return true }
        return w.subviews.contains { v in v.subviews.contains { String(describing: type(of: $0)).contains("Popover") } }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = tracked, touches.contains(t) else { return }
        for c in event.coalescedTouches(for: t) ?? [t] { add(c) }
        let felt = pressure
        let soon = (event.predictedTouches(for: t) ?? []).map(point)
        pressure = felt
        onMove?(pts, soon)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = tracked, touches.contains(t) else { return }
        add(t, last: true)
        // the pen presses less as it lifts: the end keeps the thickness it had
        if pts.count > 1 { pts[pts.count - 1].width = pts[pts.count - 2].width }
        let done = pts
        tracked = nil
        pts = []
        onEnd?(done)
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = tracked, touches.contains(t) else { return }
        cancel()
        state = .failed
    }

    /// Give up the line being written (the wheel opened, another tool was taken).
    func cancel() {
        guard tracked != nil else { return }
        tracked = nil
        pts = []
        onCancel?()
    }

    override func reset() { cancel() }
    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
}

/// The line while it is being written: short pieces, so only the newest one is drawn again as the pen moves.
final class LiveInkLayer: CALayer {
    private static let piece = 24
    private var pieces: [CAShapeLayer] = []
    private var tail = CAShapeLayer()
    private var colour = UIColor.black.cgColor

    convenience init(color: UIColor, screenScale: CGFloat) {
        self.init()
        colour = color.cgColor
        contentsScale = screenScale
        zPosition = 50
        tail = shape()
    }

    private func shape() -> CAShapeLayer {
        let l = CAShapeLayer()
        l.fillColor = colour
        l.contentsScale = contentsScale
        l.actions = ["path": NSNull(), "position": NSNull(), "bounds": NSNull()]
        addSublayer(l)
        return l
    }

    func show(_ pts: [PenPoint], soon: [PenPoint], zoom z: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let n = pts.count
        let needed = (max(n - 2, 0)) / Self.piece + 1
        let from = max(0, pieces.count - 1)
        while pieces.count < needed { pieces.append(shape()) }
        // pieces before the one that was last have not changed
        for k in min(from, needed - 1)..<needed {
            let a = k * Self.piece, b = min(n - 1, a + Self.piece)
            pieces[k].path = Self.outline(Array(pts[a...max(a, b)]), zoom: z)
        }
        tail.path = soon.isEmpty || pts.isEmpty ? nil : Self.outline([pts[n - 1]] + soon, zoom: z)
        CATransaction.commit()
    }

    /// Round dots joined by straight sides, all drawn the same way round so they fill as one shape.
    static func outline(_ pts: [PenPoint], zoom z: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for (i, p) in pts.enumerated() {
            let r = max(p.width * z / 2, 0.2), c = CGPoint(x: p.x * z, y: p.y * z)
            path.move(to: CGPoint(x: c.x + r, y: c.y))
            path.addArc(center: c, radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
            path.closeSubpath()
            guard i > 0 else { continue }
            let q = pts[i - 1]
            let s = max(q.width * z / 2, 0.2), d = CGPoint(x: q.x * z, y: q.y * z)
            let len = hypot(c.x - d.x, c.y - d.y)
            guard len > 0.01 else { continue }
            let nx = -(c.y - d.y) / len, ny = (c.x - d.x) / len
            // going along one side and back along the other: the same turn as the circles
            path.move(to: CGPoint(x: d.x - nx * s, y: d.y - ny * s))
            path.addLine(to: CGPoint(x: c.x - nx * r, y: c.y - ny * r))
            path.addLine(to: CGPoint(x: c.x + nx * r, y: c.y + ny * r))
            path.addLine(to: CGPoint(x: d.x + nx * s, y: d.y + ny * s))
            path.closeSubpath()
        }
        return path
    }
}

extension PageCanvasHost {
    func penBegan() {
        beganWriting()
        guard let s = setup else { return }
        let l = LiveInkLayer(color: color(s.pen.color), screenScale: window?.screen.scale ?? 2)
        canvas.layer.addSublayer(l)
        liveInk = l
    }

    func penMoved(_ pts: [PenPoint], soon: [PenPoint]) { liveInk?.show(pts, soon: soon, zoom: canvas.zoomScale) }

    func penCancelled() {
        liveInk?.removeFromSuperlayer()
        liveInk = nil
    }

    func penEnded(_ pts: [PenPoint]) {
        let live = liveInk
        liveInk = nil
        guard let s = setup, let first = pts.first, !reading else { live?.removeFromSuperlayer(); return }
        live?.show(pts, soon: [], zoom: canvas.zoomScale)
        var list = pts
        // a dot: a second point beside the first, so it can be seen
        if list.count == 1 { list.append(PenPoint(x: first.x + 0.05, y: first.y, t: first.t + 0.01, width: first.width)) }
        let path = PKStrokePath(controlPoints: list.map { p in
            let w = InkConvert.pointSize(p.width)
            return PKStrokePoint(location: CGPoint(x: p.x, y: p.y), timeOffset: p.t, size: CGSize(width: w, height: w),
                                 opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }, creationDate: Date())
        let stroke = PKStroke(ink: PKInk(.pen, color: color(s.pen.color)), path: path, transform: .identity, mask: nil)
        let before = canvas.drawing
        lastStrokeAt = Date()
        Perf.measure("ink: stroke added") {
            if afterNewStroke(stroke, before: before) {
                live?.removeFromSuperlayer()
            } else {
                replaceDrawing(before.appending(PKDrawing(strokes: [stroke])), undoTo: before, name: "Writing")
                // PencilKit draws the new stroke a moment later; until then the live line stays
                if let live {
                    fadingInk.append(live)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                        live.removeFromSuperlayer()
                        self?.fadingInk.removeAll { $0 === live }
                    }
                }
            }
        }
        Perf.note("ink: size \(s.pen.width) drew x100", ms: Double(medianWidth(stroke)) * 100)
    }

    /// Live lines are placed for one zoom: when it changes they go (PencilKit has the strokes).
    func dropFadingInk() {
        fadingInk.forEach { $0.removeFromSuperlayer() }
        fadingInk = []
    }
}
