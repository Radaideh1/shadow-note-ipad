import UIKit
import ShadowCore

// MARK: - what is under the ink

/// Rule lines, A4 guides, PDF pages, pictures and text, in page units; scaled with the canvas.
final class PaperView: UIView {
    private var labels: [UILabel] = []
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
    /// pictures and templates (under the highlighters and text), so they can be moved without building the page again
    private let imageLayer: UIView = {
        let v = UIView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        return v
    }()
    private var imageViews: [String: UIView] = [:]
    /// text is dark on light pages
    private var lightPage = false
    var isLightPage: Bool { lightPage }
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
    var titleRect: CGRect {
        var r = Self.titlePlace(a4: head?.a4 ?? false)
        r.size.height = titleHeight + 6
        return r
    }
    /// a long title takes several lines
    private var titleHeight: CGFloat = 38
    static func titlePlace(a4: Bool) -> CGRect { a4 ? CGRect(x: 104, y: 56, width: 560, height: 44) : CGRect(x: 64, y: 22, width: 560, height: 44) }

    /// Highlighters: one even, see-through layer under the text and the ink (drawn in tiles, see `HighlightLayerView`).
    let highlightView = HighlightLayerView()

    typealias HighlightStroke = HighlightPath

    /// `now`: show them straight away (a page just opened) instead of swapping them in when drawn.
    func setHighlights(_ strokes: [HighlightStroke], now: Bool = false) {
        highlightView.set(quietly: now, strokes.map { h in
            var box = h.path.boundingBoxOfPath.insetBy(dx: -h.width / 2 - 2, dy: -h.width / 2 - 2)
            if let m = h.mask { box = box.intersection(m.boundingBoxOfPath.insetBy(dx: -1, dy: -1)) }
            return HighlightLayerView.Mark(path: h.path.copy() ?? h.path, color: h.color.withAlphaComponent(1).cgColor,
                                           width: h.width, mask: h.mask?.copy(), box: box.isNull ? .zero : box)
        })
    }

    /// The highlighter stroke you are drawing right now (nil hides it).
    func previewHighlight(_ path: CGPath?, color: UIColor, width: CGFloat) {
        highlightView.showPreview(path, color: color, width: width)
    }

    /// Hide the highlighter preview at once (the tool wheel opened, the stroke was cancelled).
    func clearHighlightPreview() { highlightView.clearPreview() }

    func build(doc: Doc, geometry g: PageGeometry, store: FileStore, print: PrintStyle? = nil) {
        Perf.count(print == nil ? "paper: built" : "paper: built for export")
        printStyle = print
        subviews.forEach { $0.removeFromSuperview() }
        layer.sublayers?.forEach { $0.removeFromSuperlayer() }
        labels.removeAll()

        bounds = CGRect(x: 0, y: 0, width: g.width, height: g.height)
        layer.position = .zero
        let paperColor: UIColor = doc.paper["bg"]?.string.flatMap { InkConvert.color(hex: $0) } ?? PageTheme.paper
        lightPage = paperColor.lightness > 0.5
        imageLayer.frame = bounds
        if let p = print {
            backgroundColor = p.part == .over ? .clear : (p.white ? .white : paperColor)
            if p.part == .under {
                if !g.isPDF && p.rules { addRules(doc: doc, geometry: g) }
            } else {
                addSubview(imageLayer)
                addImages(doc)
                addText(doc)
            }
            return
        }
        backgroundColor = paperColor

        if !g.isPDF {
            // on screen: rules and A4 guides in tiles (cheap to zoom and scroll); the margin line stays a layer
            if let spec = PaperLinesView.spec(doc: doc, geometry: g, guideColor: PageTheme.guide) {
                addSubview(PaperLinesView(frame: bounds, spec: spec))
            }
            addMargin(doc: doc, geometry: g)
        }
        addPDFPages(g, store: store)
        addSubview(imageLayer)
        addImages(doc)
        highlightView.frame = bounds
        addSubview(highlightView)
        addText(doc)
        layoutHead()
    }

