import UIKit
import ShadowCore

// MARK: - what is under the ink

/// Rule lines, A4 guides, PDF pages, pictures and text, in page units; scaled with the canvas.
final class PaperView: UIView {
    private var labels: [UILabel] = []
    private var guideTexts: [CATextLayer] = []
    /// the PDF pages (pictures come and go as you scroll)
    let pdf = PDFPageLayers()

    /// How a page is drawn for printing. `under`: paper and rule lines; `over`: pictures and text (PDF pages
    /// and ink are drawn between and after them by the exporter).
    struct PrintStyle {
        enum Part { case under, over }
        var part: Part
        var white: Bool
        var rules: Bool
    }

    private var printStyle: PrintStyle?
    /// text is dark on light pages
    private var lightPage = false
    private var zoomScale: CGFloat = 1

    /// The page title and date at the top of the page (like the web app).
    struct Head: Equatable {
        var title: String
        var date: String
        /// shown on PDF pages too; moved in when the A4 guides are on
        var a4: Bool
    }
    var head: Head? { didSet { if head != oldValue { layoutHead() } } }
    private var headViews: [UIView] = []

    /// Where the title sits on the board (page units), and the part you tap to edit it.
    static func titleRect(a4: Bool) -> CGRect { a4 ? CGRect(x: 104, y: 56, width: 560, height: 44) : CGRect(x: 64, y: 22, width: 560, height: 44) }

    /// Highlighters: drawn solid into this layer, which is then made see-through once — so where highlights
    /// overlap they do not get darker, and the writing (text above, ink on top) stays clear.
    let highlights: CALayer = {
        let l = CALayer()
        l.opacity = 0.34
        l.allowsGroupOpacity = true
        l.actions = ["sublayers": NSNull(), "contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        return l
    }()
    private let highlightPreview: CAShapeLayer = {
        let l = CAShapeLayer()
        l.fillColor = nil
        l.lineCap = .round
        l.lineJoin = .round
        l.actions = ["path": NSNull(), "strokeColor": NSNull(), "lineWidth": NSNull(), "hidden": NSNull()]
        return l
    }()

    struct HighlightStroke {
        let path: CGPath
        let color: UIColor
        let width: CGFloat
        /// the part left after the point eraser (nil = all of it)
        let mask: CGPath?
    }

    func setHighlights(_ strokes: [HighlightStroke]) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        highlights.sublayers?.filter { $0 !== highlightPreview }.forEach { $0.removeFromSuperlayer() }
        for h in strokes {
            let l = CAShapeLayer()
            l.path = h.path
            l.fillColor = nil
            l.strokeColor = h.color.withAlphaComponent(1).cgColor
            l.lineWidth = h.width
            l.lineCap = .round
            l.lineJoin = .round
            if let m = h.mask { let ml = CAShapeLayer(); ml.path = m; l.mask = ml }
            if highlightPreview.superlayer === highlights { highlights.insertSublayer(l, below: highlightPreview) } else { highlights.addSublayer(l) }
        }
        CATransaction.commit()
    }

    /// The highlighter stroke you are drawing right now (nil hides it).
    func previewHighlight(_ path: CGPath?, color: UIColor, width: CGFloat) {
        if highlightPreview.superlayer !== highlights { highlights.addSublayer(highlightPreview) }
        highlightPreview.path = path
        highlightPreview.strokeColor = color.withAlphaComponent(1).cgColor
        highlightPreview.lineWidth = width
    }

    func build(doc: Doc, geometry g: PageGeometry, store: FileStore, print: PrintStyle? = nil) {
        printStyle = print
        subviews.forEach { $0.removeFromSuperview() }
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        labels.removeAll(); guideTexts.removeAll()

        bounds = CGRect(x: 0, y: 0, width: g.width, height: g.height)
        layer.position = .zero
        let paperColor: UIColor = doc.paper["bg"]?.string.flatMap { InkConvert.color(hex: $0) } ?? PageTheme.paper
        lightPage = paperColor.lightness > 0.5
        if let p = print {
            backgroundColor = p.part == .over ? .clear : (p.white ? .white : paperColor)
            if p.part == .under {
                if !g.isPDF && p.rules { addRules(doc: doc, geometry: g) }
            } else {
                addImages(doc)
                addText(doc)
            }
            return
        }
        backgroundColor = paperColor

        if !g.isPDF {
            addRules(doc: doc, geometry: g)
            if doc.paper["a4"]?.truthy == true { addGuides(g) }
        }
        addPDFPages(g, store: store)
        addImages(doc)
        highlights.frame = bounds
        layer.addSublayer(highlights)
        addText(doc)
        layoutHead()
    }

