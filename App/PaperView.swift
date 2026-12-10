import UIKit
import PDFKit
import ShadowCore

// MARK: - what is under the ink

/// Rule lines, A4 guides, PDF pages, pictures and text, in page units; scaled with the canvas.
final class PaperView: UIView {
    private var labels: [UILabel] = []
    private var guideTexts: [CATextLayer] = []
    private var pdfDocs: [String: PDFDocument] = [:]

    func build(doc: Doc, geometry g: PageGeometry, store: FileStore) {
        subviews.forEach { $0.removeFromSuperview() }
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        labels.removeAll(); guideTexts.removeAll()

        bounds = CGRect(x: 0, y: 0, width: g.width, height: g.height)
        layer.position = .zero
        if let bg = doc.paper["bg"]?.string, let c = InkConvert.color(hex: bg) { backgroundColor = c } else { backgroundColor = PageTheme.paper }

        if !g.isPDF {
            addRules(doc: doc, geometry: g)
            if doc.paper["a4"]?.truthy == true { addGuides(g) }
        }
        addPDFPages(g, store: store)
        addImages(doc)
        addText(doc)
    }

    /// Re-render text sharply after zooming.
    func setZoom(_ z: CGFloat) {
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
        for r in g.pdfPages {
            let frame = CGRect(x: r.x, y: r.y, width: r.w, height: r.h)
            if pdfDocs[r.file] == nil, let url = store.fileURL(id: r.file), let d = PDFDocument(url: url) { pdfDocs[r.file] = d }
            if let d = pdfDocs[r.file], let page = d.page(at: r.index) {
                addSubview(PDFPageTileView(page: page, frame: frame))
            } else {
                let missing = UIView(frame: frame)
                missing.backgroundColor = UIColor(white: 0.93, alpha: 1)
                let l = UILabel(frame: missing.bounds.insetBy(dx: 20, dy: 20))
                l.text = "This PDF is still on its way from your server."
                l.textAlignment = .center
                l.textColor = .darkGray
                l.numberOfLines = 0
                missing.addSubview(l)
                addSubview(missing)
            }
        }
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
            l.attributedText = RichText.attributed(html)
            let size = l.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude))
            l.frame = CGRect(x: x, y: y, width: w, height: ceil(size.height))
            addSubview(l)
            labels.append(l)
        }
    }

}

/// One PDF page, drawn in tiles so it stays sharp at every zoom.
final class PDFPageTileView: UIView {
    override class var layerClass: AnyClass { CATiledLayer.self }
    private let page: PDFPage

    init(page: PDFPage, frame: CGRect) {
        self.page = page
        super.init(frame: frame)
        backgroundColor = .white
        isOpaque = true
        if let t = layer as? CATiledLayer {
            t.levelsOfDetail = 4
            t.levelsOfDetailBias = 3
            t.tileSize = CGSize(width: 512, height: 512)
        }
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(rect)
        let box = page.bounds(for: .cropBox)
        let turned = page.rotation % 180 != 0
        let pw = turned ? box.height : box.width, ph = turned ? box.width : box.height
        guard pw > 0, ph > 0 else { return }
        ctx.saveGState()
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: bounds.width / pw, y: -bounds.height / ph)
        page.draw(with: .cropBox, to: ctx)
        ctx.restoreGState()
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
