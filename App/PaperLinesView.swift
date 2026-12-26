import UIKit
import ShadowCore

/// Rule lines and A4 guides on screen, drawn in tiles.
///
/// The board is 4764 × 3369 units: as one big (dashed) shape layer it was drawn again for the whole board
/// on every zoom and scroll frame, and the "A4 · n" numbers faded and moved each time a zoom ended. Tiles are
/// drawn once per detail level, in the background, only where you look; while zooming the old tiles are
/// stretched until sharper ones are ready, so nothing jumps.
final class PaperLinesView: UIView {
    /// What to draw: worked out once on the main thread, read by the tile threads.
    struct Spec {
        enum Kind { case none, lines, grid, dots }
        var kind: Kind = .none
        /// the board's size (the tile threads must not ask the view)
        var width: CGFloat = 0, height: CGFloat = 0
        var spacing: CGFloat = 32
        var ruleColor: CGColor = UIColor.clear.cgColor
        /// A4 guides: sheet edges, print margins and numbers
        var guides = false
        var columns = 0, rows = 0
        var cellWidth: CGFloat = 0, cellHeight: CGFloat = 0
        var numbers: [String] = [] // column by column
        var guideColor: UIColor = .clear
    }

    final class Tiles: CATiledLayer {
        /// tiles appear at once (the default cross-fade looks like flicker when zooming)
        override class func fadeDuration() -> CFTimeInterval { 0 }
    }

    override class var layerClass: AnyClass { Tiles.self }

    private let lock = NSLock()
    private var _spec = Spec()
    private var spec: Spec {
        lock.lock(); defer { lock.unlock() }
        return _spec
    }

    init(frame: CGRect, spec: Spec) {
        super.init(frame: frame)
        _spec = spec
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        let t = layer as! Tiles
        t.tileSize = CGSize(width: 512, height: 512)
        // detail levels from 4× (zoomed in) down to 1/32 (whole board on screen)
        t.levelsOfDetail = 8
        t.levelsOfDetailBias = 2
        t.contentsScale = UIScreen.main.scale
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let s = spec
        // half a line beyond the tile, so lines on a tile edge are drawn by both tiles
        let r = rect.insetBy(dx: -3, dy: -3)
        drawRules(s, in: r, ctx: ctx)
        if s.guides { drawGuides(s, in: r, ctx: ctx) }
    }