    private func layoutHead() {
        headViews.forEach { $0.removeFromSuperview() }
        headViews.removeAll()
        labels.removeAll { l in !subviews.contains(l) }
        guard let h = head, printStyle == nil else { return }
        let r = Self.titlePlace(a4: h.a4)
        let ink: UIColor = lightPage ? UIColor(rgb: 0x1d1d1f) : UIColor(rgb: 0xeeeef0)
        let mute: UIColor = lightPage ? UIColor(rgb: 0x6e6e73) : UIColor(rgb: 0x8e8e94)
        let t = UILabel(frame: CGRect(x: r.minX, y: r.minY, width: r.width, height: 38))
        t.font = .systemFont(ofSize: 28, weight: .medium)
        t.text = h.title.isEmpty ? "Untitled page" : h.title
        t.textColor = h.title.isEmpty ? mute.withAlphaComponent(0.7) : ink
        t.textAlignment = .natural
        t.lineBreakMode = .byWordWrapping
        t.numberOfLines = 0
        titleHeight = max(38, ceil(t.sizeThatFits(CGSize(width: r.width, height: .greatestFiniteMagnitude)).height))
        t.frame.size.height = titleHeight
        let line = UIView(frame: CGRect(x: r.minX, y: r.minY + titleHeight + 6, width: r.width, height: 1.5))
        line.backgroundColor = lightPage ? UIColor.black.withAlphaComponent(0.14) : UIColor.white.withAlphaComponent(0.16)
        let d = UILabel(frame: CGRect(x: r.minX, y: r.minY + titleHeight + 14, width: r.width, height: 18))
        d.font = .systemFont(ofSize: 13)
        d.textColor = mute
        d.text = h.date
        for v in [t, line, d] { v.isUserInteractionEnabled = false; addSubview(v); headViews.append(v) }
        for l in [t, d] { labels.append(l); l.contentScaleFactor = Self.textScale(zoomScale, size: l.bounds.size) }
    }

    /// How sharp text is drawn: as sharp as the zoom needs, but never more than about 16 MB of pixels a label
    /// (a tall text box drawn 8 times over took hundreds of MB and slowed every zoom).
    static func textScale(_ zoom: CGFloat, size: CGSize) -> CGFloat {
        let want = min(max(zoom, 1), 4) * UIScreen.main.scale
        let area = max(size.width * size.height, 1)
        let most = (4_000_000 / area).squareRoot()
        return max(UIScreen.main.scale, min(want, most))
    }

    /// Re-render text and templates sharply after zooming: the ones on screen (`visible`, page units) now, the
    /// others when you scroll to them (`sharpen`). Drawing every text box of a big page again at every zoom
    /// took a long moment.
    func setZoom(_ z: CGFloat, visible: CGRect? = nil) {
        zoomScale = z
        sharpen(visible: visible)
    }

    /// Text and templates near `visible` (nil: all of them) drawn as sharply as the zoom needs.
    func sharpen(visible: CGRect?) {
        let near = visible.map { $0.insetBy(dx: -$0.width * 0.5, dy: -$0.height * 0.5) }
        for l in labels where near.map({ l.frame.intersects($0) }) ?? true {
            let s = Self.textScale(zoomScale, size: l.bounds.size)
            if l.contentScaleFactor != s { l.contentScaleFactor = s; l.setNeedsDisplay() }
        }
        sharpenText(near: near)
        for case let v as TemplateView in imageLayer.subviews where near.map({ v.frame.intersects($0) }) ?? true {
            v.render(zoom: zoomScale)
        }
    }

    private func addRules(doc: Doc, geometry g: PageGeometry) {
        let rule = Paper.rule(doc.paper["rule"]?.string)
        guard rule.kind != .none else { return }
        let page: UIColor = printStyle?.white == true ? .white : doc.paper["bg"]?.string.flatMap { InkConvert.color(hex: $0) } ?? PageTheme.paper
        let col = PaperLinesView.ruleColor(doc.paper, page: page).cgColor
        let sp = CGFloat(Paper.spacing(doc.paper)), W = CGFloat(g.width), H = CGFloat(g.height)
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
        addMargin(doc: doc, geometry: g)
    }

