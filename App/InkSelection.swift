import UIKit
import PencilKit
import ShadowCore

/// The selected ink while it moves: a picture of it that follows the finger, so nothing is drawn again until it is
/// put down. Highlighters are drawn as the page draws them (PencilKit keeps them almost invisible).
final class InkLiftView: UIView {
    private let picture = UIImageView()
    private var marks: [CAShapeLayer] = []
    /// where the strokes were when the picture was made, in page units
    private var area = CGRect.zero
    /// how many pixels one page unit has in the picture
    private(set) var sharpness: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        layer.anchorPoint = .zero
        addSubview(picture)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    struct Made { let image: UIImage; let area: CGRect; let sharpness: CGFloat; let marks: [HighlightPath] }

    /// Can run in the background.
    nonisolated static func make(_ strokes: [PKStroke], sharpness: CGFloat) -> Made {
        let drawing = PKDrawing(strokes: strokes)
        let b = drawing.bounds
        let marks = HighlightScan.paths(HighlightScan.markers(strokes))
        guard !strokes.isEmpty, !b.isNull, !b.isInfinite else {
            return Made(image: UIImage(), area: CGRect(x: 0, y: 0, width: 1, height: 1), sharpness: sharpness, marks: marks)
        }
        let area = b.insetBy(dx: -4, dy: -4)
        let scale = max(0.5, min(sharpness, 4096 / max(area.width, area.height, 1)))
        var image = UIImage()
        // ink colours exactly as they are, no automatic dark-mode change
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent { image = drawing.image(from: area, scale: scale) }
        return Made(image: image, area: area, sharpness: scale, marks: marks)
    }

    func set(_ m: Made) {
        area = m.area
        sharpness = m.sharpness
        picture.image = m.image
        picture.frame = CGRect(origin: .zero, size: area.size)
        marks.forEach { $0.removeFromSuperlayer() }
        marks = m.marks.map { h in
            let l = CAShapeLayer()
            l.path = h.path
            l.fillColor = nil
            l.strokeColor = h.color.withAlphaComponent(HighlightLayerView.alpha).cgColor
            l.lineWidth = h.width
            l.lineCap = .round
            l.lineJoin = .round
            l.frame = CGRect(x: -area.minX, y: -area.minY, width: 1, height: 1)
            layer.insertSublayer(l, at: 0)
            return l
        }
    }

    /// `t`: what happened to the ink since the picture was made; then the page's zoom and place on screen.
    func place(_ t: CGAffineTransform, zoom: CGFloat, offset: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = CGRect(origin: .zero, size: area.size)
        layer.position = .zero
        layer.setAffineTransform(CGAffineTransform(translationX: area.minX, y: area.minY)
            .concatenating(t)
            .concatenating(CGAffineTransform(scaleX: zoom, y: zoom))
            .concatenating(CGAffineTransform(translationX: -offset.x, y: -offset.y)))
        CATransaction.commit()
    }
}

/// The ink chosen with the lasso.
struct InkSelection {
    /// places in the drawing's list of strokes
    var indexes: [Int]
    var frame: SelectionFrame
    /// what happened to the ink since its picture (`InkLiftView`) was made
    var sincePicture = CGAffineTransform.identity
}

/// What the app puts on the clipboard, besides a picture or words for other apps.
enum Clip {
    static let ink = "app.shadownote.ink"
    static let part = "app.shadownote.part"

    static var hasSomething: Bool {
        let p = UIPasteboard.general
        return p.contains(pasteboardTypes: [ink, part, text]) || p.hasStrings || p.hasImages
    }

    /// text of our own, with nothing lost (HTML of a text box)
    static let text = "app.shadownote.text"
    /// the pictures that text names (their records)
    static let pictures = "app.shadownote.pictures"

    static var hasText: Bool { UIPasteboard.general.hasStrings || UIPasteboard.general.contains(pasteboardTypes: [text, "public.html"]) }

