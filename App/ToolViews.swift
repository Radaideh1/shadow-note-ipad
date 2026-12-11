import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - hold still

/// Notices the pen (or finger) resting still for a moment. Until then it only watches, so ink starts at once;
/// when it fires it takes the touch over, which cancels the stroke that had begun.
final class HoldStillRecognizer: UIGestureRecognizer {
    var duration: TimeInterval = 0.45
    var allowedMovement: CGFloat = 5
    private var start: CGPoint = .zero
    private var timer: Timer?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .possible, let t = touches.first, (event.allTouches?.count ?? 1) == 1 else {
            if state == .possible { state = .failed }
            return
        }
        start = t.location(in: view?.window)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            guard let self, self.state == .possible else { return }
            self.state = .began
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = touches.first else { return }
        if state == .possible {
            let p = t.location(in: view?.window)
            if hypot(p.x - start.x, p.y - start.y) > allowedMovement { stop(); state = .failed }
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        stop()
        state = (state == .began || state == .changed) ? .ended : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        stop()
        state = (state == .began || state == .changed) ? .cancelled : .failed
    }

    override func reset() {
        stop()
        super.reset()
    }

    private func stop() { timer?.invalidate(); timer = nil }

    // never makes other gestures wait for it
    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}

// MARK: - ruler

/// A short ruler like the web app's: move it with one finger, turn it with two.
/// The pen passes through it (lines that start by its edge snap straight along it).
final class RulerView: UIView {
    static let length: CGFloat = 520
    static let thickness: CGFloat = 76

    private(set) var angle: CGFloat = 0
    private var placed = false
    private let label = UILabel()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.length, height: Self.thickness))
        backgroundColor = .clear
        isOpaque = false
        // touches go to the page; the page's own gestures move and turn the ruler (so the pen writes along it)
        isUserInteractionEnabled = false
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        label.textColor = UIColor(white: 0.95, alpha: 1)
        label.textAlignment = .center
        label.frame = CGRect(x: Self.length / 2 - 40, y: Self.thickness / 2 - 10, width: 80, height: 20)
        addSubview(label)
        updateLabel()
        isAccessibilityElement = true
        accessibilityIdentifier = "ruler"
        accessibilityLabel = "Ruler"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Is this point (in `view`) on the ruler?
    func contains(_ p: CGPoint, in view: UIView) -> Bool {
        !isHidden && bounds.insetBy(dx: -6, dy: -6).contains(convert(p, from: view))
    }

    func move(by t: CGPoint) {
        center = CGPoint(x: center.x + t.x, y: center.y + t.y)
    }

    /// The round handle at the right end: drag it with one finger to turn the ruler around its middle.
    private var handleCenter: CGPoint { CGPoint(x: bounds.width - 30, y: bounds.height / 2) }

    func isOnHandle(_ p: CGPoint, in view: UIView) -> Bool {
        guard !isHidden else { return false }
        let q = convert(p, from: view)
        return hypot(q.x - handleCenter.x, q.y - handleCenter.y) < 30
    }

    /// Point the ruler at `p` (the finger on the handle), turning around the ruler's middle.
    func aim(at p: CGPoint, in view: UIView, ended: Bool) {
        let c = view.convert(center, from: superview)
        var a = atan2(p.y - c.y, p.x - c.x)
        // gentle pull to 0°, 45°, 90°…
        let deg = a * 180 / .pi, near = (deg / 45).rounded() * 45
        if abs(deg - near) < (ended ? 3 : 1.5) { a = near * .pi / 180 }
        angle = a
        transform = CGAffineTransform(rotationAngle: angle)
        updateLabel()
    }

    func turn(by r: CGFloat, ended: Bool) {
        angle += r
        if ended {
            // gentle pull to 0°, 45°, 90°…
            let deg = angle * 180 / .pi
            let near = (deg / 45).rounded() * 45
            if abs(deg - near) < 3 { angle = near * .pi / 180 }
        }
        transform = CGAffineTransform(rotationAngle: angle)
        updateLabel()
    }

    /// The first time: across the middle of the screen. Afterwards: never lost off the screen.
    func keepInside(_ area: CGRect) {
        guard area.width > 10 else { return }
        if !placed {
            placed = true
            center = CGPoint(x: area.midX, y: area.midY)
        }
        center = CGPoint(x: min(max(center.x, area.minX + 40), area.maxX - 40),
                         y: min(max(center.y, area.minY + 40), area.maxY - 40))
    }

    /// Its two long edges, in the given view's coordinates.
    func edges(in view: UIView) -> [(CGPoint, CGPoint)] {
        let w = bounds.width, h = bounds.height
        return [(CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0)), (CGPoint(x: 0, y: h), CGPoint(x: w, y: h))].map {
            (convert($0.0, to: view), convert($0.1, to: view))
        }
    }

    private func updateLabel() {
        var deg = Int((angle * 180 / .pi).rounded()) % 360
        if deg < 0 { deg += 360 }
        label.text = "\(deg)°"
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let body = bounds.insetBy(dx: 0.5, dy: 0.5)
        let shape = UIBezierPath(roundedRect: body, cornerRadius: 10)
        UIColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 0.82).setFill()
        shape.fill()
        UIColor(Theme.accent).withAlphaComponent(0.9).setStroke()
        shape.lineWidth = 1
        shape.stroke()
        // millimetre ticks along both edges (96 px per inch: about 3.78 px per mm)
        let mm: CGFloat = 96 / 25.4
        ctx.setStrokeColor(UIColor(white: 0.92, alpha: 0.85).cgColor)
        var i = 0
        var x: CGFloat = 12
        while x < bounds.width - 10 {
            let len: CGFloat = i % 10 == 0 ? 16 : (i % 5 == 0 ? 11 : 6)
            ctx.setLineWidth(i % 10 == 0 ? 1.2 : 0.7)
            ctx.move(to: CGPoint(x: x, y: 1)); ctx.addLine(to: CGPoint(x: x, y: 1 + len))
            ctx.move(to: CGPoint(x: x, y: bounds.height - 1)); ctx.addLine(to: CGPoint(x: x, y: bounds.height - 1 - len))
            ctx.strokePath()
            if i % 10 == 0, i > 0 {
                let s = "\(i / 10)" as NSString
                s.draw(at: CGPoint(x: x - 4, y: 19), withAttributes: [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor(white: 0.8, alpha: 1)])
            }
            i += 1
            x += mm
        }
        // the turning handle
        let hc = handleCenter
        let ring = UIBezierPath(ovalIn: CGRect(x: hc.x - 17, y: hc.y - 17, width: 34, height: 34))
        UIColor(Theme.accent).setFill()
        ring.fill()
        if let sym = UIImage(systemName: "arrow.triangle.2.circlepath", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .bold))?
            .withTintColor(UIColor(Theme.onAccent), renderingMode: .alwaysOriginal) {
            sym.draw(in: CGRect(x: hc.x - sym.size.width / 2, y: hc.y - sym.size.height / 2, width: sym.size.width, height: sym.size.height))
        }
    }
}

