import SwiftUI
import UIKit
import PencilKit
import PDFKit
import ShadowCore

// MARK: - look and tools

enum PageTheme {
    /// page colour of the night theme (#101012)
    static let paper = UIColor(red: 16 / 255, green: 16 / 255, blue: 18 / 255, alpha: 1)
    /// around the board
    static let desk = UIColor(red: 5 / 255, green: 5 / 255, blue: 6 / 255, alpha: 1)
    static let inkOnDark = InkConvert.color(hex: "#f2f2f2")!
    static let inkOnLight = InkConvert.color(hex: "#191919")!
    static let guide = UIColor(red: 212 / 255, green: 167 / 255, blue: 44 / 255, alpha: 1)
}

enum PenTool: Equatable {
    case pen(Int), highlighter(Int), eraser, lasso
}

struct PenSpec {
    let color: String
    let width: CGFloat
}

/// The same pens as the web app.
let penSpecs = [PenSpec(color: "auto", width: 3.5), PenSpec(color: "#e5534b", width: 3.5),
                PenSpec(color: "#4f8ff7", width: 3.5), PenSpec(color: "#3fbf7f", width: 5)]
let highlighterSpecs = [PenSpec(color: "#ffe14d", width: 18), PenSpec(color: "#7dff9a", width: 18)]

// MARK: - SwiftUI wrapper

struct PageCanvas: UIViewRepresentable {
    let pageId: String
    let isPDF: Bool
    let library: Library
    let tool: PenTool
    let fingerDraws: Bool
    let ruler: Bool
    let reading: Bool
    let revision: Int
    let editor: Editor
    let onSaved: () -> Void

    func makeUIView(context: Context) -> PageCanvasHost {
        let h = PageCanvasHost(frame: .zero)
        h.editor = editor
        editor.host = h
        return h
    }

    func updateUIView(_ h: PageCanvasHost, context: Context) {
        h.editor = editor
        editor.host = h
        h.onSaved = onSaved
        h.setTool(tool)
        h.setFingerDraws(fingerDraws)
        h.setReading(reading)
        if h.canvas.isRulerActive != ruler { h.canvas.isRulerActive = ruler }
        // heavy work (reading the page, building the drawing) happens just after SwiftUI's update, never inside it
        let id = pageId, pdf = isPDF, lib = library, rev = revision
        DispatchQueue.main.async {
            h.load(pageId: id, isPDF: pdf, library: lib)
            h.reloadIfChanged(revision: rev)
        }
    }

    static func dismantleUIView(_ h: PageCanvasHost, coordinator: ()) {
        h.saveNow()
    }
}

// MARK: - the canvas

/// PencilKit canvas over the page (rule lines, A4 guides, PDF pages, pictures, text).
/// Ink is saved a moment after you stop writing, when you leave the page and when the app goes to the background.
final class PageCanvasHost: UIView, PKCanvasViewDelegate, UIPencilInteractionDelegate {
    let canvas = PKCanvasView()
    private let paper = PaperView()

    private(set) var pageId: String?
    private var library: Library?
    private var doc: Doc?
    private var geometry: PageGeometry?
    private var originals: InkConvert.Originals = [:]
    private var auto: UIColor = PageTheme.inkOnDark
    private var currentTool: PenTool = .pen(0)
    private var toolBeforeEraser: PenTool = .pen(0)
    private var loading = false
    private var dirty = false
    private var needsViewReset = false
    private var lastRevision = -1
    private var saveWork: DispatchWorkItem?

    var onSaved: (() -> Void)?
    weak var editor: Editor?

    /// zoom and position per page, for this session
    private static var viewState: [String: (zoom: CGFloat, offset: CGPoint)] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = PageTheme.desk
        canvas.delegate = self
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .pencilOnly
        // ink colours exactly as saved, no automatic dark-mode change
        canvas.overrideUserInterfaceStyle = .light
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.bouncesZoom = true
        canvas.alwaysBounceVertical = true
        canvas.alwaysBounceHorizontal = true
        canvas.minimumZoomScale = 0.2
        canvas.maximumZoomScale = 4
        canvas.frame = bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(canvas)

        paper.layer.anchorPoint = .zero
        paper.isUserInteractionEnabled = false
        canvas.insertSubview(paper, at: 0)

        let pencil = UIPencilInteraction()
        pencil.delegate = self
        addInteraction(pencil)