    /// The red margin line of lined paper (A4 guides are only drawn over the page and change nothing).
    private func addMargin(doc: Doc, geometry g: PageGeometry) {
        let H = CGFloat(g.height)
        if Paper.rule(doc.paper["rule"]?.string).kind == .lines, doc.paper["margin"]?.bool != false {
            let m = CALayer()
            m.frame = CGRect(x: 52, y: 0, width: 1.5, height: H)
            m.backgroundColor = UIColor(red: 229 / 255, green: 83 / 255, blue: 75 / 255, alpha: 0.5).cgColor
            layer.addSublayer(m)
        }
    }

    private func addPDFPages(_ g: PageGeometry, store: FileStore) {
        pdf.build(g, store: store, in: layer)
    }

    private func addImages(_ doc: Doc) {
        imageLayer.subviews.forEach { $0.removeFromSuperview() }
        imageViews.removeAll()
        for o in doc.images where TextPictures.box(o) == nil { // the text draws those among its words
            guard let src = o["src"]?.string else { continue }
            let b = PictureBox(o)
            let frame = CGRect(x: b.x, y: b.y, width: b.w, height: b.h)
            let v: UIView
            if SVGImage.isSVGDataURL(src) {
                guard let svg = TemplateView.parse(src) else { continue }
                // drawn for dark pages: on light ones (and on white paper) the colours turn, unless it has real colours
                let invert = o["keep"]?.truthy != true && (lightPage || printStyle?.white == true)
                v = TemplateView(frame: frame, svg: svg, invert: invert, zoom: zoomScale, forPrint: printStyle != nil, source: sourceKey(src))
            } else if let img = PictureCache.image(src) {
                // decoded once (usually in the background while the page was read), not at every rebuild
                let iv = UIImageView(frame: frame)
                iv.image = img
                iv.contentMode = .scaleToFill
                v = iv
            } else { continue }
            if b.r != 0 { v.transform = CGAffineTransform(rotationAngle: CGFloat(b.r * .pi / 180)) }
            imageLayer.addSubview(v)
            if let id = o["id"]?.string { imageViews[id] = v }
        }
    }

    /// Pictures and templates again (after adding, moving or removing one), the rest of the page untouched.
    func rebuildImages(_ doc: Doc) { addImages(doc) }

    /// Show a picture somewhere else (while it is being moved, before it is saved).
    func showPicture(_ id: String, at b: PictureBox) {
        guard let v = imageViews[id] else { return }
        v.transform = .identity
        v.frame = CGRect(x: b.x, y: b.y, width: b.w, height: b.h)
        if b.r != 0 { v.transform = CGAffineTransform(rotationAngle: CGFloat(b.r * .pi / 180)) }
        (v as? TemplateView)?.render(zoom: zoomScale)
    }

    /// What the exporter draws over the PDF pages, in order: pictures and templates, then text.
    var printViews: [UIView] { imageLayer.subviews + subviews.filter { $0 !== imageLayer } }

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

    static func dataURL(_ src: String) -> Data? { PictureCache.dataURL(src) }

    /// The text blocks as plain lines and where they are (for making a template from part of the page).
    private(set) var textParts: [Templates.TextPart] = []
    /// Where each text box is (page units), top one last; for tapping a box to edit it.
    private(set) var blockFrames: [(id: String, frame: CGRect)] = []
    private var blockViews: [String: BoxContentView] = [:]
    private var textViews: [BoxContentView] = []
    private var blockHTML: [String: String] = [:]
    /// the box being edited is drawn by the editor, not here
    private var hiddenBlock: String?
    /// links to pages, drawn as small pins
    private var pinViews: [String: PinView] = [:]