// MARK: - live highlighter

/// Watches the pen while a highlighter stroke is drawn and reports its points, so the app can show it at once
/// in the highlight layer. It never takes the touch, so PencilKit draws the stroke as usual.
final class InkPreviewRecognizer: UIGestureRecognizer {
    /// points in the view's coordinates, and whether the stroke has ended
    var onPoints: (([CGPoint], Bool) -> Void)?
    private var pts: [CGPoint] = []

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        cancelsTouchesInView = false
    }

    convenience init() { self.init(target: nil, action: nil) }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = touches.first, (event.allTouches?.count ?? 1) == 1 else { finish(); return }
        pts = [t.location(in: view)]
        onPoints?(pts, false)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = touches.first, !pts.isEmpty else { return }
        for c in event.coalescedTouches(for: t) ?? [t] { pts.append(c.location(in: view)) }
        onPoints?(pts, false)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { finish() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { finish() }

    private func finish() {
        if !pts.isEmpty { onPoints?(pts, true) }
        pts = []
        if state == .possible { state = .failed }
    }

    override func reset() { pts = [] }
    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}

// MARK: - tool wheel

/// The circle that opens where you hold the pen still: your first 6 pens, the eraser and the lasso.
/// Slide to one and lift, or tap one; tapping outside closes it.
final class ToolWheel: UIView {
    struct Item {
        var tool: PenTool
        var label: String
        var color: UIColor?
        var highlighter: Bool
        var symbol: String?
    }

    var onPick: ((PenTool?) -> Void)?
    private let items: [Item]
    private let middle: CGPoint
    private var buttons: [UIButton] = []
    private var hovered: Int?
    private let radius: CGFloat = ToolWheel.ringRadius
    private let size: CGFloat = ToolWheel.buttonSize
    static let ringRadius: CGFloat = 86
    static let buttonSize: CGFloat = 50