        NotificationCenter.default.addObserver(self, selector: #selector(appWillResign), name: UIApplication.willResignActiveNotification, object: nil)

        isAccessibilityElement = true
        accessibilityIdentifier = "pageCanvas"
        accessibilityLabel = "Page"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func appWillResign() { saveNow() }

    // MARK: loading

    func load(pageId: String, isPDF: Bool, library: Library) {
        guard pageId != self.pageId else { return }
        saveNow()
        self.pageId = pageId
        self.library = library
        let d = library.doc(pageId) ?? Doc(id: pageId, device: library.device)
        apply(d, isPDF: isPDF, keepView: false)
    }

    /// Something arrived from the server: show it, unless you are in the middle of writing here.
    func reloadIfChanged(revision: Int) {
        guard revision != lastRevision else { return }
        lastRevision = revision
        guard !dirty, let id = pageId, let library, let cur = doc,
              let fresh = library.doc(id), fresh.updatedAt != cur.updatedAt else { return }
        apply(fresh, isPDF: geometry?.isPDF ?? false, keepView: true)
    }

    private func apply(_ d: Doc, isPDF: Bool, keepView: Bool) {
        guard let library else { return }
        doc = d
        let g = PageGeometry(doc: d, isPDFPage: isPDF)
        geometry = g
        if let bg = d.paper["bg"]?.string, Paper.lightness(bg) > 0.5 { auto = PageTheme.inkOnLight } else { auto = PageTheme.inkOnDark }
        paper.build(doc: d, geometry: g, store: library.store)
        editor?.paper = d.paper

        loading = true
        let loaded = InkConvert.drawing(from: d.strokes, auto: auto)
        originals = loaded.originals
        canvas.drawing = loaded.drawing
        canvas.undoManager?.removeAllActions()
        dirty = false
        DispatchQueue.main.async { [weak self] in self?.loading = false }
        setTool(currentTool, force: true)

        updateAccessibility()
        if keepView { fitContent(reset: false) } else { needsViewReset = true; setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if needsViewReset, bounds.width > 10 {
            needsViewReset = false
            fitContent(reset: true)
        }
    }

    /// Size the scrollable area to the board and choose a sensible zoom.
    private func fitContent(reset: Bool) {
        guard let g = geometry, bounds.width > 10 else { return }
        let size = CGSize(width: g.width, height: g.height)
        let whole = min(bounds.width / size.width, bounds.height / size.height)
        canvas.minimumZoomScale = max(0.1, min(whole, 1))
        canvas.maximumZoomScale = 4

        var zoom = canvas.zoomScale
        var offset = canvas.contentOffset
        if reset {
            if let id = pageId, let saved = Self.viewState[id] {
                zoom = saved.zoom; offset = saved.offset
            } else if g.isPDF {
                zoom = bounds.width / size.width; offset = .zero
            } else {
                zoom = min(1.3, bounds.width / g.cellWidth); offset = .zero // one A4 page across
            }
        }
        zoom = min(max(zoom, canvas.minimumZoomScale), canvas.maximumZoomScale)
        canvas.setZoomScale(zoom, animated: false)
        canvas.contentSize = CGSize(width: size.width * zoom, height: size.height * zoom)
        paper.transform = CGAffineTransform(scaleX: zoom, y: zoom)
        paper.setZoom(zoom)
        let maxX = max(0, canvas.contentSize.width - canvas.bounds.width)
        let maxY = max(0, canvas.contentSize.height - canvas.bounds.height)
        canvas.contentOffset = CGPoint(x: min(max(offset.x, 0), maxX), y: min(max(offset.y, 0), maxY))
    }

    // MARK: tools

    func setTool(_ t: PenTool, force: Bool = false) {
        guard force || t != currentTool else { return }
        if t != .eraser { toolBeforeEraser = t }
        currentTool = t
        switch t {
        case .pen(let i):
            let s = penSpecs[min(max(i, 0), penSpecs.count - 1)]
            canvas.tool = PKInkingTool(.pen, color: color(s.color), width: s.width)
        case .highlighter(let i):
            let s = highlighterSpecs[min(max(i, 0), highlighterSpecs.count - 1)]
            canvas.tool = PKInkingTool(.marker, color: color(s.color), width: s.width)
        case .eraser:
            canvas.tool = PKEraserTool(.vector)
        case .lasso:
            canvas.tool = PKLassoTool()
        }
    }

    func setFingerDraws(_ on: Bool) {
        let policy: PKCanvasViewDrawingPolicy = on ? .anyInput : .pencilOnly
        if canvas.drawingPolicy != policy { canvas.drawingPolicy = policy }
        accessibilityLabel = on ? "Page, finger drawing" : "Page"
    }

    private func color(_ name: String) -> UIColor {
        name == "auto" ? auto : (InkConvert.color(hex: name) ?? auto)
    }

    func undo() { canvas.undoManager?.undo() }
    func redo() { canvas.undoManager?.redo() }

    /// Double-tap on the Apple Pencil: eraser and back.
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        let next: PenTool = currentTool == .eraser ? toolBeforeEraser : .eraser
        setTool(next)
        editor?.tool = next
    }

    // MARK: reading, zoom, paper, pictures

    func setReading(_ on: Bool) {
        if canvas.drawingGestureRecognizer.isEnabled == on { canvas.drawingGestureRecognizer.isEnabled = !on }
    }

    func zoom(by factor: CGFloat) {
        let z = min(max(canvas.zoomScale * factor, canvas.minimumZoomScale), canvas.maximumZoomScale)
        canvas.setZoomScale(z, animated: true)
    }

    /// One A4 page (or the PDF) across the screen.
    func fitWidth() {
        guard let g = geometry, bounds.width > 10 else { return }
        let target = g.isPDF ? bounds.width / CGFloat(g.width) : bounds.width / CGFloat(g.cellWidth)
        canvas.setZoomScale(min(max(target, canvas.minimumZoomScale), canvas.maximumZoomScale), animated: true)
    }

    /// Change one paper setting (rule lines, colour, A4 guides, direction, page colour) and save.
    func setPaper(_ key: String, _ value: JSON) {
        guard var d = doc, let library else { return }
        // keep the ink as it is on screen
        let oldAuto = auto
        let current = InkConvert.strokes(from: canvas.drawing, originals: originals, auto: oldAuto)
        d.strokes = current.strokes
        var p = d.paper
        p[key] = value
        d.raw["paper"] = .object(p)
        doc = d
        let g = PageGeometry(doc: d, isPDFPage: geometry?.isPDF ?? false)
        geometry = g
        if let bg = p["bg"]?.string, Paper.lightness(bg) > 0.5 { auto = PageTheme.inkOnLight } else { auto = PageTheme.inkOnDark }
        paper.build(doc: d, geometry: g, store: library.store)
        editor?.paper = p
        if auto != oldAuto {
            // ink in the paper's colour follows the new page colour
            loading = true
            let loaded = InkConvert.drawing(from: current.strokes, auto: auto)
            originals = loaded.originals
            canvas.drawing = loaded.drawing
            DispatchQueue.main.async { [weak self] in self?.loading = false }
            setTool(currentTool, force: true)
        } else {
            originals = current.originals
        }
        fitContent(reset: false)
        dirty = true
        saveNow()
    }

    /// Put a picture in the middle of what you are looking at.
    func insertPicture(_ data: Data) {
        guard var d = doc, let image = UIImage(data: data) else { return }
        let maxSide: CGFloat = 1600
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let r = UIGraphicsImageRenderer(size: size)
        let small = r.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        let hasAlpha: Bool = {
            guard let a = image.cgImage?.alphaInfo else { return false }
            return a == .first || a == .last || a == .premultipliedFirst || a == .premultipliedLast
        }()
        guard let bytes = hasAlpha ? small.pngData() : small.jpegData(compressionQuality: 0.85) else { return }
        let src = (hasAlpha ? "data:image/png;base64," : "data:image/jpeg;base64,") + bytes.base64EncodedString()
        let z = max(canvas.zoomScale, 0.01)
        let visible = CGRect(x: canvas.contentOffset.x / z, y: canvas.contentOffset.y / z, width: canvas.bounds.width / z, height: canvas.bounds.height / z)
        let w = min(520, size.width, visible.width * 0.6)
        let h = w * size.height / size.width
        let item: JSON = .object(["id": .string(newId()), "x": .number(Double((visible.midX - w / 2).rounded())),
                                  "y": .number(Double((visible.midY - h / 2).rounded())), "w": .number(Double(w.rounded())),
                                  "h": .number(Double(h.rounded())), "r": 0, "back": false, "src": .string(src)])
        d.raw["images"] = .array(d.images + [item])
        let current = InkConvert.strokes(from: canvas.drawing, originals: originals, auto: auto)
        d.strokes = current.strokes
        originals = current.originals
        doc = d
        if let library { paper.build(doc: d, geometry: geometry ?? PageGeometry(doc: d, isPDFPage: false), store: library.store) }
        dirty = true
        saveNow()
    }

    // MARK: saving

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !loading else { return }
        dirty = true
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
    }