    /// For us, for other programs, and as plain words.
    static func setText(_ html: String, plain: String) { UIPasteboard.general.setItems([items(html, plain: plain)]) }

    static func items(_ html: String, plain: String) -> [String: Any] {
        let records = TextPictures.tags(html).compactMap { TextPictureStore.record($0.id) }
        let web = TextPictures.withSources(html) { TextPictureStore.source($0) }
        var item: [String: Any] = [text: Data(html.utf8), "public.html": Data(("<meta charset=\"utf-8\">" + PasteHTML.forOthers(web)).utf8)]
        if !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || records.isEmpty { item["public.utf8-plain-text"] = plain }
        if !records.isEmpty, let data = try? JSON.array(records).data() { item[pictures] = data }
        // a picture alone is one to other programs too
        if records.count == 1, item["public.utf8-plain-text"] == nil { item.merge(image(records[0])) { a, _ in a } }
        return item
    }

    /// A picture for other programs.
    static func image(_ o: JSON) -> [String: Any] {
        let src = o["src"]?.string ?? ""
        for (start, type) in [("data:image/png", "public.png"), ("data:image/jpeg", "public.jpeg")] where src.hasPrefix(start) {
            if let d = PictureCache.dataURL(src) { return [type: d] }
        }
        return [:]
    }

    static var hasPicture: Bool { let p = UIPasteboard.general; return p.hasImages || p.contains(pasteboardTypes: [part]) }

    /// Is a picture meant, not words? (One copied in a browser comes with its address.)
    static var meansPicture: Bool {
        let p = UIPasteboard.general
        if p.contains(pasteboardTypes: [text]) { return false }
        if let d = p.data(forPasteboardType: part) { return (try? JSON.parse(d))?["image"]?.object != nil }
        guard p.hasImages else { return false }
        let words = (p.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty || (words.hasPrefix("http") && !words.contains(" "))
    }

    /// The picture on the clipboard, under a new id.
    static func picture() -> JSON? {
        let p = UIPasteboard.general
        if let d = p.data(forPasteboardType: part), var m = (try? JSON.parse(d))?["image"]?.object {
            m["id"] = .string(newId())
            for k in ["in", "lock", "back"] { m.removeValue(forKey: k) }
            m["r"] = 0
            return .object(m)
        }
        return p.image.flatMap(PictureMaker.record)
    }

    /// Text of ours with its pictures as their own copies.
    private static func adopted(_ html: String) -> String {
        guard !TextPictures.tags(html).isEmpty else { return html }
        let given = UIPasteboard.general.data(forPasteboardType: pictures).flatMap { (try? JSON.parse($0))?.array } ?? []
        return TextPictureStore.adopt(html, given: given)
    }

    /// The pictures written into text from another program become ours.
    private static func taken(_ html: String) -> (html: String, ids: Set<String>) {
        var ids = Set<String>()
        let out = TextPictures.embedded(html) { src, said in
            guard let r = PictureCache.dataURL(src).flatMap(PictureMaker.record), let id = r["id"]?.string,
                  let w = r["w"]?.double, let h = r["h"]?.double else { return nil }
            TextPictureStore.remember(r)
            ids.insert(id)
            let s = TextPictures.firstSize(said ?? w, h * (said ?? w) / max(1, w), room: 620)
            return .init(id: id, w: s.w, h: s.h)
        }
        return (out, ids)
    }

    /// The words on the clipboard as the HTML of a text box: our own text as it is; formatted text; Markdown and LaTeX,
    /// as ChatGPT gives them; else plain words. `plain`: only the letters.
    static func html(plain only: Bool) -> String? {
        let p = UIPasteboard.general
        let words = p.string ?? ""
        if only { return words.isEmpty ? nil : Markdown.plainHTML(words) }
        if let d = p.data(forPasteboardType: text), let s = String(data: d, encoding: .utf8) { return adopted(s) }
        var web: String?
        if let d = p.data(forPasteboardType: "public.html") { web = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .utf16) }
        else { web = p.value(forPasteboardType: "public.html") as? String }
        if words.isEmpty, web == nil { return nil }
        let own = web.map(taken)
        return Markdown.pasted(text: words, html: own?.html, pictures: own?.ids ?? [])
    }
}