    init(frame: CGRect, center c: CGPoint, items: [Item], current: PenTool) {
        self.items = items
        // keep the whole wheel on the screen
        let m = Self.ringRadius + Self.buttonSize / 2 + 8
        middle = CGPoint(x: min(max(c.x, m), max(m, frame.width - m)), y: min(max(c.y, m), max(m, frame.height - m)))
        super.init(frame: frame)
        backgroundColor = UIColor.black.withAlphaComponent(0.12)
        isAccessibilityElement = false
        accessibilityIdentifier = "toolWheel"

        let disc = UIView(frame: CGRect(x: middle.x - radius - size / 2 - 6, y: middle.y - radius - size / 2 - 6,
                                        width: (radius + size / 2 + 6) * 2, height: (radius + size / 2 + 6) * 2))
        disc.backgroundColor = UIColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 0.94)
        disc.layer.cornerRadius = disc.bounds.width / 2
        disc.layer.borderColor = UIColor(white: 1, alpha: 0.08).cgColor
        disc.layer.borderWidth = 1
        disc.isUserInteractionEnabled = false
        disc.isAccessibilityElement = false
        addSubview(disc)

        for (i, item) in items.enumerated() {
            let a = -CGFloat.pi / 2 + CGFloat(i) * 2 * .pi / CGFloat(items.count)
            let b = UIButton(type: .custom)
            b.frame = CGRect(x: middle.x + radius * cos(a) - size / 2, y: middle.y + radius * sin(a) - size / 2, width: size, height: size)
            b.layer.cornerRadius = size / 2
            b.backgroundColor = UIColor(white: 1, alpha: item.tool == current ? 0.16 : 0.05)
            b.layer.borderWidth = item.tool == current ? 2 : 0
            b.layer.borderColor = UIColor(Theme.accent).cgColor
            let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .medium)
            if let s = item.symbol {
                b.setImage(UIImage(systemName: s, withConfiguration: cfg), for: .normal)
                b.tintColor = UIColor(white: 0.92, alpha: 1)
            } else {
                // the pen picture in its colour, standing in the circle
                if let pic = UIImage(named: item.highlighter ? ShadowIcon.highlighter.rawValue : ShadowIcon.pen.rawValue) {
                    let shown = pic.multiplied(by: item.color ?? .white)
                    let iv = UIImageView(image: shown)
                    iv.contentMode = .scaleAspectFit
                    iv.isUserInteractionEnabled = false
                    iv.frame = b.bounds.insetBy(dx: 15, dy: 5)
                    b.addSubview(iv)
                    b.clipsToBounds = true
                } else {
                    b.setImage(UIImage(systemName: item.highlighter ? "highlighter" : "pencil.tip", withConfiguration: cfg), for: .normal)
                    b.tintColor = item.color ?? .white
                }
            }
            b.accessibilityLabel = item.label
            b.accessibilityIdentifier = "wheel." + item.label
            b.tag = i
            b.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
            addSubview(b)
            buttons.append(b)
        }
        alpha = 0
        UIView.animate(withDuration: 0.12) { self.alpha = 1 }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func index(at p: CGPoint) -> Int? {
        let d = hypot(p.x - middle.x, p.y - middle.y)
        guard d > 28, d < radius + size else { return nil }
        let a = atan2(p.y - middle.y, p.x - middle.x) + .pi / 2
        let step = 2 * CGFloat.pi / CGFloat(items.count)
        var i = Int(((a / step).rounded()))
        i = ((i % items.count) + items.count) % items.count
        return i
    }

    /// While the pen is still down after opening: light up the one under it.
    func track(_ p: CGPoint) {
        let i = index(at: p)
        guard i != hovered else { return }
        if let h = hovered { buttons[h].transform = .identity }
        hovered = i
        if let i { UIView.animate(withDuration: 0.08) { self.buttons[i].transform = CGAffineTransform(scaleX: 1.18, y: 1.18) } }
    }

    /// The pen lifted: pick what it slid to; lifting where it opened leaves the wheel open for a tap.
    func release(at p: CGPoint) {
        if let i = index(at: p) { onPick?(items[i].tool) }
        else if let h = hovered { buttons[h].transform = .identity; hovered = nil }
    }

    @objc private func tapped(_ b: UIButton) { onPick?(items[b.tag].tool) }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        // a tap outside the buttons closes it
        if let t = touches.first, hypot(t.location(in: self).x - middle.x, t.location(in: self).y - middle.y) > radius + size / 2 + 6 {
            onPick?(nil)
        }
    }
}