    private func layoutHead() {
        headViews.forEach { $0.removeFromSuperview() }
        headViews.removeAll()
        labels.removeAll { l in !subviews.contains(l) }
        guard let h = head, printStyle == nil else { return }
        let r = Self.titleRect(a4: h.a4)
        let ink: UIColor = lightPage ? UIColor(rgb: 0x1d1d1f) : UIColor(rgb: 0xeeeef0)
        let mute: UIColor = lightPage ? UIColor(rgb: 0x6e6e73) : UIColor(rgb: 0x8e8e94)
        let t = UILabel(frame: CGRect(x: r.minX, y: r.minY, width: r.width, height: 38))
        t.font = .systemFont(ofSize: 28, weight: .medium)
        t.text = h.title.isEmpty ? "Untitled page" : h.title
        t.textColor = h.title.isEmpty ? mute.withAlphaComponent(0.7) : ink
        t.textAlignment = .natural
        t.lineBreakMode = .byTruncatingTail
        let line = UIView(frame: CGRect(x: r.minX, y: r.minY + 44, width: r.width, height: 1.5))
        line.backgroundColor = lightPage ? UIColor.black.withAlphaComponent(0.14) : UIColor.white.withAlphaComponent(0.16)
        let d = UILabel(frame: CGRect(x: r.minX, y: r.minY + 52, width: r.width, height: 18))
        d.font = .systemFont(ofSize: 13)
        d.textColor = mute
        d.text = h.date
        for v in [t, line, d] { v.isUserInteractionEnabled = false; addSubview(v); headViews.append(v) }
        for l in [t, d] { labels.append(l); l.contentScaleFactor = min(max(zoomScale, 1), 4) * UIScreen.main.scale }
    }

    /// Re-render text sharply after zooming.
    func setZoom(_ z: CGFloat) {
        zoomScale = z
        let s = min(max(z, 1), 4) * UIScreen.main.scale
        for l in labels where l.contentScaleFactor != s { l.contentScaleFactor = s; l.setNeedsDisplay() }
        for t in guideTexts { t.contentsScale = s }
    }