    private func addText(_ doc: Doc) {
        TextPictureStore.learn(doc)
        textParts.removeAll()
        blockFrames.removeAll()
        blockViews.removeAll()
        blockHTML.removeAll()
        textViews.removeAll()
        pinViews.values.forEach { $0.removeFromSuperview() }
        pinViews.removeAll()
        for b in doc.blocks {
            guard let html = b["html"]?.string, !html.isEmpty else { continue }
            let x = b["x"]?.double ?? 0, y = b["y"]?.double ?? 0, w = max(60, b["w"]?.double ?? 300)
            if RichText.isPin(html), let id = b["id"]?.string {
                let pin = PinView(label: RichText.linkLabel(html), light: lightPage || printStyle?.white == true)
                pin.frame.origin = CGPoint(x: x, y: y)
                addSubview(pin)
                pinViews[id] = pin
                blockFrames.append((id, pin.frame))
                continue
            }
            let v = BoxContentView()
            let l = BoxLayout(HTML.parts(html), width: w, look: BoxLook(light: lightPage, white: printStyle?.white == true, block: b))
            v.show(l)
            v.frame.origin = CGPoint(x: x, y: y)
            addSubview(v)
            textParts.append(Templates.TextPart(x: x, y: y, w: w, h: Double(l.height), lines: Templates.lines(html: html)))
            textViews.append(v)
            if let id = b["id"]?.string {
                blockFrames.append((id, v.frame))
                blockViews[id] = v
                blockHTML[id] = html
                v.isHidden = id == hiddenBlock
            }
        }
    }

    /// Draw the text boxes again (after one was edited), without building the rest of the page.
    func rebuildText(_ doc: Doc) {
        for v in textViews { v.removeFromSuperview() }
        pinViews.values.forEach { $0.removeFromSuperview() }
        addText(doc)
        sharpenText(near: nearText)
    }

    /// Hide the text box being edited (nil shows them all).
    func hideBlock(_ id: String?) {
        hiddenBlock = id
        for (bid, v) in blockViews { v.isHidden = bid == id }
    }

    /// Where the pictures among the words are on the page.
    var textPictures: [String: PictureBox] {
        var out: [String: PictureBox] = [:]
        for v in textViews {
            for p in v.layout?.pictures ?? [] {
                out[p.id] = PictureBox(x: Double(v.frame.minX + p.rect.minX), y: Double(v.frame.minY + p.rect.minY), w: Double(p.rect.width), h: Double(p.rect.height))
            }
        }
        return out
    }

    /// Between which two lines of a box something dropped here goes: the line that shows it, on the page.
    func gap(in id: String, at p: CGPoint) -> CGRect? {
        guard let v = blockViews[id], let l = v.layout else { return nil }
        return l.gap(at: CGPoint(x: p.x - v.frame.minX, y: p.y - v.frame.minY)).mark.offsetBy(dx: v.frame.minX, dy: v.frame.minY)
    }

    private var nearText: CGRect?

    private func sharpenText(near: CGRect?) {
        nearText = near
        for v in textViews where near.map({ v.frame.intersects($0) }) ?? true {
            v.sharpen(zoom: zoomScale, near: near.map { $0.offsetBy(dx: -v.frame.minX, dy: -v.frame.minY) })
        }
    }

    /// The text box on top at this page point.
    func blockAt(_ p: CGPoint) -> String? {
        blockFrames.last { $0.frame.insetBy(dx: -4, dy: -4).contains(p) }?.id
    }

    /// Is this block a link pin?
    func isPin(_ id: String) -> Bool { pinViews[id] != nil }

    /// The link pin at this page point.
    func pinAt(_ p: CGPoint) -> String? {
        blockFrames.last { pinViews[$0.id] != nil && $0.frame.insetBy(dx: -8, dy: -8).contains(p) }?.id
    }

    /// Show a text box or pin somewhere else while it is being moved; returns where it is drawn (text gets taller
    /// when it gets narrower).
    @discardableResult
    func showBlock(_ id: String, at f: CGRect) -> CGRect {
        if let pin = pinViews[id] {
            pin.frame.origin = f.origin
            return pin.frame
        }
        guard let v = blockViews[id], let html = blockHTML[id] else { return f }
        if v.bounds.width != f.width { v.show(BoxLayout(HTML.parts(html), width: f.width, look: v.layout?.look ?? BoxLook(light: lightPage))) }
        v.frame.origin = f.origin
        return v.frame
    }

}

