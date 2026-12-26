import UIKit
import SwiftUI
import ShadowCore

private extension UIColor {
    static var accentNow: UIColor { UIColor(Theme.accent) }
    static var paneNow: UIColor { UIColor(Theme.pane) }
    static var inkNow: UIColor { UIColor(Theme.ink) }
}

/// The frame around a chosen picture or template: drag inside to move it, a corner to make it bigger or smaller,
/// the round handle on top to turn it, two fingers to do both; buttons above it to turn, lock or delete it.
final class PictureSelectionView: UIView, UIGestureRecognizerDelegate {
    enum Action: Equatable {
        case rotateLeft, rotateRight, straighten, lock, unlock, delete, done, edit, open
        case cut, copy, paste, duplicate
        /// a colour (`#rrggbb` or `auto`), a thickness (its place in `PenSizes`)
        case color(String), size(Int)
        /// a picture becomes part of a text, or leaves it; where it stands on its line there
        case intoText, outOfText, align(String)
    }
    enum Drag: Equatable { case move, corner(Int), rotate }
    /// a picture and ink turn; a text box only moves and gets wider or narrower; a link pin only moves
    enum Kind { case picture, text, pin, ink, inText
        var turns: Bool { self == .picture || self == .ink }
    }
    /// the colours in the ink's colour menu (your pens' colours)
    var colours: (() -> [String])?

    var kind: Kind = .picture {
        didSet { if kind != oldValue { buildBar() } }
    }
    /// a tap inside the frame (a text box: type in it)
    var onTap: ((CGPoint) -> Void)?

    var onAction: ((Action) -> Void)?
    /// a one-finger (or pen) drag, in this view's coordinates: where it started, where it is now
    var onDrag: ((Drag, CGPoint, CGPoint, UIGestureRecognizer.State) -> Void)?
    /// two fingers: scale and turn (degrees) since they touched, and how far their middle moved
    var onPinch: ((CGFloat, CGFloat, CGPoint, UIGestureRecognizer.State) -> Void)?

    private let outline = CAShapeLayer()
    private let knobLine = CAShapeLayer()
    private var handleLayers: [CAShapeLayer] = []
    private let knob = CAShapeLayer()
    private let bar = UIStackView()
    private let barBack = UIView()
    private var corners: [CGPoint] = []
    private var knobPoint = CGPoint.zero
    private(set) var locked = false
    private var drag: Drag = .move
    private var dragStart = CGPoint.zero