    private func addRules(doc: Doc, geometry g: PageGeometry) {
        let rule = Paper.rule(doc.paper["rule"]?.string)
        guard rule.kind != .none else { return }
        let (r, gr, b, a) = Paper.ruleColor(doc.paper["color"]?.string)
        let col = UIColor(red: CGFloat(r), green: CGFloat(gr), blue: CGFloat(b), alpha: CGFloat(a)).cgColor
        let sp = CGFloat(rule.spacing), W = CGFloat(g.width), H = CGFloat(g.height)
        let path = CGMutablePath()
        let shape = CAShapeLayer()
        shape.fillColor = nil
        shape.strokeColor = col
        switch rule.kind {
        case .dots:
            var y: CGFloat = 1.5
            while y < H { path.move(to: CGPoint(x: 1.5, y: y)); path.addLine(to: CGPoint(x: W, y: y)); y += sp }
            shape.lineWidth = 2.8
            shape.lineCap = .round
            shape.lineDashPattern = [0, NSNumber(value: Double(sp))]
        default:
            var y = sp - 0.5
            while y < H { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: W, y: y)); y += sp }
            if rule.kind == .grid {
                var x = sp - 0.5
                while x < W { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: H)); x += sp }
            }
            shape.lineWidth = 1
        }
        shape.path = path
        layer.addSublayer(shape)

        if rule.kind == .lines, doc.paper["margin"]?.bool != false, doc.paper["a4"]?.truthy != true {
            let m = CALayer()
            m.frame = CGRect(x: 52, y: 0, width: 1.5, height: H)
            m.backgroundColor = UIColor(red: 229 / 255, green: 83 / 255, blue: 75 / 255, alpha: 0.5).cgColor
            layer.addSublayer(m)
        }
    }

    private func addGuides(_ g: PageGeometry) {
        let pw = CGFloat(g.cellWidth), ph = CGFloat(g.cellHeight)
        let cells = CGMutablePath(), margins = CGMutablePath()
        for c in 0..<g.columns {
            for r in 0..<g.rows {
                let x = CGFloat(c) * pw, y = CGFloat(r) * ph
                cells.addRect(CGRect(x: x + 0.5, y: y + 0.5, width: pw - 1, height: ph - 1))
                margins.addRect(CGRect(x: x + 96, y: y + 48, width: pw - 192, height: ph - 96))
                let t = CATextLayer()
                t.string = "A4 · \(g.cellNumber(column: c, row: r))"
                t.fontSize = 12
                t.font = UIFont.systemFont(ofSize: 12, weight: .medium)
                t.foregroundColor = PageTheme.guide.withAlphaComponent(0.6).cgColor
                t.alignmentMode = .right
                t.frame = CGRect(x: x + pw - 14 - 120, y: y + ph - 28, width: 120, height: 16)
                t.contentsScale = UIScreen.main.scale
                layer.addSublayer(t)
                guideTexts.append(t)
            }
        }
        let a = CAShapeLayer()
        a.path = cells; a.fillColor = nil; a.lineWidth = 1.5
        a.strokeColor = PageTheme.guide.withAlphaComponent(0.55).cgColor
        a.lineDashPattern = [9, 7]
        layer.addSublayer(a)
        let m = CAShapeLayer()
        m.path = margins; m.fillColor = nil; m.lineWidth = 1
        m.strokeColor = PageTheme.guide.withAlphaComponent(0.35).cgColor
        m.lineDashPattern = [2, 6]
        layer.addSublayer(m)
    }

    private func addPDFPages(_ g: PageGeometry, store: FileStore) {
        pdf.build(g, store: store, in: layer)
    }

    private func addImages(_ doc: Doc) {
        for o in doc.images {
            guard let src = o["src"]?.string else { continue }
            let frame = CGRect(x: o["x"]?.double ?? 0, y: o["y"]?.double ?? 0, width: o["w"]?.double ?? 10, height: o["h"]?.double ?? 10)
            let v: UIView
            if src.hasPrefix("data:image/svg"), let svg = Self.dataURL(src).flatMap({ String(data: $0, encoding: .utf8) }) {
                v = SVGTemplateView(frame: frame, svg: svg)
            } else if let data = Self.dataURL(src), let img = UIImage(data: data) {
                let iv = UIImageView(frame: frame)
                iv.image = img
                iv.contentMode = .scaleToFill
                v = iv
            } else { continue }
            if let deg = o["r"]?.double, deg != 0 { v.transform = CGAffineTransform(rotationAngle: CGFloat(deg * .pi / 180)) }
            addSubview(v)
        }
    }

    /// Text colours for white paper (light text turns dark), like the web export.
    static func forWhitePaper(_ text: NSAttributedString) -> NSAttributedString {
        let m = NSMutableAttributedString(attributedString: text)
        m.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: m.length)) { v, range, _ in
            guard let c = v as? UIColor else { return }
            m.addAttribute(.foregroundColor, value: printColor(c), range: range)
        }
        return m
    }

    static func printColor(_ c: UIColor) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard c.getRed(&r, green: &g, blue: &b, alpha: &a) else { return c }
        let p = Paper.printColor(Double(r), Double(g), Double(b))
        return UIColor(red: CGFloat(p.0), green: CGFloat(p.1), blue: CGFloat(p.2), alpha: a)
    }

    static func dataURL(_ src: String) -> Data? {
        guard let comma = src.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(src[src.index(after: comma)...]), options: .ignoreUnknownCharacters)
    }

    private func addText(_ doc: Doc) {
        for b in doc.blocks {
            guard let html = b["html"]?.string, !html.isEmpty else { continue }
            let x = b["x"]?.double ?? 0, y = b["y"]?.double ?? 0, w = max(60, b["w"]?.double ?? 300)
            let l = UILabel()
            l.numberOfLines = 0
            var text = RichText.attributed(html, lightPage: lightPage)
            if printStyle?.white == true { text = Self.forWhitePaper(text) }
            l.attributedText = text
            let size = l.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude))
            l.frame = CGRect(x: x, y: y, width: w, height: ceil(size.height))
            addSubview(l)
            labels.append(l)
        }
    }

}

/// Templates are SVG pictures; until they are drawn natively (Phase 3) they show as a labelled frame.
final class SVGTemplateView: UIView {
    init(frame: CGRect, svg: String) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 1, alpha: 0.03)
        layer.borderColor = UIColor(white: 1, alpha: 0.25).cgColor
        layer.borderWidth = 1
        layer.cornerRadius = 6
        let l = UILabel(frame: bounds.insetBy(dx: 8, dy: 8))
        l.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        l.text = "Template"
        l.textColor = UIColor(white: 1, alpha: 0.45)
        l.font = .systemFont(ofSize: 13, weight: .medium)
        l.textAlignment = .center
        addSubview(l)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