    private func drawRules(_ s: Spec, in r: CGRect, ctx: CGContext) {
        guard s.kind != .none, s.spacing > 0 else { return }
        let sp = s.spacing, W = s.width, H = s.height
        ctx.saveGState(); defer { ctx.restoreGState() }
        switch s.kind {
        case .dots:
            // like a 2.8-wide round dash of length 0 every `sp`, starting at 1.5
            ctx.setFillColor(s.ruleColor)
            let d: CGFloat = 2.8
            var y = first(1.5, sp, r.minY)
            while y <= min(r.maxY, H) {
                var x = first(1.5, sp, r.minX)
                while x <= min(r.maxX, W) {
                    ctx.addEllipse(in: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d))
                    x += sp
                }
                y += sp
            }
            ctx.fillPath()
        case .lines, .grid:
            ctx.setStrokeColor(s.ruleColor)
            ctx.setLineWidth(1)
            var y = first(sp - 0.5, sp, r.minY)
            while y < min(r.maxY, H) {
                ctx.move(to: CGPoint(x: max(r.minX, 0), y: y)); ctx.addLine(to: CGPoint(x: min(r.maxX, W), y: y))
                y += sp
            }
            if s.kind == .grid {
                var x = first(sp - 0.5, sp, r.minX)
                while x < min(r.maxX, W) {
                    ctx.move(to: CGPoint(x: x, y: max(r.minY, 0))); ctx.addLine(to: CGPoint(x: x, y: min(r.maxY, H)))
                    x += sp
                }
            }
            ctx.strokePath()
        case .none: break
        }
    }

    /// The first of `start + k·step` (k ≥ 0) that is at least `min`.
    private func first(_ start: CGFloat, _ step: CGFloat, _ min: CGFloat) -> CGFloat {
        guard min > start else { return start }
        return start + ((min - start) / step).rounded(.up) * step
    }

    private func drawGuides(_ s: Spec, in r: CGRect, ctx: CGContext) {
        let pw = s.cellWidth, ph = s.cellHeight
        guard pw > 0, ph > 0 else { return }
        let cells = CGMutablePath(), margins = CGMutablePath()
        var labels: [(String, CGRect)] = []
        for c in 0..<s.columns {
            for row in 0..<s.rows {
                let x = CGFloat(c) * pw, y = CGFloat(row) * ph
                // only the sheets this tile touches (each rectangle starts its dashes again, so the result is the same)
                guard CGRect(x: x, y: y, width: pw, height: ph).insetBy(dx: -2, dy: -2).intersects(r) else { continue }
                cells.addRect(CGRect(x: x + 0.5, y: y + 0.5, width: pw - 1, height: ph - 1))
                margins.addRect(CGRect(x: x + 96, y: y + 48, width: pw - 192, height: ph - 96))
                let i = c * s.rows + row
                if i < s.numbers.count {
                    let f = CGRect(x: x + pw - 14 - 120, y: y + ph - 28, width: 120, height: 16)
                    if f.intersects(r) { labels.append((s.numbers[i], f)) }
                }
            }
        }
        ctx.saveGState()
        ctx.addPath(cells)
        // light: a help to see where the sheets are, not part of the page
        ctx.setStrokeColor(s.guideColor.withAlphaComponent(0.3).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [9, 7])
        ctx.strokePath()
        ctx.addPath(margins)
        ctx.setStrokeColor(s.guideColor.withAlphaComponent(0.16).cgColor)
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [2, 6])
        ctx.strokePath()
        ctx.restoreGState()

        guard !labels.isEmpty else { return }
        let para = NSMutableParagraphStyle()
        para.alignment = .right
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: s.guideColor.withAlphaComponent(0.4),
            .paragraphStyle: para,
        ]
        for (text, f) in labels { (text as NSString).draw(in: f, withAttributes: attrs) }
    }

    /// The rules' colour: the exact one a page came with, while it is calm on this page colour; else the chosen one.
    static func ruleColor(_ paper: [String: JSON], page: UIColor) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        page.getRed(&r, green: &g, blue: &b, alpha: &a)
        if let c = Paper.ownLine(paper, page: (Double(r), Double(g), Double(b))) { return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1) }
        let c = Paper.ruleColor(paper["color"]?.string)
        return UIColor(red: CGFloat(c.0), green: CGFloat(c.1), blue: CGFloat(c.2), alpha: CGFloat(c.3))
    }

    /// The spec for a page (nil when there is nothing to draw).
    static func spec(doc: Doc, geometry g: PageGeometry, guideColor: UIColor) -> Spec? {
        var s = Spec()
        s.width = CGFloat(g.width); s.height = CGFloat(g.height)
        let rule = Paper.rule(doc.paper["rule"]?.string)
        switch rule.kind {
        case .none: s.kind = .none
        case .dots: s.kind = .dots
        case .grid: s.kind = .grid
        case .lines: s.kind = .lines
        }
        s.spacing = CGFloat(Paper.spacing(doc.paper))
        s.ruleColor = ruleColor(doc.paper, page: doc.paper["bg"]?.string.flatMap { InkConvert.color(hex: $0) } ?? PageTheme.paper).cgColor
        // a picture look has quiet lines in its own colour, unless you chose a line or page colour
        // (every new page is saved with "blue", so blue counts as not chosen)
        if let own = Skin.now?.rule, doc.paper["line"]?.string == nil, (doc.paper["color"]?.string ?? "blue") == "blue", doc.paper["bg"]?.string == nil {
            s.ruleColor = UIColor(rgb: own.0).withAlphaComponent(own.1).cgColor
        }
        if doc.paper["a4"]?.truthy == true {
            s.guides = true
            s.columns = g.columns; s.rows = g.rows
            s.cellWidth = CGFloat(g.cellWidth); s.cellHeight = CGFloat(g.cellHeight)
            for c in 0..<g.columns { for row in 0..<g.rows { s.numbers.append("A4 · \(g.cellNumber(column: c, row: row))") } }
            s.guideColor = guideColor
        }
        return s.kind == .none && !s.guides ? nil : s
    }
}