    func saveNow() {
        saveWork?.cancel(); saveWork = nil
        guard dirty, let library, var d = doc else { return }
        let saved = InkConvert.strokes(from: canvas.drawing, originals: originals, auto: auto)
        d.strokes = saved.strokes
        originals = saved.originals
        dirty = false
        // the file is written in the background; iOS is asked for time to finish if the app is closing
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(task) }
        doc = library.saveLocalInBackground(d) { [weak self] ok in
            if !ok { self?.dirty = true }
            self?.onSaved?()
            UIApplication.shared.endBackgroundTask(task)
        }
        updateAccessibility()
    }

    /// For VoiceOver and the automatic tests: how many strokes the page has.
    private func updateAccessibility() {
        accessibilityValue = "\(canvas.drawing.strokes.count) strokes"
    }

    // MARK: zoom and scroll

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        paper.transform = CGAffineTransform(scaleX: canvas.zoomScale, y: canvas.zoomScale)
        let pct = Int((canvas.zoomScale * 100).rounded())
        if editor?.zoomPercent != pct { editor?.zoomPercent = pct }
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        paper.setZoom(scale)
        remember()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { remember() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { if !decelerate { remember() } }

    private func remember() {
        guard let id = pageId else { return }
        Self.viewState[id] = (canvas.zoomScale, canvas.contentOffset)
    }
}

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