// MARK: - lasso: circle ink (or tap it), then move, resize, turn, recolour, cut, copy, paste, delete

extension PageCanvasHost {
    var hasInkSelection: Bool { inkSelection != nil }

    // MARK: choosing

    @objc func lassoPanned(_ g: UIPanGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began:
            deselectInk(); deselectPicture(); deselectBlock()
            editor?.activate(self)
            let t = g.translation(in: self)
            lassoPoints = [CGPoint(x: p.x - t.x, y: p.y - t.y), p]
            let l = CAShapeLayer()
            l.strokeColor = UIColor(Theme.accent).cgColor
            l.fillColor = UIColor(Theme.accent).withAlphaComponent(0.07).cgColor
            l.lineWidth = 2
            l.lineDashPattern = [7, 5]
            l.lineCap = .round
            l.lineJoin = .round
            l.actions = ["path": NSNull()]
            lassoLine?.removeFromSuperlayer()
            layer.addSublayer(l)
            lassoLine = l
            drawLasso()
        case .changed:
            if let last = lassoPoints.last, hypot(last.x - p.x, last.y - p.y) < 2 { return }
            lassoPoints.append(p)
            drawLasso()
        case .ended:
            let loop = lassoPoints.map { q -> InkShapes.P in
                let a = pagePoint(q)
                return InkShapes.P(Double(a.x), Double(a.y))
            }
            clearLasso()
            chooseInside(loop)
        default:
            clearLasso()
        }
    }

    private func drawLasso() {
        let path = CGMutablePath()
        path.addLines(between: lassoPoints)
        lassoLine?.path = path
    }

    func clearLasso() {
        lassoLine?.removeFromSuperlayer()
        lassoLine = nil
        lassoPoints = []
    }

    /// The points of every stroke you can see, in page units (parts the eraser took away do not count).
    private func visiblePoints(_ strokes: [PKStroke]) -> [[InkShapes.P]] {
        strokes.map { s in
            guard let m = s.mask else { return points(of: s) }
            return s.path.interpolatedPoints(by: .distance(4)).compactMap { p in
                guard m.contains(p.location) else { return nil }
                let l = p.location.applying(s.transform)
                return InkShapes.P(Double(l.x), Double(l.y))
            }
        }
    }

    private func chooseInside(_ loop: [InkShapes.P]) {
        let hit = Perf.measure("lasso: choose") { InkShapes.lassoed(by: loop, strokes: visiblePoints(canvas.drawing.strokes)) }
        if !hit.isEmpty { selectInk(hit); return }
        // no ink inside: a picture, template or text box whose middle is inside
        if let id = doc?.blocks.compactMap({ $0["id"]?.string }).last(where: { id in
            guard let f = paper.blockFrames.last(where: { $0.id == id })?.frame else { return false }
            return InkShapes.contains(loop, Double(f.midX), Double(f.midY))
        }) { selectBlock(id); return }
        if let id = doc?.images.last(where: { let b = PictureBox($0); return TextPictures.box($0) == nil && InkShapes.contains(loop, b.cx, b.cy) })?["id"]?.string {
            selectPicture(id)
        }
    }

    /// A tap with the lasso: the stroke, text or picture under it; on an empty place it lets go, or offers Paste.
    func lassoTapped(_ loc: CGPoint) {
        let p = pagePoint(loc)
        let had = inkSelection != nil || selectedPicture != nil || selectedBlock != nil
        deselectInk()
        let reach = 14 / Double(max(canvas.zoomScale, 0.01))
        if let i = InkShapes.nearest(Double(p.x), Double(p.y), strokes: visiblePoints(canvas.drawing.strokes), reach: reach) {
            deselectPicture(); deselectBlock()
            selectInk([i])
        } else if let id = paper.blockAt(p) {
            selectBlock(id)
        } else if let id = pictureAt(p) {
            selectPicture(id)
        } else {
            deselectPicture(); deselectBlock()
            if !had, Clip.hasSomething { showPageMenu(at: loc) }
        }
    }

    func selectInk(_ indexes: [Int]) {
        let all = canvas.drawing.strokes
        let list = indexes.filter { $0 < all.count }
        guard !list.isEmpty else { return }
        deselectPicture(); deselectBlock()
        inkLift?.removeFromSuperview()
        inkLift = nil
        inkSelection = InkSelection(indexes: list, frame: inkFrame(around: list.map { all[$0] }))
        inkBox.isHidden = false
        bringSubviewToFront(inkBox)
        if !ruler.isHidden { bringSubviewToFront(ruler) }
        layoutInkBox()
        editor?.activate(self)
        prepareLift(list.map { all[$0] })
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func inkFrame(around strokes: [PKStroke]) -> SelectionFrame {
        var r = CGRect.null
        for (s, pts) in zip(strokes, visiblePoints(strokes)) where !pts.isEmpty {
            let b = InkShapes.bounds(pts), w = medianWidth(s) / 2
            r = r.union(CGRect(x: b.minX, y: b.minY, width: b.maxX - b.minX, height: b.maxY - b.minY).insetBy(dx: -w, dy: -w))
        }
        if r.isNull { r = strokes.reduce(CGRect.null) { $0.union($1.renderBounds) } }
        return SelectionFrame(minX: Double(r.minX), minY: Double(r.minY), maxX: Double(r.maxX), maxY: Double(r.maxY))
    }

    func deselectInk() {
        guard inkSelection != nil else { return }
        dropLift()
        inkSelection = nil
        liveFrame = nil
        inkBox.isHidden = true
        liftToken += 1
        inkLift?.removeFromSuperview()
        inkLift = nil
    }

    func layoutInkBox() {
        guard let sel = inkSelection else { return }
        let f = liveFrame ?? sel.frame
        let z = Double(max(canvas.zoomScale, 0.01))
        let knob = f.rotateHandle(distance: 40 / z)
        inkBox.frame = bounds
        inkBox.show(corners: f.corners(room: 9 / z).map { screenPoint($0.0, $0.1) }, knob: screenPoint(knob.0, knob.1), locked: false)
        if let lift = inkLift, !lift.isHidden {
            lift.place(sel.sincePicture.concatenating(f.transform(from: sel.frame)), zoom: canvas.zoomScale, offset: canvas.contentOffset)
        }
    }

    // MARK: moving

    private var sharpness: CGFloat { canvas.zoomScale * (window?.screen.scale ?? 2) }

    /// The picture that will follow the finger is made in the background as soon as something is chosen.
    private func prepareLift(_ strokes: [PKStroke]) {
        liftToken += 1
        let token = liftToken, k = sharpness
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let made = InkLiftView.make(strokes, sharpness: k)
            DispatchQueue.main.async {
                guard let self, self.liftToken == token, self.inkSelection != nil, self.inkLift == nil else { return }
                self.putLift(made)
            }
        }
    }

    private func putLift(_ made: InkLiftView.Made) {
        let v = inkLift ?? InkLiftView(frame: .zero)
        v.isHidden = true
        v.set(made)
        if v.superview == nil { insertSubview(v, aboveSubview: canvas) }
        inkLift = v
        inkSelection?.sincePicture = .identity
    }

    /// The selected ink leaves the page and its picture takes its place.
    private func lift() {
        guard let sel = inkSelection, !inkLifted else { return }
        let all = canvas.drawing.strokes
        let grown = sqrt(abs(sel.sincePicture.a * sel.sincePicture.d - sel.sincePicture.b * sel.sincePicture.c))
        if inkLift == nil || sharpness * grown > (inkLift?.sharpness ?? 0) * 1.7 {
            liftToken += 1
            putLift(Perf.measure("lasso: picture") { InkLiftView.make(sel.indexes.map { all[$0] }, sharpness: sharpness) })
        }
        liftToken += 1
        inkLift?.isHidden = false
        inkLifted = true
        let gone = Set(sel.indexes)
        let rest = all.enumerated().filter { !gone.contains($0.offset) }.map(\.element)
        // `lastDrawing` stays the whole page: saving in the meantime uses it
        lastDrawing = canvas.drawing
        lastStrokeCount = all.count
        canvas.drawing = PKDrawing(strokes: rest)
        refreshHighlights(strokes: rest)
        layoutInkBox()
    }

    /// Put lifted ink back where it was.
    func dropLift() {
        guard inkLifted else { return }
        canvas.drawing = lastDrawing
        inkLifted = false
        liveFrame = nil
        refreshHighlights()
        inkLift?.isHidden = true
    }

    /// The ink's new place becomes part of the page (one step for Undo).
    private func putDown(_ f: SelectionFrame, name: String) {
        guard var sel = inkSelection else { return }
        let before = inkLifted ? lastDrawing : canvas.drawing
        let t = f.transform(from: sel.frame)
        var strokes = before.strokes
        Perf.measure("lasso: put down") {
            for i in sel.indexes { strokes[i] = InkConvert.moved(strokes[i], by: t) }
            inkLifted = false
            sel.sincePicture = sel.sincePicture.concatenating(t)
            sel.frame = f
            liveFrame = nil
            let lift = inkLift
            inkSelection = nil // the page changes: `replaceDrawing` would let go of the selection
            replaceDrawing(PKDrawing(strokes: strokes), undoTo: before, name: name)
            inkSelection = sel
            inkLift = lift
        }
        layoutInkBox()
        // PencilKit draws the page a moment later; until then the picture stays
        liftToken += 1
        let token = liftToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.liftToken == token, !self.inkLifted else { return }
            self.inkLift?.isHidden = true
        }
    }

    func inkDragged(_ kind: PictureSelectionView.Drag, from a: CGPoint, to b: CGPoint, state: UIGestureRecognizer.State) {
        guard let sel = inkSelection else { return }
        let p0 = pagePoint(a), p = pagePoint(b)
        let from = (Double(p0.x), Double(p0.y)), to = (Double(p.x), Double(p.y))
        let f: SelectionFrame, name: String
        switch kind {
        case .move: f = sel.frame.moved(dx: to.0 - from.0, dy: to.1 - from.1); name = "Move ink"
        case .corner(let c): f = sel.frame.resized(corner: c, from: from, to: to); name = "Resize ink"
        case .rotate: f = sel.frame.rotated(from: from, to: to); name = "Turn ink"
        }
        follow(f, state: state, name: name)
    }

    func inkPinched(_ k: CGFloat, turn: CGFloat, move: CGPoint, state: UIGestureRecognizer.State) {
        guard let sel = inkSelection else { return }
        let z = Double(max(canvas.zoomScale, 0.01))
        follow(sel.frame.pinched(scale: Double(k), turn: Double(turn), dx: Double(move.x) / z, dy: Double(move.y) / z), state: state, name: "Resize ink")
    }

    private func follow(_ f: SelectionFrame, state: UIGestureRecognizer.State, name: String) {
        switch state {
        case .began, .changed:
            lift()
            liveFrame = f
            layoutInkBox()
        case .ended:
            lift()
            putDown(f, name: name)
        default:
            dropLift()
            layoutInkBox()
        }
    }

    // MARK: colour and thickness

    /// Give the selected ink another colour or thickness. False when nothing is selected, or it already looks so.
    func restyleInk(color name: String? = nil, size: Int? = nil) -> Bool {
        guard let sel = inkSelection else { return false }
        dropLift()
        let before = canvas.drawing
        var strokes = before.strokes
        let c = name.map { color($0) }
        var changed = false
        for i in sel.indexes {
            let s = strokes[i]
            let marker = s.ink.inkType == .marker
            // "auto" is ink for writing: a highlighter keeps its colour
            let c = marker && name == "auto" ? nil : c
            let width = size.map { PenSizes.of(highlighter: marker)[$0] }
            let otherColour = c.map { InkConvert.hex($0) != InkConvert.hex(s.ink.color) } ?? false
            let otherWidth = width.map { abs($0 - Double(medianWidth(s))) > 0.05 } ?? false
            guard otherColour || otherWidth else { continue }
            strokes[i] = InkConvert.restyled(s, color: c, width: width.map { CGFloat($0) })
            changed = true
        }
        guard changed else { return false }
        replaceDrawing(PKDrawing(strokes: strokes), undoTo: before, name: c != nil ? "Change colour" : "Change thickness")
        reselect(sel, strokes: strokes)
        return true
    }

    /// After a change that left the ink in its place: the same ink stays chosen, in the same frame.
    private func reselect(_ sel: InkSelection, strokes: [PKStroke]) {
        selectInk(sel.indexes)
        inkSelection?.frame = sel.frame
        layoutInkBox()
    }

    // MARK: buttons

    func inkAction(_ a: PictureSelectionView.Action) {
        guard let sel = inkSelection else { return }
        dropLift()
        let before = canvas.drawing
        let all = before.strokes
        switch a {
        case .done: deselectInk()
        case .copy:
            copyInk(sel.indexes.map { all[$0] })
            editor?.notice = "Copied"
        case .cut:
            copyInk(sel.indexes.map { all[$0] })
            deleteInk(sel, name: "Cut")
        case .delete:
            deleteInk(sel, name: "Delete ink")
            editor?.notice = "Deleted — Undo brings it back"
        case .paste: pasteAnything(at: nil)
        case .duplicate:
            let d = 24 / max(canvas.zoomScale, 0.01)
            addInk(sel.indexes.map { InkConvert.moved(all[$0], by: CGAffineTransform(translationX: d, y: d)) }, name: "Duplicate")
        case .rotateLeft, .rotateRight:
            putDown(sel.frame.turned(by: a == .rotateLeft ? -90 : 90), name: "Turn ink")
        case .color(let c): _ = restyleInk(color: c)
        case .size(let i): _ = restyleInk(size: i)
        default: break
        }
    }

    private func deleteInk(_ sel: InkSelection, name: String) {
        let gone = Set(sel.indexes)
        let before = canvas.drawing
        deselectInk()
        replaceDrawing(PKDrawing(strokes: before.strokes.enumerated().filter { !gone.contains($0.offset) }.map(\.element)), undoTo: before, name: name)
    }

    /// New ink on top of the page, chosen so it can be moved at once.
    private func addInk(_ new: [PKStroke], name: String) {
        guard !new.isEmpty else { return }
        deselectInk()
        let before = canvas.drawing
        let old = before.strokes
        replaceDrawing(PKDrawing(strokes: old + new), undoTo: before, name: name)
        editor?.select(.lasso)
        selectInk(Array(old.count..<(old.count + new.count)))
    }

    private func copyInk(_ strokes: [PKStroke]) {
        // saved strokes, so ink in the paper's colour follows the page it is pasted on
        let saved = strokes.flatMap { InkConvert.webStrokes($0, auto: auto) }
        var item: [String: Any] = [:]
        if let data = try? JSON.array(saved.map(\.json)).data() { item[Clip.ink] = data }
        // a picture for other apps
        let writing = strokes.filter { $0.ink.inkType != .marker }
        if !writing.isEmpty, let png = InkLiftView.make(writing, sharpness: 2).image.pngData() { item["public.png"] = png }
        UIPasteboard.general.setItems([item])
    }

    /// Copy a picture, template, text box or link.
    func copyPart(_ o: JSON, image: Bool) {
        var item: [String: Any] = [:]
        if let data = try? JSON.object([image ? "image" : "block": o]).data() { item[Clip.part] = data }
        if image {
            item.merge(Clip.image(o)) { a, _ in a }
        } else if let html = o["html"]?.string {
            item.merge(Clip.items(html, plain: RichText.plain(html: html))) { a, _ in a }
        }
        UIPasteboard.general.setItems([item])
        editor?.notice = "Copied"
    }

    // MARK: paste

    /// Paste what is on the clipboard: ink, a picture, a template, a link or words. `at`: where you pressed, in page
    /// units (nil: the middle of what you see).
    func pasteAnything(at spot: CGPoint?, plain: Bool = false) {
        guard let d = doc, !reading else { return }
        endTextEdit()
        let p = UIPasteboard.general
        let v = visibleRect
        let at = spot ?? CGPoint(x: v.midX, y: v.midY)
        if let data = p.data(forPasteboardType: Clip.ink), let list = (try? JSON.parse(data))?.array {
            let new = list.compactMap(Stroke.from).compactMap { InkConvert.pkStroke($0, auto: auto) }
            guard !new.isEmpty else { return }
            let f = inkFrame(around: new)
            addInk(new.map { InkConvert.moved($0, by: CGAffineTransform(translationX: at.x - f.cx, y: at.y - f.cy)) }, name: "Paste")
            return
        }
        if let data = p.data(forPasteboardType: Clip.part), let o = try? JSON.parse(data) {
            let id = newId()
            if var m = o["image"]?.object {
                let b = PictureBox(.object(m))
                m["id"] = .string(id)
                m["x"] = .number((Double(at.x) - b.w / 2).rounded()); m["y"] = .number((Double(at.y) - b.h / 2).rounded())
                m.removeValue(forKey: "lock")
                setImages(d.images + [.object(m)], undoTo: d.images, name: "Paste")
                saveNow()
                if editor?.tool != .lasso { editor?.select(.type) }
                selectPicture(id)
            } else if var m = o["block"]?.object {
                m["id"] = .string(id)
                let given = p.data(forPasteboardType: Clip.pictures).flatMap { (try? JSON.parse($0))?.array } ?? []
                if let html = m["html"]?.string { m["html"] = .string(TextPictureStore.adopt(html, given: given)) }
                m["x"] = .number(Double(at.x.rounded())); m["y"] = .number(Double(at.y.rounded()))
                m.removeValue(forKey: "lock")
                setBlocks(d.blocks + [.object(m)], undoTo: d.blocks, name: "Paste")
                saveNow()
                if editor?.tool != .lasso { editor?.select(.type) }
                selectBlock(id)
            }
            return
        }
        // words before pictures: a web page or a document often puts both there
        // (a picture copied in a browser comes with its address: then the picture is meant)
        if Clip.hasText, !Clip.meansPicture {
            let text = p.string ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("nlink:") { editor?.pasteLink(at: at); return }
            if let html = Clip.html(plain: plain), !html.isEmpty {
                editor?.select(.type)
                typeHere(at, html: html)
                return
            }
        }
        if p.hasImages, let image = p.image, let data = image.pngData() {
            insertPicture(data, at: at)
            return
        }
        editor?.notice = "Nothing to paste — copy something first"
    }

    // MARK: the page's own menu (Type: press and hold; lasso: tap an empty place)

    func showPageMenu(at loc: CGPoint) {
        menuSpot = pagePoint(loc)
        editor?.activate(self)
        pageMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: "page" as NSString, sourcePoint: loc))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        let spot = menuSpot
        let paste = UIAction(title: "Paste", image: UIImage(systemName: "doc.on.clipboard"),
                             attributes: Clip.hasSomething ? [] : .disabled) { [weak self] _ in self?.pasteAnything(at: spot) }
        let plain = UIAction(title: "Paste text only", image: UIImage(systemName: "doc.plaintext"),
                             attributes: Clip.hasText ? [] : .hidden) { [weak self] _ in self?.pasteAnything(at: spot, plain: true) }
        return UIMenu(children: [paste, plain])
    }
}