    private lazy var pan: UIPanGestureRecognizer = {
        let g = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        g.maximumNumberOfTouches = 1
        g.delegate = self
        return g
    }()
    private lazy var pinch: UIPinchGestureRecognizer = {
        let g = UIPinchGestureRecognizer(target: self, action: #selector(twoFingers(_:)))
        g.delegate = self
        return g
    }()
    private lazy var turn: UIRotationGestureRecognizer = {
        let g = UIRotationGestureRecognizer(target: self, action: #selector(twoFingers(_:)))
        g.delegate = self
        return g
    }()
    private lazy var tap: UITapGestureRecognizer = {
        let g = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        g.delegate = self
        return g
    }()
    private var twoStarted = false
    private var twoMiddle = CGPoint.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        outline.fillColor = nil
        outline.lineWidth = 1.5
        outline.lineDashPattern = [6, 4]
        knobLine.lineWidth = 1.5
        knobLine.fillColor = nil
        layer.addSublayer(outline)
        layer.addSublayer(knobLine)
        for _ in 0..<4 {
            let h = CAShapeLayer()
            h.lineWidth = 2
            layer.addSublayer(h)
            handleLayers.append(h)
        }
        knob.lineWidth = 2
        layer.addSublayer(knob)
        for l in [outline, knobLine, knob] + handleLayers {
            l.actions = ["path": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull()]
        }

        barBack.layer.cornerRadius = 12
        barBack.layer.shadowColor = UIColor.black.cgColor
        barBack.layer.shadowOpacity = 0.35
        barBack.layer.shadowRadius = 10
        barBack.layer.shadowOffset = CGSize(width: 0, height: 4)
        addSubview(barBack)
        bar.axis = .horizontal
        bar.spacing = 2
        bar.alignment = .center
        barBack.addSubview(bar)

        addGestureRecognizer(pan)
        addGestureRecognizer(pinch)
        addGestureRecognizer(turn)
        addGestureRecognizer(tap)
        accessibilityIdentifier = "pictureSelection"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func button(_ symbol: String?, text: String? = nil, label: String, action: Action, danger: Bool = false) -> UIButton {
        var c = UIButton.Configuration.plain()
        if let symbol { c.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)) }
        if let text {
            c.title = text
            c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
                var o = a
                o.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
                return o
            }
        }
        c.baseForegroundColor = danger ? .systemRed : .inkNow
        c.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 9, bottom: 8, trailing: 9)
        let b = UIButton(configuration: c, primaryAction: UIAction { [weak self] _ in self?.onAction?(action) })
        b.accessibilityLabel = label
        b.widthAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        b.heightAnchor.constraint(equalToConstant: 40).isActive = true
        return b
    }

    private func buildBar() {
        bar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if kind == .ink { buildInkBar(); return }
        if kind == .inText {
            bar.addArrangedSubview(button("text.alignleft", label: "Left", action: .align("left")))
            bar.addArrangedSubview(button("text.aligncenter", label: "Middle", action: .align("center")))
            bar.addArrangedSubview(button("text.alignright", label: "Right", action: .align("right")))
            bar.addArrangedSubview(button(nil, text: "Out of the text", label: "Out of the text", action: .outOfText))
            bar.addArrangedSubview(button("scissors", label: "Cut", action: .cut))
            bar.addArrangedSubview(button("doc.on.doc", label: "Copy", action: .copy))
            bar.addArrangedSubview(button("trash", label: "Delete picture", action: .delete, danger: true))
            return
        }
        if kind != .picture {
            if kind == .pin { bar.addArrangedSubview(button("arrow.up.right", text: " Open", label: "Open link", action: .open)) }
            if locked {
                bar.addArrangedSubview(button("lock.open", text: " Unlock", label: "Unlock", action: .unlock))
            } else {
                if kind == .text { bar.addArrangedSubview(button("pencil", text: " Edit", label: "Edit text", action: .edit)) }
                bar.addArrangedSubview(button("scissors", label: "Cut", action: .cut))
                bar.addArrangedSubview(button("doc.on.doc", label: "Copy", action: .copy))
                bar.addArrangedSubview(button("lock", label: "Lock", action: .lock))
                bar.addArrangedSubview(button("trash", label: "Delete", action: .delete, danger: true))
            }
            bar.addArrangedSubview(button("checkmark", label: "Done", action: .done))
            return
        }
        if locked {
            bar.addArrangedSubview(button("lock.open", text: " Unlock", label: "Unlock picture", action: .unlock))
        } else {
            bar.addArrangedSubview(button("rotate.left", label: "Rotate left", action: .rotateLeft))
            bar.addArrangedSubview(button("rotate.right", label: "Rotate right", action: .rotateRight))
            bar.addArrangedSubview(button(nil, text: "0°", label: "Straighten", action: .straighten))
            bar.addArrangedSubview(button(nil, text: "Into the text", label: "Into the text", action: .intoText))
            bar.addArrangedSubview(button("scissors", label: "Cut", action: .cut))
            bar.addArrangedSubview(button("doc.on.doc", label: "Copy", action: .copy))
            bar.addArrangedSubview(button("lock", label: "Lock picture", action: .lock))
            bar.addArrangedSubview(button("trash", label: "Delete picture", action: .delete, danger: true))
        }
        bar.addArrangedSubview(button("checkmark", label: "Done with picture", action: .done))
    }

    private func buildInkBar() {
        bar.addArrangedSubview(button("scissors", label: "Cut", action: .cut))
        bar.addArrangedSubview(button("doc.on.doc", label: "Copy", action: .copy))
        bar.addArrangedSubview(button("doc.on.clipboard", label: "Paste", action: .paste))
        bar.addArrangedSubview(button("plus.square.on.square", label: "Duplicate", action: .duplicate))
        let colour = button("paintpalette", label: "Colour", action: .done)
        colour.showsMenuAsPrimaryAction = true
        colour.menu = UIMenu(title: "Colour", children: [UIDeferredMenuElement.uncached { [weak self] done in
            done((self?.colours?() ?? []).map { c in
                let dot = UIImage(systemName: "circle.fill")?.withTintColor(InkConvert.color(hex: c) ?? .label, renderingMode: .alwaysOriginal)
                return UIAction(title: ColourName.of(c), image: dot) { _ in self?.onAction?(.color(c)) }
            })
        }])
        bar.addArrangedSubview(colour)
        let size = button("lineweight", label: "Thickness", action: .done)
        size.showsMenuAsPrimaryAction = true
        size.menu = UIMenu(title: "Thickness", children: PenSizes.pen.indices.map { i in
            UIAction(title: "Size \(i + 1)", image: PenSizes.picture(i)) { [weak self] _ in self?.onAction?(.size(i)) }
        })
        bar.addArrangedSubview(size)
        bar.addArrangedSubview(button("rotate.left", label: "Rotate left", action: .rotateLeft))
        bar.addArrangedSubview(button("rotate.right", label: "Rotate right", action: .rotateRight))
        bar.addArrangedSubview(button("trash", label: "Delete", action: .delete, danger: true))
        bar.addArrangedSubview(button("checkmark", label: "Done", action: .done))
    }

    /// Put the frame on the picture: its corners (top-left, top-right, bottom-right, bottom-left) and the turn handle.
    func show(corners c: [CGPoint], knob k: CGPoint, locked l: Bool) {
        let colourChanged = outline.strokeColor != UIColor.accentNow.cgColor
        if l != locked || bar.arrangedSubviews.isEmpty || colourChanged { locked = l; buildBar() }
        corners = c
        knobPoint = k
        let acc = UIColor.accentNow.cgColor
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let p = UIBezierPath()
        p.move(to: c[0]); c.dropFirst().forEach { p.addLine(to: $0) }; p.close()
        outline.path = p.cgPath
        outline.strokeColor = acc
        let topMid = CGPoint(x: (c[0].x + c[1].x) / 2, y: (c[0].y + c[1].y) / 2)
        let lp = UIBezierPath(); lp.move(to: topMid); lp.addLine(to: k)
        knobLine.path = lp.cgPath
        knobLine.strokeColor = acc
        let turns = kind.turns
        knobLine.isHidden = l || !turns
        for (i, h) in handleLayers.enumerated() {
            h.path = UIBezierPath(ovalIn: CGRect(x: c[i].x - 7, y: c[i].y - 7, width: 14, height: 14)).cgPath
            h.fillColor = UIColor.white.cgColor
            h.strokeColor = acc
            h.isHidden = l || kind == .pin
        }
        knob.path = UIBezierPath(ovalIn: CGRect(x: k.x - 9, y: k.y - 9, width: 18, height: 18)).cgPath
        knob.fillColor = acc
        knob.strokeColor = UIColor.white.cgColor
        knob.isHidden = l || !turns
        CATransaction.commit()

        barBack.backgroundColor = .paneNow
        let size = bar.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let all = c + (l || !turns ? [] : [k])
        let minY = all.map(\.y).min() ?? 0, maxY = all.map(\.y).max() ?? 0
        let midX = (all.map(\.x).min()! + all.map(\.x).max()!) / 2
        var y = minY - size.height - 16
        if y < 8 { y = min(bounds.height - size.height - 8, maxY + 16) }
        let x = min(max(8, midX - size.width / 2 - 4), bounds.width - size.width - 16)
        barBack.frame = CGRect(x: x, y: y, width: size.width + 8, height: size.height)
        bar.frame = CGRect(x: 4, y: 0, width: size.width, height: size.height)
    }

    private func polygonContains(_ p: CGPoint, grow: CGFloat) -> Bool {
        guard corners.count == 4 else { return false }
        let path = UIBezierPath()
        path.move(to: corners[0]); corners.dropFirst().forEach { path.addLine(to: $0) }; path.close()
        if path.contains(p) { return true }
        // a little outside the edges counts too
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4]
            let dx = b.x - a.x, dy = b.y - a.y
            let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / max(dx * dx + dy * dy, 0.001)))
            if hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy)) < grow { return true }
        }
        return false
    }

    private func cornerAt(_ p: CGPoint) -> Int? {
        guard !locked, kind != .pin, corners.count == 4 else { return nil }
        let near = corners.enumerated().map { ($0.offset, hypot($0.element.x - p.x, $0.element.y - p.y)) }.min { $0.1 < $1.1 }
        // inside a small frame most of it moves the thing; only close to a corner it changes the size
        let short = min(hypot(corners[1].x - corners[0].x, corners[1].y - corners[0].y), hypot(corners[3].x - corners[0].x, corners[3].y - corners[0].y))
        let reach = polygonContains(p, grow: 0) ? min(26, max(8, short * 0.22)) : 26
        if let near, near.1 < reach { return near.0 }
        return nil
    }

    private func onKnob(_ p: CGPoint) -> Bool { !locked && kind.turns && hypot(knobPoint.x - p.x, knobPoint.y - p.y) < 26 }

    /// Touches on the frame, its handles and the buttons are ours; everywhere else they go to the page.
    override func point(inside p: CGPoint, with event: UIEvent?) -> Bool {
        if barBack.frame.contains(p) { return true }
        return polygonContains(p, grow: kind == .ink ? 18 : 12) || cornerAt(p) != nil || onKnob(p)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (g === pinch && other === turn) || (g === turn && other === pinch)
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        let p = g.location(in: self)
        if barBack.frame.contains(p) { return false }
        if g === tap { return onTap != nil && kind == .text && !locked }
        if locked { return false }
        if (g === pinch || g === turn) && !kind.turns { return false }
        return super.gestureRecognizerShouldBegin(g)
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) { onTap?(g.location(in: self)) }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let now = g.location(in: self)
        if g.state == .began {
            let t = g.translation(in: self)
            dragStart = CGPoint(x: now.x - t.x, y: now.y - t.y)
            if onKnob(dragStart) { drag = .rotate } else if let c = cornerAt(dragStart) { drag = .corner(c) } else {
                drag = .move
                // it starts to follow from where the finger is now, without a jump
                dragStart = now
            }
        }
        onDrag?(drag, dragStart, now, g.state)
    }

    @objc private func twoFingers(_ g: UIGestureRecognizer) {
        // one report for both two-finger gestures
        let both = [pinch.state, turn.state]
        let ended = both.allSatisfy { $0 == .ended || $0 == .cancelled || $0 == .failed || $0 == .possible }
        let mid = g.numberOfTouches >= 2 ? g.location(in: self) : twoMiddle
        if !twoStarted {
            guard !ended else { return }
            twoStarted = true
            twoMiddle = mid
            onPinch?(1, 0, .zero, .began)
            return
        }
        let move = CGPoint(x: mid.x - twoMiddle.x, y: mid.y - twoMiddle.y)
        if ended {
            twoStarted = false
            onPinch?(pinch.scale, turn.rotation * 180 / .pi, move, .ended)
        } else {
            onPinch?(pinch.scale, turn.rotation * 180 / .pi, move, .changed)
        }
    }
}