/// A template (an SVG picture) on the page: drawn natively, sharp again after zooming, and vector in exports.
final class TemplateView: UIView {
    let svg: SVGImage
    let invert: Bool
    /// which template it is (drawn pictures are kept under it)
    private let source: String
    private var drawnKey = ""
    private let latest = Latest()

    /// Read once per template (the same template is often on many pages).
    static func parse(_ src: String) -> SVGImage? { TemplateCache.parse(src) }

    init(frame: CGRect, svg: SVGImage, invert: Bool, zoom: CGFloat, forPrint: Bool, source: String = "") {
        self.svg = svg
        self.invert = invert
        self.source = source
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        layer.contentsGravity = .resize
        if !forPrint { render(zoom: zoom) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Draw it as many pixels as the screen shows (up to 4096 on its long side), only when that changes.
    /// Drawn in the background (a big template took a moment on the main thread, at every zoom and while
    /// resizing it); the picture it had stays, stretched, until the new one is ready.
    func render(zoom: CGFloat) {
        guard svg.width > 0, bounds.width > 0 else { return }
        let screen = window?.screen.scale ?? UIScreen.main.scale
        var s = min(max(zoom, 0.5), 4) * screen * bounds.width / svg.width
        let side = max(svg.width, svg.height) * s
        if side > 4096 { s *= 4096 / side }
        s = max(0.25, (s * 4).rounded(.up) / 4)
        let key = "\(s)|\(invert)"
        guard key != drawnKey else { return }
        drawnKey = key
        let cacheKey = source.isEmpty ? "" : source + "|" + key
        if !cacheKey.isEmpty, let img = TemplateDrawing.cached(cacheKey) {
            layer.contents = img
            return
        }
        let svg = self.svg, inv = invert, latest = self.latest, scale = s
        latest.set(key)
        TemplateDrawing.queue.async { [weak self] in
            // a newer size was asked for meanwhile (resizing it): this one is skipped
            guard latest.get() == key, let img = svg.image(scale: scale, invert: inv) else { return }
            Perf.count("template: drawn")
            if !cacheKey.isEmpty { TemplateDrawing.keep(img, cacheKey) }
            DispatchQueue.main.async {
                guard let self, self.drawnKey == key else { return }
                self.layer.contents = img
            }
        }
    }

    /// For the PDF export: the template as lines and text, not pixels.
    func drawVector(in ctx: CGContext) {
        svg.draw(in: ctx, size: bounds.size, invert: invert)
    }
}

/// A link to another page: a small round icon and the page's name. Tap it to go there; move it with Type.
final class PinView: UIView {
    init(label: String, light: Bool) {
        super.init(frame: .zero)
        let accent = UIColor(red: 0.36, green: 0.55, blue: 0.93, alpha: 1)
        let text = UILabel()
        text.text = label
        text.font = .systemFont(ofSize: 13, weight: .medium)
        text.textColor = light ? UIColor(white: 0.16, alpha: 1) : UIColor(white: 0.9, alpha: 1)
        text.lineBreakMode = .byTruncatingTail
        let tw = min(190, ceil(text.intrinsicContentSize.width))
        let w = 3 + 26 + 7 + tw + 11
        frame = CGRect(x: 0, y: 0, width: w, height: 32)
        backgroundColor = (light ? UIColor.black : UIColor.white).withAlphaComponent(0.05)
        layer.cornerRadius = 16
        layer.borderWidth = 1
        layer.borderColor = accent.withAlphaComponent(0.55).cgColor
        let dot = UIView(frame: CGRect(x: 3, y: 3, width: 26, height: 26))
        dot.backgroundColor = accent
        dot.layer.cornerRadius = 13
        let icon = UIImageView(image: UIImage(systemName: "link", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)))
        icon.tintColor = .white
        icon.contentMode = .center
        icon.frame = dot.bounds
        dot.addSubview(icon)
        addSubview(dot)
        text.frame = CGRect(x: 36, y: 0, width: tw, height: 32)
        addSubview(text)
        isAccessibilityElement = true
        accessibilityLabel = "Link to \(label)"
        accessibilityTraits = .link
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
