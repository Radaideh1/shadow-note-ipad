import UIKit

/// The highlighter layer: every highlighter stroke drawn solid and then made see-through once, so where
/// highlights overlap they do not get darker.
///
/// It used to be one shape layer per stroke inside a see-through group layer. Core Animation drew that group
/// off-screen again on every zoom and scroll frame (and once more for each stroke cut by the eraser), which
/// made busy pages lag and the iPad warm. Now the strokes are drawn into tiles in the background, once per
/// detail level; while zooming the tiles are only stretched.
///
/// When the highlights change, a new set of tiles is drawn out of sight and swapped in when it is ready, so
/// the old highlights never blink.
final class HighlightLayerView: UIView {
    struct Mark {
        let path: CGPath
        let color: CGColor
        let width: CGFloat
        /// the part left after the point eraser (nil = all of it)
        let mask: CGPath?
        /// where it draws, line width included
        let box: CGRect
    }

    /// how see-through the highlights are
    static let alpha: CGFloat = 0.34

    private var current: HighlightTiles?
    private var incoming: HighlightTiles?
    private var swapWork: DispatchWorkItem?
    private var fallbackWork: DispatchWorkItem?
    private var marks: [Mark] = []

    /// the highlighter stroke being drawn right now
    private let preview: CAShapeLayer = {
        let l = CAShapeLayer()
        l.fillColor = nil
        l.lineCap = .round
        l.lineJoin = .round
        l.actions = ["path": NSNull(), "strokeColor": NSNull(), "lineWidth": NSNull(), "hidden": NSNull(), "position": NSNull(), "bounds": NSNull()]
        return l
    }()
    /// the preview is cleared when the new tiles (which include the finished stroke) are on screen
    private var clearPreviewOnSwap = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
        layer.addSublayer(preview)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        preview.frame = bounds
        // the board changed size (paper direction): draw again for the new size
        // (or it had no size yet when the highlights came)
        let drawn = current ?? incoming
        if let c = drawn, c.frame.size != bounds.size { set(quietly: true, marks) }
        else if drawn == nil, !marks.isEmpty { set(quietly: true, marks) }
    }

    func set(quietly: Bool = false, _ new: [Mark]) {
        marks = new
        cancelSwap()
        incoming?.removeFromSuperview(); incoming = nil
        guard !new.isEmpty, bounds.width > 0 else {
            current?.removeFromSuperview(); current = nil
            if !quietly { clearPreview() }
            return
        }
        let t = HighlightTiles(frame: bounds, marks: new) { [weak self] id in self?.tileDrawn(id) }
        if quietly || (current == nil && preview.path == nil) {
            // nothing on screen that could blink: show it straight away
            current?.removeFromSuperview()
            insertSubview(t, at: 0)
            current = t
            return
        }
        // drawn almost invisible above the old tiles, then swapped in
        t.layer.opacity = 0.01
        if let c = current { insertSubview(t, aboveSubview: c) } else { insertSubview(t, at: 0) }
        incoming = t
        clearPreviewOnSwap = true
        let fb = DispatchWorkItem { [weak self] in self?.swap() }
        fallbackWork = fb
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: fb)
    }

    /// A tile of the new set was drawn: swap once no more come for a moment.
    private func tileDrawn(_ id: ObjectIdentifier) {
        guard let t = incoming, ObjectIdentifier(t) == id else { return }
        swapWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.swap() }
        swapWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: w)
    }

    private func swap() {
        cancelSwap()
        guard let t = incoming else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        t.layer.opacity = 1
        current?.removeFromSuperview()
        current = t
        incoming = nil
        if clearPreviewOnSwap { clearPreviewOnSwap = false; preview.path = nil }
        CATransaction.commit()
    }

    private func cancelSwap() {
        swapWork?.cancel(); swapWork = nil
        fallbackWork?.cancel(); fallbackWork = nil
    }

    /// The stroke being drawn (nil hides it, unless new tiles are on their way with it).
    func showPreview(_ path: CGPath?, color: UIColor, width: CGFloat) {
        if path == nil, incoming != nil { return } // cleared by the swap
        if path != nil { clearPreviewOnSwap = false }
        preview.path = path
        preview.strokeColor = color.withAlphaComponent(Self.alpha).cgColor
        preview.lineWidth = width
    }

    /// Hide the preview now, whatever is on its way.
    func clearPreview() {
        clearPreviewOnSwap = false
        preview.path = nil
    }
}

/// One set of highlighter tiles (never changed once made).
final class HighlightTiles: UIView {
    final class Tiles: CATiledLayer {
        override class func fadeDuration() -> CFTimeInterval { 0 }
    }

    override class var layerClass: AnyClass { Tiles.self }

    private let marks: [HighlightLayerView.Mark]
    private let onDrawn: (ObjectIdentifier) -> Void

    init(frame: CGRect, marks: [HighlightLayerView.Mark], onDrawn: @escaping (ObjectIdentifier) -> Void) {
        self.marks = marks
        self.onDrawn = onDrawn
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        if let t = layer as? Tiles {
            t.tileSize = CGSize(width: 512, height: 512)
            t.levelsOfDetail = 8
            t.levelsOfDetailBias = 2
            t.contentsScale = UIScreen.main.scale
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ rect: CGRect) {
        defer { let cb = onDrawn, me = ObjectIdentifier(self); DispatchQueue.main.async { cb(me) } }
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let hits = marks.filter { $0.box.intersects(rect) }
        guard !hits.isEmpty else { return }
        ctx.setAlpha(HighlightLayerView.alpha)
        ctx.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for m in hits {
            ctx.saveGState()
            if let mask = m.mask { ctx.addPath(mask); ctx.clip() }
            ctx.addPath(m.path)
            ctx.setStrokeColor(m.color)
            ctx.setLineWidth(m.width)
            ctx.strokePath()
            ctx.restoreGState()
        }
        ctx.endTransparencyLayer()
    }
}