/// "New from the page": draw a box around writing to keep it as one of your templates.
final class TemplatePickView: UIView {
    var onBox: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private let box = CAShapeLayer()
    private let banner = UIView()
    private let label = UILabel()
    private var start: CGPoint?
    private var resetText: DispatchWorkItem?
    static let hint = "Draw a box around what you want to keep as a template"

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.black.withAlphaComponent(0.12)
        box.fillColor = UIColor.accentNow.withAlphaComponent(0.08).cgColor
        box.strokeColor = UIColor.accentNow.cgColor
        box.lineWidth = 1.5
        box.lineDashPattern = [6, 5]
        box.actions = ["path": NSNull()]
        layer.addSublayer(box)

        banner.backgroundColor = .paneNow
        banner.layer.cornerRadius = 14
        banner.layer.shadowColor = UIColor.black.cgColor
        banner.layer.shadowOpacity = 0.3
        banner.layer.shadowRadius = 10
        addSubview(banner)
        label.text = Self.hint
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textColor = .inkNow
        label.numberOfLines = 2
        banner.addSubview(label)
        var c = UIButton.Configuration.filled()
        c.title = "Cancel"
        c.baseBackgroundColor = UIColor.inkNow.withAlphaComponent(0.1)
        c.baseForegroundColor = .inkNow
        c.cornerStyle = .capsule
        let cancel = UIButton(configuration: c, primaryAction: UIAction { [weak self] _ in self?.onCancel?() })
        cancel.tag = 7
        banner.addSubview(cancel)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        accessibilityIdentifier = "templatePick"
        label.accessibilityIdentifier = "templatePickHint"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = min(bounds.width - 32, 560)
        banner.frame = CGRect(x: (bounds.width - w) / 2, y: 14, width: w, height: 58)
        let cancel = banner.viewWithTag(7)
        let cw: CGFloat = 96
        cancel?.frame = CGRect(x: w - cw - 10, y: 10, width: cw, height: 38)
        label.frame = CGRect(x: 16, y: 6, width: w - cw - 36, height: 46)
    }

    /// Say something for a moment (then the hint again).
    func flash(_ text: String) {
        label.text = text
        resetText?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.label.text = Self.hint }
        resetText = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: w)
    }

    @objc private func dragged(_ g: UIPanGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began:
            let t = g.translation(in: self)
            start = CGPoint(x: p.x - t.x, y: p.y - t.y)
            fallthrough
        case .changed:
            guard let s = start else { return }
            box.path = UIBezierPath(rect: rect(s, p)).cgPath
        case .ended:
            guard let s = start else { return }
            let r = rect(s, p)
            start = nil
            if r.width > 12 && r.height > 12 { onBox?(r) } else { box.path = nil }
        default:
            start = nil
            box.path = nil
        }
    }

    func clearBox() { box.path = nil }

    private func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
}
