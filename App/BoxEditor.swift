import UIKit
import ShadowCore

/// The view you type in. In a box with tables there is still only one: it moves to the text or the cell you tap.
final class TextBoxView: UITextView {
    weak var owner: BoxEditor?

    init() {
        let store = NSTextStorage(), manager = MathLayoutManager()
        let box = NSTextContainer(size: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        manager.usesFontLeading = false
        store.addLayoutManager(manager)
        manager.addTextContainer(box)
        super.init(frame: .zero, textContainer: box)
        backgroundColor = .clear
        isScrollEnabled = false
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        // code and LaTeX need the signs as they were typed
        smartQuotesType = .no
        smartDashesType = .no
        clipsToBounds = false
        accessibilityIdentifier = "textBox"
        accessibilityLabel = "Text box"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var undoManager: UndoManager? { owner?.steps ?? super.undoManager }

    override func copy(_ sender: Any?) { owner?.copySelection(cut: false) }
    override func cut(_ sender: Any?) { owner?.copySelection(cut: true) }
    override func paste(_ sender: Any?) { owner?.paste(plain: false) }
    override func pasteAndMatchStyle(_ sender: Any?) { owner?.paste(plain: true) }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if owner?.cells != nil {
            if action == #selector(copy(_:)) || action == #selector(cut(_:)) { return true }
        }
        if action == #selector(paste(_:)) { return Clip.hasText || Clip.hasPicture }
        return super.canPerformAction(action, withSender: sender)
    }

    override var keyCommands: [UIKeyCommand]? {
        // Tab alone comes as a letter, in its turn between the others (a key command would overtake them)
        let back = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(tabBack))
        back.wantsPriorityOverSystemBehavior = true
        return (super.keyCommands ?? []) + [back]
    }

    @objc private func tabBack() { owner?.tab(back: true) }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if markedTextRange == nil, let k = presses.first?.key, owner?.key(k) == true { return }
        super.pressesBegan(presses, with: event)
    }
}

/// Undo while you type: whole steps of our own, so tables, lists and formulas come back too.
final class TextSteps: UndoManager {
    weak var owner: BoxEditor?
    override var canUndo: Bool { MainActor.assumeIsolated { owner?.canUndo ?? false } }
    override var canRedo: Bool { MainActor.assumeIsolated { owner?.canRedo ?? false } }
    override func undo() { MainActor.assumeIsolated { owner?.undo() } }
    override func redo() { MainActor.assumeIsolated { owner?.redo() } }
}

/// A text box open for typing: its text and tables, the cursor's place, commands, undo. It sits over the page at the
/// box's place; `PageCanvasHost` moves and scales it.
@MainActor
final class BoxEditor: UIView, UITextViewDelegate {
    let words = TextBoxView()
    private let content = BoxContentView()
    private let chosen = UIView()
    private let handle = UIView()
    private var grips: [UIView] = []
    let steps = TextSteps()

    private(set) var parts: [HTML.Part]
    private(set) var spot = BoxSpot(part: 0, cell: nil)
    /// several cells (or one as a whole) chosen in the table the cursor is in
    private(set) var cells: HTMLTable.Range?
    /// something was changed since it was opened
    private(set) var changed = false
    /// the text or cell you are in was changed
    private var spotChanged = false
    private(set) var width: CGFloat
    private(set) var layout: BoxLayout
    private var frozen: [Int: [CGFloat]] = [:]
    let light: Bool
    private var zoom: CGFloat = 1
    private var ready = false
    /// words are being put in by the code, not typed
    private var busy = false

    /// its size changed
    var onSize: (() -> Void)?
    /// the cursor moved or the look at the cursor changed
    var onState: (() -> Void)?
    /// the line you type in should be in view
    var onCaret: (() -> Void)?
    var onNotice: ((String) -> Void)?
    var onEquation: ((EquationEdit) -> Void)?
    var onScroll: ((UIPanGestureRecognizer) -> Void)?
    /// the brush waits for a selection; called when it was used
    var painting: (() -> Bool)?
    var onPainted: (() -> Void)?
    /// something that is not text was pasted, or a link to a page
    var onPasteElse: (() -> Void)?
    var pageId: String?

    /// on a light page or a dark one, and the box's own sizes
    let look: BoxLook

    convenience init(html: String, width: CGFloat, light: Bool, direction: String?) {
        self.init(html: html, width: width, look: BoxLook(light: light), direction: direction)
    }

    init(html: String, width: CGFloat, look: BoxLook, direction: String?) {
        parts = HTML.parts(html)
        self.width = width
        self.look = look
        light = look.light
        layout = BoxLayout([.text("")], width: width, look: look)
        super.init(frame: CGRect(x: 0, y: 0, width: width, height: 28))
        layer.borderColor = PageTheme.guide.withAlphaComponent(0.85).cgColor
        layer.cornerRadius = 3
        content.editing = true
        addSubview(content)
        chosen.backgroundColor = layout.look.accent.withAlphaComponent(0.22)
        chosen.isUserInteractionEnabled = false
        chosen.isHidden = true
        steps.owner = self
        words.owner = self
        words.delegate = self
        addSubview(words)
        addSubview(chosen)
        handle.backgroundColor = .clear
        handle.isHidden = true
        handle.accessibilityIdentifier = "cellHandle"
        handle.isAccessibilityElement = true
        handle.accessibilityLabel = "Choose cells"
        let dot = UIView()
        dot.backgroundColor = layout.look.accent
        dot.layer.borderColor = UIColor.white.cgColor
        dot.isUserInteractionEnabled = false
        handle.addSubview(dot)
        addSubview(handle)
        let choose = UIPanGestureRecognizer(target: self, action: #selector(handleDragged(_:)))
        choose.maximumNumberOfTouches = 1
        handle.addGestureRecognizer(choose)

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        addGestureRecognizer(tap)
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrolled(_:)))
        scroll.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        scroll.maximumNumberOfTouches = 1
        scroll.delegate = self
        addGestureRecognizer(scroll)

        tidy()
        load(BoxSpot(part: parts.count - 1, cell: nil))
        if let direction, parts.count == 1, words.textStorage.length == 0 {
            var a = words.typingAttributes
            a[.snDir] = direction
            words.typingAttributes = RichText.styled(a, light: light)
        }
        ready = true
        relayout(redraw: true)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// There is always a line to type in after a table; pieces of text side by side are one.
    private func tidy() {
        var out: [HTML.Part] = []
        for p in parts {
            if case .text(let b) = p, case .text(let a)? = out.last { out[out.count - 1] = .text((a.isEmpty && !b.isEmpty ? "" : a) + b) } else { out.append(p) }
        }
        if out.isEmpty { out = [.text("")] }
        if case .table? = out.last { out.append(.text("")) }
        parts = out
    }

    // MARK: the place you type in

    private func place(_ s: BoxSpot) -> RichText.Place {
        guard let c = s.cell, let t = table(s.part), t.cells.indices.contains(c) else { return look.place() }
        return look.place(head: t.cells[c].head, right: t.rtl)
    }

    func table(_ part: Int) -> HTMLTable? {
        guard parts.indices.contains(part), case .table(let t) = parts[part] else { return nil }
        return t
    }
    /// The table the cursor is in.
    var table: HTMLTable? { spot.cell == nil ? nil : table(spot.part) }

    private func html(_ s: BoxSpot) -> String {
        guard parts.indices.contains(s.part) else { return "" }
        switch parts[s.part] {
        case .text(let h): return h
        case .table(let t): return s.cell.flatMap { t.cells.indices.contains($0) ? t.cells[$0].html : nil } ?? ""
        }
    }

    /// Put the text of a place in the view you type in.
    private func load(_ s: BoxSpot) {
        busy = true
        defer { busy = false }
        spot = s
        spotChanged = false
        let h = html(s), p = place(s)
        words.textStorage.setAttributedString(RichText.attributed(h, lightPage: light, place: p))
        var a = RichText.emptyLook(h, place: p)
        if words.textStorage.length > 0, !words.textStorage.string.hasSuffix("\n") { a = TextEdit.plain(words.textStorage.attributes(at: words.textStorage.length - 1, effectiveRange: nil)) }
        words.selectedRange = NSRange(location: words.textStorage.length, length: 0)
        words.typingAttributes = RichText.styled(a, light: light)
        tailHere = false
        keepTail()
    }

    /// The look of an empty last line, which has no letter to carry it: kept while the cursor is somewhere else.
    private var tail: [NSAttributedString.Key: Any] = [:]
    private var tailHere = false
    private var hasTail: Bool { words.textStorage.length == 0 || words.textStorage.string.hasSuffix("\n") }
    private func keepTail() {
        tailHere = hasTail && words.selectedRange == NSRange(location: words.textStorage.length, length: 0)
        if tailHere { tail = words.typingAttributes }
    }
    private var lastLine: [NSAttributedString.Key: Any] { hasTail && !tailHere && !tail.isEmpty ? tail : words.typingAttributes }

    /// Write what was typed back into its place.
    private func commit() {
        guard spotChanged, parts.indices.contains(spot.part) else { return }
        spotChanged = false
        let s = words.textStorage
        if let c = spot.cell {
            guard case .table(var t) = parts[spot.part] else { return }
            t.setHTML(RichText.html(from: s, typing: lastLine, keepEmpty: true, cell: true), at: c)
            parts[spot.part] = .table(t)
        } else {
            busy = true
            RichText.stamp(s)
            busy = false
            let only = parts.count == 1
            parts[spot.part] = .text(RichText.html(from: s, typing: lastLine, keepEmpty: !only))
        }
    }

    enum Cursor { case start, end, all, at(CGPoint) }

    /// Go to a text or a cell. `at`: a point in this view.
    func go(_ s: BoxSpot, _ cursor: Cursor, keepCells: Bool = false) {
        commit()
        frozen = [:]
        if !keepCells { cells = nil }
        load(s)
        relayout(redraw: true)
        // while you type in a cell the columns stay where they are
        if s.cell != nil, let t = layout.table(s.part) { frozen[s.part] = t.layout.widths }
        let n = words.textStorage.length
        let mk = RichText.markerLength(words.textStorage, line: (words.textStorage.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0)))
        switch cursor {
        case .start: words.selectedRange = NSRange(location: mk, length: 0)
        case .end: words.selectedRange = NSRange(location: n, length: 0)
        case .all: words.selectedRange = NSRange(location: mk, length: n - mk)
        case .at(let p):
            if let pos = words.closestPosition(to: words.convert(p, from: self)) { words.selectedTextRange = words.textRange(from: pos, to: pos) }
        }
        onState?()
        onCaret?()
    }

    /// The whole box as HTML; "" when nothing is left in it.
    func finish() -> String {
        commit()
        if parts.count == 1, case .text(let h) = parts[0] {
            return RichText.isBlank(RichText.attributed(h, lightPage: light)) && !h.contains("todo") ? "" : h
        }
        return parts.map { p -> String in
            switch p { case .text(let h): return h; case .table(let t): return t.html }
        }.joined()
    }

    // MARK: layout

    /// Lay the box out again around the text being typed.
    func relayout(redraw: Bool = false) {
        guard ready else { return }
        let old = layout
        let live: (CGFloat) -> CGFloat = { [words, look] w in max(look.floor, ceil(words.sizeThatFits(CGSize(width: max(8, w), height: .greatestFiniteMagnitude)).height)) }
        layout = BoxLayout(parts, width: width, look: look, live: spot, widths: frozen, liveHeight: live)
        let f = layout.frame(spot)
        let mine = CGRect(x: f.minX, y: f.minY, width: f.width, height: max(f.height, live(f.width)))
        if words.frame != mine { words.frame = mine }
        if redraw || !layout.sameShape(as: old) { content.show(layout); content.frame.origin = .zero }
        if bounds.size != CGSize(width: width, height: layout.height) {
            bounds = CGRect(x: 0, y: 0, width: width, height: layout.height)
            onSize?()
        }
        layoutTools()
    }

    func setZoom(_ z: CGFloat, sharpen: Bool) {
        zoom = max(z, 0.01)
        layer.borderWidth = 1.5 / zoom
        if sharpen {
            content.sharpen(zoom: zoom, near: nil)
            let s = PaperView.textScale(zoom, size: words.bounds.size)
            func walk(_ v: UIView) { v.contentScaleFactor = s; v.subviews.forEach(walk) }
            walk(words)
        }
        layoutTools()
    }

    func setWidth(_ w: CGFloat) {
        guard w != width else { return }
        width = w
        changed = true
        frozen = [:]
        relayout(redraw: true)
        if spot.cell != nil, let t = layout.table(spot.part) { frozen[spot.part] = t.layout.widths }
    }

    /// Room for the columns of its tables.
    private func widen() {
        let cols = parts.map { p -> Int in if case .table(let t) = p { return t.cols }; return 0 }.max() ?? 0
        setWidth(max(width, min(1100, CGFloat(cols) * 95)))
    }

    /// The chosen cells, the round handle at their corner, and the lines between columns you can drag.
    private func layoutTools() {
        guard spot.cell != nil, let t = layout.table(spot.part), let c = spot.cell, t.layout.table.cells.indices.contains(c) else {
            chosen.isHidden = true
            handle.isHidden = true
            grips.forEach { $0.removeFromSuperview() }
            grips = []
            return
        }
        let one = t.layout.table.cells[c]
        let r = cells ?? HTMLTable.Range(row: one.row, col: one.col, rows: one.rows, cols: one.cols)
        let f = t.layout.frame(r).offsetBy(dx: t.frame.minX, dy: t.frame.minY)
        chosen.isHidden = cells == nil
        chosen.frame = f
        handle.isHidden = false
        let size = 40 / zoom, dot = 13 / zoom
        // the corner where the table goes on: bottom left when it runs from the right
        handle.frame = CGRect(x: (t.layout.table.rtl ? f.minX : f.maxX) - size / 2, y: f.maxY - size / 2, width: size, height: size)
        if let d = handle.subviews.first {
            d.frame = CGRect(x: (size - dot) / 2, y: (size - dot) / 2, width: dot, height: dot)
            d.layer.cornerRadius = dot / 2
            d.layer.borderWidth = 1.5 / zoom
        }
        let n = t.layout.table.cols
        while grips.count > n { grips.removeLast().removeFromSuperview() }
        while grips.count < n {
            let g = UIView()
            g.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(columnDragged(_:))))
            insertSubview(g, belowSubview: handle)
            grips.append(g)
        }
        let wide = 22 / zoom
        for (k, g) in grips.enumerated() {
            let col = t.layout.frame(HTMLTable.Range(row: 0, col: k, rows: 1, cols: 1))
            // the last column's outer edge makes the box wider or narrower
            g.frame = CGRect(x: t.frame.minX + (t.layout.table.rtl ? col.minX : col.maxX) - wide / 2, y: t.frame.minY, width: wide, height: t.frame.height)
            g.isHidden = k == n - 1 && t.layout.table.rtl
        }
    }

    // MARK: touches

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard g.state == .ended else { return }
        let p = g.location(in: self)
        if let x = picture(at: p) {
            if x.spot != spot { go(x.spot, .start) }
            pick(x.id)
            words.becomeFirstResponder()
            return
        }
        if words.frame.insetBy(dx: -TableLayout.pad, dy: -TableLayout.pad).contains(p) {
            if cells != nil { cells = nil; layoutTools(); onState?() }
            tick(at: g.location(in: words))
            return
        }
        go(layout.spot(at: p), .at(p))
        if words.isFirstResponder == false { words.becomeFirstResponder() }
    }

    /// A tap on a to-do box ticks it; a tap on a formula opens it.
    private func tick(at p: CGPoint) {
        let s = words.textStorage
        guard s.length > 0 else { return }
        let m = words.layoutManager
        let i = m.characterIndexForGlyph(at: m.glyphIndex(for: p, in: words.textContainer))
        if i < s.length, let tex = s.attribute(.snMath, at: i, effectiveRange: nil) as? String {
            let box = m.boundingRect(forGlyphRange: m.glyphRange(forCharacterRange: NSRange(location: i, length: 1), actualCharacterRange: nil), in: words.textContainer)
            if box.insetBy(dx: -4, dy: -4).contains(p) {
                words.selectedRange = NSRange(location: i, length: 1)
                onEquation?(EquationEdit(tex: tex, own: s.attribute(.snMathDisplay, at: i, effectiveRange: nil) != nil, isNew: false))
                return
            }
        }
        for j in [i, i - 1, i - 2] where j >= 0 && j < s.length {
            guard let k0 = s.attribute(.snMarker, at: j, effectiveRange: nil) as? String, k0 == "todo0" || k0 == "todo1" else { continue }
            step()
            // the box itself, not the space after it
            var k = j
            if (s.string as NSString).character(at: k) == 0x00a0, k > 0 { k -= 1 }
            var a = s.attributes(at: k, effectiveRange: nil)
            let on = k0 == "todo0"
            a[.snMarker] = on ? "todo1" : "todo0"
            s.replaceCharacters(in: NSRange(location: k, length: 1), with: NSAttributedString(string: on ? "☑" : "☐", attributes: RichText.styled(a, light: light)))
            if k + 1 < s.length, s.attribute(.snMarker, at: k + 1, effectiveRange: nil) != nil {
                s.addAttribute(.snMarker, value: on ? "todo1" : "todo0", range: NSRange(location: k + 1, length: 1))
            }
            touched()
            return
        }
    }

    @objc private func scrolled(_ g: UIPanGestureRecognizer) { onScroll?(g) }

    @objc private func handleDragged(_ g: UIPanGestureRecognizer) {
        guard let c = spot.cell, let t = layout.table(spot.part) else { return }
        guard g.state == .began || g.state == .changed else { return }
        let p = g.location(in: self)
        let q = CGPoint(x: min(max(p.x - t.frame.minX, 1), t.frame.width - 1), y: min(max(p.y - t.frame.minY, 1), t.frame.height - 1))
        guard let i = t.layout.frames.firstIndex(where: { $0.contains(q) }) else { return }
        let a = t.layout.table.cells[c], b = t.layout.table.cells[i]
        let row = min(a.row, b.row), col = min(a.col, b.col)
        let r = t.layout.table.whole(.init(row: row, col: col, rows: max(a.row + a.rows, b.row + b.rows) - row, cols: max(a.col + a.cols, b.col + b.cols) - col))
        if r != cells { choose(r) }
    }

    private func choose(_ r: HTMLTable.Range) {
        cells = r
        words.selectedRange = NSRange(location: words.selectedRange.location, length: 0)
        layoutTools()
        onState?()
    }

    /// Dragging a finger up or down over the box scrolls the page (not while something is selected: its ends are being moved).
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard let pan = g as? UIPanGestureRecognizer, pan.view === self else { return true }
        let v = pan.velocity(in: self)
        return (words.selectedRange.length == 0 || picked != nil) && abs(v.y) > abs(v.x)
    }

    private var dragged: (widths: [CGFloat], box: CGFloat)?

    @objc private func columnDragged(_ g: UIPanGestureRecognizer) {
        guard let k = grips.firstIndex(where: { $0 === g.view }), let t = layout.table(spot.part), case .table(var made) = parts[spot.part] else { return }
        if g.state == .began {
            step()
            dragged = (t.layout.widths, width)
        }
        guard let d = dragged else { return }
        var w = d.widths
        let dx = g.translation(in: self).x * (made.rtl ? -1 : 1), least: CGFloat = 24
        if k + 1 < w.count {
            let move = min(max(dx, least - w[k]), w[k + 1] - least)
            w[k] += move
            w[k + 1] -= move
        } else {
            w[k] = max(least, w[k] + dx)
            width = min(1600, max(60, w.reduce(0, +)))
        }
        made.setShares(w.map(Double.init))
        parts[spot.part] = .table(made)
        frozen[spot.part] = nil
        changed = true
        relayout(redraw: true)
        if g.state == .ended || g.state == .cancelled {
            dragged = nil
            // from here on as wide as it is
            onState?()
        }
    }

    // MARK: undo

    private struct Step {
        var parts: [HTML.Part], spot: BoxSpot, text: NSAttributedString, typing: [NSAttributedString.Key: Any]
        var sel: NSRange, cells: HTMLTable.Range?, width: CGFloat, spotChanged: Bool
    }
    private var past: [Step] = [], future: [Step] = []
    private var typedAt = Date.distantPast
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    private var now: Step {
        Step(parts: parts, spot: spot, text: NSAttributedString(attributedString: words.textStorage), typing: words.typingAttributes,
             sel: words.selectedRange, cells: cells, width: width, spotChanged: spotChanged)
    }

    /// Remember how it is now, before a change. Letters typed one after the other are one step.
    private func step(typing: Bool = false) {
        let t = Date()
        defer { typedAt = typing ? t : .distantPast }
        if typing, t.timeIntervalSince(typedAt) < 1.2, !past.isEmpty { return }
        past.append(now)
        if past.count > 100 { past.removeFirst() }
        future = []
    }

    private func restore(_ s: Step) {
        busy = true
        parts = s.parts
        spot = s.spot
        cells = s.cells
        width = s.width
        words.textStorage.setAttributedString(s.text)
        words.selectedRange = s.sel
        words.typingAttributes = s.typing
        spotChanged = s.spotChanged
        busy = false
        keepTail()
        changed = true
        typedAt = .distantPast
        frozen = [:]
        relayout(redraw: true)
        if spot.cell != nil, let t = layout.table(spot.part) { frozen[spot.part] = t.layout.widths }
        showPicked()
        onState?()
        onCaret?()
    }

    /// nothing of its own to undo (true) or redo (false): the page's steps, as after a picture was moved into this box
    var onPageStep: ((Bool) -> Void)?
    func undo() { guard let s = past.popLast() else { onPageStep?(true); return }; future.append(now); restore(s) }
    func redo() { guard let s = future.popLast() else { onPageStep?(false); return }; past.append(now); restore(s) }

    // MARK: changing the text

    /// Change the text you are in as one undo step.
    private func edit(_ f: (inout TextEdit) -> Void) {
        step()
        change(f)
    }

    private func change(_ f: (inout TextEdit) -> Void) {
        var e = TextEdit(text: words.textStorage, sel: words.selectedRange, typing: words.typingAttributes, light: light)
        busy = true
        f(&e)
        words.selectedRange = e.sel
        words.typingAttributes = e.typing
        busy = false
        touched()
    }

    private func touched() {
        changed = true
        spotChanged = true
        keepTail()
        relayout()
        showPicked()
        onCaret?()
        onState?()
    }

    func textViewDidChange(_ textView: UITextView) {
        guard !busy else { return }
        if words.markedTextRange == nil {
            var e = TextEdit(text: words.textStorage, sel: words.selectedRange, typing: words.typingAttributes, light: light)
            busy = true
            let was = e.sel
            let made = e.formulaBehind()
            e.renumber()
            RichText.fitFormulas(words.textStorage, light: light)
            if made || e.sel != was { words.selectedRange = e.sel; words.typingAttributes = e.typing }
            busy = false
        }
        touched()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !busy else { return }
        // never type inside a bullet, number or to-do box, and never into a link or a formula
        let s = words.textStorage
        let sel = words.selectedRange
        let line = (s.string as NSString).paragraphRange(for: NSRange(location: min(sel.location, s.length), length: 0))
        let mk = RichText.markerLength(s, line: line)
        if mk > 0, sel.length == 0, sel.location < line.location + mk {
            words.selectedRange = NSRange(location: line.location + mk, length: 0)
            return
        }
        let t = words.typingAttributes, p = TextEdit.plain(t)
        if p.count != t.count { words.typingAttributes = RichText.styled(p, light: light) }
        // back on the empty last line
        if !tailHere, hasTail, !tail.isEmpty, sel == NSRange(location: s.length, length: 0) { words.typingAttributes = tail }
        keepTail()
        if sel.length > 0, cells != nil { cells = nil; layoutTools() }
        if painting?() == true { waitToPaint() }
        showPicked()
        onState?()
    }

    private var paintTimer: Timer?
    /// The selection grows while you drag: the brush paints when it has stood still for a moment.
    private func waitToPaint() {
        paintTimer?.invalidate()
        guard words.selectedRange.length > 0 else { return }
        paintTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.painting?() == true, self.words.selectedRange.length > 0 else { return }
                self.format(.pasteStyle)
                self.onPainted?()
            }
        }
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard !busy, words.markedTextRange == nil else { return true }
        // Delete with cells chosen empties them
        if text.isEmpty, let r = cells { clear(r); return false }
        if text.isEmpty, picked != nil { deletePicked(); return false }
        if cells != nil { cells = nil; layoutTools() }
        let s = words.textStorage
        let ns = s.string as NSString
        let line = ns.paragraphRange(for: NSRange(location: min(range.location, ns.length), length: 0))
        let mk = RichText.markerLength(s, line: line)
        var a = line.length > 0 && line.location < s.length ? s.attributes(at: line.location, effectiveRange: nil) : words.typingAttributes
        a = TextEdit.plain(a)
        let para = a[.snPara] as? String ?? "div"
        let isList = para == "ul" || para == "ol"

        // backspace into a bullet or a to-do box: the line leaves the list / loses the box
        if text.isEmpty, range.length > 0, mk > 0, range.location < line.location + mk, NSMaxRange(range) <= line.location + mk {
            edit { e in
                if isList { e.paragraphs([line]) { TextEdit.outdent(&$0) } } else {
                    e.text.replaceCharacters(in: NSRange(location: line.location, length: mk), with: "")
                    e.sel = NSRange(location: line.location, length: 0)
                }
            }
            return false
        }
        if text == "\t" { tab(back: false); return false }
        if text == "\n" { newLine(range, line: line, marker: mk, look: a, isList: isList); return false }
        step(typing: true)
        if text == " ", range.length == 0 {
            var took = false
            change { e in
                e.sel = range
                e.linkBehind()
                took = e.autoFormat()
            }
            return !took
        }
        // what is typed after a link, a formula or a box is plain
        let t = words.typingAttributes, p = TextEdit.plain(t)
        if p.count != t.count { words.typingAttributes = RichText.styled(p, light: light) }
        return true
    }

    private func newLine(_ range: NSRange, line: NSRange, marker mk: Int, look a: [NSAttributedString.Key: Any], isList: Bool) {
        // at the very start of a table that opens the box: a line above it
        if spot == BoxSpot(part: 0, cell: 0), range == NSRange(location: 0, length: 0) {
            step()
            commit()
            parts.insert(.text("<div dir=\"auto\"><br></div>"), at: 0)
            changed = true
            go(BoxSpot(part: 0, cell: nil), .start)
            return
        }
        var hasTodo = false
        for i in 0..<mk { if (words.textStorage.attribute(.snMarker, at: line.location + i, effectiveRange: nil) as? String)?.hasPrefix("todo") == true { hasTodo = true } }
        edit { e in
            e.sel = range
            e.linkBehind()
            // return on an empty list or to-do line ends the list
            if range.length == 0, mk > 0, e.content(line).length <= mk {
                if isList, !hasTodo { e.paragraphs([line]) { TextEdit.outdent(&$0) } } else { e.apply(.todo) }
                return
            }
            let heading = ["h1", "h2", "h3"].contains(a[.snPara] as? String ?? "")
            var next = TextEdit.plain(e.typing)
            for k in [NSAttributedString.Key.snPara, .snLevel, .snDir, .snAlign] { next[k] = a[k] }
            for k in [NSAttributedString.Key.snPid, .snCode] { next.removeValue(forKey: k) }
            if next[.snBg] as? String == "mark" { next.removeValue(forKey: .snBg) }
            // after a heading comes normal text
            if heading { next[.snPara] = "div"; next.removeValue(forKey: .snSize) }
            var br = a
            br.removeValue(forKey: .snPid)
            let ins = NSMutableAttributedString(string: "\n", attributes: e.look(br))
            if hasTodo {
                var m = next
                m[.snMarker] = "todo0"
                ins.append(NSAttributedString(string: RichText.todoOff, attributes: e.look(m)))
            }
            e.text.replaceCharacters(in: range, with: ins)
            e.sel = NSRange(location: range.location + ins.length, length: 0)
            // the words that went down to the new line are normal text too
            if heading {
                let rest = (e.text.string as NSString).paragraphRange(for: e.sel)
                if e.content(rest).length > 0 { e.paragraphs([rest]) { $0[.snPara] = "div" } }
            }
            e.typing = e.look(next)
            e.renumber()
            RichText.fitFormulas(e.text, light: light)
        }
    }

    // MARK: commands

    func format(_ c: TextCommand) {
        switch c {
        case .table(let t): table(t); return
        case .deleteTable: deleteTable(); return
        case .select(let what): select(what); return
        case .copyLink: copyLineLink(); return
        case .copyStyle:
            TextEdit(text: words.textStorage, sel: words.selectedRange, typing: words.typingAttributes, light: light).holdLook()
            return
        case .pasteStyle where TextEdit.held == nil: onNotice?("Copy a text style first (the brush, or Ctrl+Alt+C)"); return
        default: break
        }
        guard let r = cells, let part = Optional(spot.part), case .table(var t) = parts[part] else {
            if c == .indent || c == .outdent {
                let e = TextEdit(text: words.textStorage, sel: words.selectedRange, typing: words.typingAttributes, light: light)
                guard e.lines.contains(where: { ["ul", "ol"].contains(e.attributes($0)[.snPara] as? String ?? "") }) else {
                    onNotice?("Indent works on bullet and numbered lists")
                    return
                }
            }
            edit { $0.apply(c) }
            return
        }
        // all the chosen cells
        step()
        commit()
        if case .table(let fresh) = parts[part] { t = fresh }
        var on: Bool?
        for (i, cell) in t.cells.enumerated() where r.contains(cell) {
            let p = place(BoxSpot(part: part, cell: i))
            let text = NSMutableAttributedString(attributedString: RichText.attributed(cell.html, lightPage: light, place: p))
            var e = TextEdit(text: text, sel: NSRange(location: 0, length: text.length), typing: RichText.styled(RichText.emptyLook(cell.html, place: p), light: light), light: light)
            if on == nil {
                switch c {
                case .bold: on = !e.has(.snB)
                case .italic: on = !e.has(.snI)
                case .underline: on = !e.has(.snU)
                case .strike: on = !e.has(.snS)
                case .bullets, .numbers: on = !e.lines.allSatisfy { e.attributes($0)[.snPara] as? String == (c == .bullets ? "ul" : "ol") }
                default: break
                }
            }
            e.apply(c, on: on)
            t.setHTML(RichText.html(from: e.text, typing: e.typing, keepEmpty: true, cell: true), at: i)
        }
        parts[part] = .table(t)
        changed = true
        reload(cells: r)
    }

    /// Show the place you are in again after its table was changed.
    private func reload(cells r: HTMLTable.Range?) {
        let at = words.selectedRange
        let s = spot
        spotChanged = false
        cells = r
        frozen = [:]
        load(s)
        words.selectedRange = NSRange(location: min(at.location, words.textStorage.length), length: 0)
        relayout(redraw: true)
        if s.cell != nil, let t = layout.table(s.part) { frozen[s.part] = t.layout.widths }
        onState?()
    }

    private var hereRange: HTMLTable.Range? {
        guard let c = spot.cell, let t = table else { return nil }
        let one = t.cells[c]
        return cells ?? HTMLTable.Range(row: one.row, col: one.col, rows: one.rows, cols: one.cols)
    }

    private func table(_ c: HTMLTable.Command) {
        guard let r = hereRange, table != nil else { onNotice?("Put the cursor in a table first"); return }
        let before = now
        commit()
        guard case .table(var t) = parts[spot.part] else { return }
        guard let next = t.apply(c, to: r) else {
            onNotice?(c == .merge ? "Choose several cells first: drag the round handle at the corner of the cell" : "The table can't get any larger")
            return
        }
        past.append(before)
        future = []
        typedAt = .distantPast
        changed = true
        if t.rows == 0 || t.cols == 0 { removeTable(); return }
        parts[spot.part] = .table(t)
        let keep: Bool
        switch c {
        case .shade, .merge, .borders, .head, .even, .fit, .turn: keep = true
        default: keep = false
        }
        spot = BoxSpot(part: spot.part, cell: t.index(next.row, next.col) ?? 0)
        reload(cells: keep && c != .merge ? cells : nil)
        switch c { case .columnLeft, .columnRight, .split: widen(); default: break }
        onCaret?()
    }

    private func deleteTable() {
        guard table != nil else { return }
        step()
        commit()
        changed = true
        removeTable()
    }

    /// The text before and after it closes up.
    private func removeTable() {
        var p = spot.part
        spotChanged = false
        cells = nil
        parts.remove(at: p)
        if p > 0, parts.indices.contains(p), case .text = parts[p - 1], case .text(let after) = parts[p] {
            p -= 1
            if after.isEmpty { parts.remove(at: p + 1) }
        }
        tidy()
        go(BoxSpot(part: min(p, parts.count - 1), cell: table(min(p, parts.count - 1)) == nil ? nil : 0), .end)
    }

    private func select(_ what: TableSelection) {
        guard let r = hereRange, let t = table else { return }
        switch what {
        case .table: choose(.init(row: 0, col: 0, rows: t.rows, cols: t.cols))
        case .row: choose(t.whole(.init(row: r.row, col: 0, rows: r.rows, cols: t.cols)))
        case .column: choose(t.whole(.init(row: 0, col: r.col, rows: t.rows, cols: r.cols)))
        case .cell: choose(r)
        }
    }

    private func clear(_ r: HTMLTable.Range) {
        step()
        commit()
        guard case .table(var t) = parts[spot.part] else { return }
        for (i, c) in t.cells.enumerated() where r.contains(c) { t.setHTML("", at: i) }
        parts[spot.part] = .table(t)
        changed = true
        reload(cells: r)
    }

    /// A new table after the line the cursor is in (in place of an empty one); the cursor goes to its first cell.
    func insertTable(rows: Int, cols: Int) {
        if spot.cell != nil { onNotice?("The cursor is in a table already — tap outside it first"); return }
        step()
        let e = TextEdit(text: words.textStorage, sel: words.selectedRange, typing: words.typingAttributes, light: light)
        let line = e.lines.first ?? NSRange(location: 0, length: 0)
        let dir = e.attributes(line)[.snDir] as? String ?? "auto"
        let all = words.textStorage.string as NSString
        // by the line it is put in; an empty one goes by the words before it
        let rtl = dir == "rtl" || (dir == "auto" && (HTML.startsArabic(all.substring(with: line)) ?? HTML.mostlyArabic(all.substring(to: line.location))))
        insert([.table(HTMLTable(rows: rows, cols: cols, rtl: rtl))], cursorIn: true)
        widen()
    }

    /// Tables (and the text around them) into the text you are in, which is parted at the cursor's line.
    private func insert(_ new: [HTML.Part], cursorIn: Bool) {
        let e = TextEdit(text: words.textStorage, sel: words.selectedRange, typing: words.typingAttributes, light: light)
        if e.sel.length > 0 { e.text.replaceCharacters(in: e.sel, with: "") }
        busy = true
        RichText.stamp(words.textStorage)
        busy = false
        let s = words.textStorage
        let at = min(words.selectedRange.location, s.length)
        let line = (s.string as NSString).paragraphRange(for: NSRange(location: at, length: 0))
        let body = e.content(line)
        let empty = body.length == 0
        let head = s.attributedSubstring(from: NSRange(location: 0, length: empty ? line.location : NSMaxRange(body)))
        let from = NSMaxRange(line)
        let tail = s.attributedSubstring(from: NSRange(location: from, length: s.length - from))
        func write(_ t: NSAttributedString) -> String {
            var m = t
            // the break before the table is the table's own
            if t.string.hasSuffix("\n") { m = t.attributedSubstring(from: NSRange(location: 0, length: t.length - 1)) }
            return m.length == 0 && t.length == 0 ? "" : RichText.html(from: m, keepEmpty: true)
        }
        var made: [HTML.Part] = []
        let first = write(head)
        if !first.isEmpty { made.append(.text(first)) }
        let place = parts[..<spot.part].count + made.count
        made += new
        if tail.length > 0 { made.append(.text(RichText.html(from: tail, keepEmpty: true))) }
        spotChanged = false
        changed = true
        cells = nil
        parts.replaceSubrange(spot.part...spot.part, with: made)
        let count = new.count
        tidy()
        if cursorIn { go(BoxSpot(part: min(place, parts.count - 1), cell: table(min(place, parts.count - 1)) == nil ? nil : 0), .start) } else {
            let p = min(place + count - 1, parts.count - 1)
            if table(p) != nil, parts.indices.contains(p + 1) { go(BoxSpot(part: p + 1, cell: nil), .start) } else { go(BoxSpot(part: p, cell: nil), .end) }
        }
    }

    // MARK: formulas

    /// The formula that is selected or beside the cursor.
    func formulaAtCursor() -> EquationEdit? {
        let s = words.textStorage, sel = words.selectedRange
        for i in [sel.location, sel.location - 1] where i >= 0 && i < s.length {
            if let tex = s.attribute(.snMath, at: i, effectiveRange: nil) as? String {
                words.selectedRange = NSRange(location: i, length: 1)
                return EquationEdit(tex: tex, own: s.attribute(.snMathDisplay, at: i, effectiveRange: nil) != nil, isNew: false)
            }
        }
        return nil
    }

    func putEquation(_ q: EquationEdit) {
        let tex = q.tex.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        edit { e in
            let old = !q.isNew && e.sel.length == 1 && e.text.attribute(.snMath, at: e.sel.location, effectiveRange: nil) != nil
            guard !tex.isEmpty else { if old { e.put(NSAttributedString()) }; return }
            guard old else { e.putFormula(tex, own: q.own); return }
            var a = e.text.attributes(at: e.sel.location, effectiveRange: nil)
            let was = a[.snMathDisplay] != nil
            if q.own, !was { e.putFormula(tex, own: true); return }
            a[.snMath] = tex
            a[.snMathDisplay] = q.own ? true : nil
            e.put(NSAttributedString(string: "\u{fffc}", attributes: e.look(a)))
        }
    }

    // MARK: moving with keys

    /// Tab: the next cell (after the last one a new row); in lists one level more.
    func tab(back: Bool) {
        guard let c = spot.cell, let t = table else { format(back ? .outdent : .indent); return }
        let n = c + (back ? -1 : 1)
        if n < 0 { return }
        if n >= t.cells.count {
            cells = nil
            table(.rowBelow)
            if let t = table, let i = t.index(t.rows - 1, 0) { go(BoxSpot(part: spot.part, cell: i), .start) }
            return
        }
        go(BoxSpot(part: spot.part, cell: n), .all)
    }

    /// A key on a keyboard, whatever language it is in. True: it was a shortcut.
    func key(_ k: UIKey) -> Bool {
        let m = k.modifierFlags.intersection([.control, .command, .alternate, .shift])
        let main = m.contains(.control) || m.contains(.command), alt = m.contains(.alternate), shift = m.contains(.shift)
        let code = k.keyCode
        if !main, !alt {
            switch code {
            case .keyboardReturnOrEnter where shift, .keypadEnter where shift: edit { $0.put("\u{2028}") }; return true
            case .keyboardEscape: words.resignFirstResponder(); return true
            case .keyboardLeftArrow where !shift: return arrow(right: false)
            case .keyboardRightArrow where !shift: return arrow(right: true)
            case .keyboardUpArrow where !shift: return climb(up: true)
            case .keyboardDownArrow where !shift: return climb(up: false)
            default: return false
            }
        }
        if alt, !main, code == .keyboardEqualSign { onEquation?(formulaAtCursor() ?? EquationEdit()); return true }
        guard main else { return false }
        var c: TextCommand?
        switch (alt, shift, code) {
        case (true, false, .keyboardC):
            format(.copyStyle)
            onNotice?("Text style copied")
            return true
        case (true, false, .keyboardV): c = .pasteStyle
        case (true, false, .keyboard1): c = .paragraph("h1")
        case (true, false, .keyboard2): c = .paragraph("h2")
        case (true, false, .keyboard3): c = .paragraph("h3")
        case (true, false, .keyboard0): c = .paragraph("div")
        case (false, true, .keyboardV): paste(plain: true); return true
        case (false, true, .keyboardPeriod): c = .grow(1)
        case (false, true, .keyboardComma): c = .grow(-1)
        case (false, true, .keyboardH): c = .highlight("#fff3a3")
        case (false, false, .keyboardB): c = .bold
        case (false, false, .keyboardI): c = .italic
        case (false, false, .keyboardU): c = .underline
        case (false, false, .keyboardL): c = .align("left")
        case (false, false, .keyboardE): c = .align("center")
        case (false, false, .keyboardR): c = .align("right")
        case (false, false, .keyboardPeriod): c = .bullets
        case (false, false, .keyboardSlash): c = .numbers
        case (false, false, .keyboard1): c = .todo
        case (false, false, .keyboardReturnOrEnter) where spot.cell != nil: c = .table(.rowBelow)
        // the same with Ctrl, which iPadOS leaves alone
        case (false, false, .keyboardC) where m == .control: copySelection(cut: false); return true
        case (false, false, .keyboardX) where m == .control: copySelection(cut: true); return true
        case (false, false, .keyboardV) where m == .control: paste(plain: false); return true
        case (false, false, .keyboardZ) where m == .control: undo(); return true
        case (false, false, .keyboardY): redo(); return true
        case (false, false, .keyboardA) where m == .control: words.selectAll(nil); return true
        default: break
        }
        guard let c else { return false }
        format(c)
        return true
    }

    /// Does the line at the cursor run from the right?
    private var runsFromRight: Bool {
        let e = TextEdit(text: words.textStorage, sel: words.selectedRange, typing: words.typingAttributes, light: light)
        let line = e.lines.first ?? NSRange(location: 0, length: 0)
        switch e.attributes(line)[.snDir] as? String {
        case "rtl": return true
        case "ltr": return false
        default: return HTML.startsArabic((words.textStorage.string as NSString).substring(with: line)) ?? (table?.rtl ?? false)
        }
    }

    /// Out of a cell to the one seen beside it.
    private func arrow(right: Bool) -> Bool {
        guard let c = spot.cell, let t = table, words.selectedRange.length == 0 else { return false }
        let forward = right != runsFromRight
        guard words.selectedRange.location == (forward ? words.textStorage.length : 0), let n = t.neighbour(of: c, right: right) else { return false }
        go(BoxSpot(part: spot.part, cell: n), .start)
        // it comes in at the side it left the other cell
        if right == runsFromRight { words.selectedRange = NSRange(location: words.textStorage.length, length: 0) }
        return true
    }

    /// Up from the first line and down from the last one: the cell or text above or below.
    private func climb(up: Bool) -> Bool {
        guard parts.count > 1 || spot.cell != nil, words.selectedRange.length == 0, let pos = words.selectedTextRange?.start else { return false }
        let caret = words.caretRect(for: pos)
        guard up ? caret.midY < 30 : caret.midY > words.bounds.height - 30 else { return false }
        let p = convert(CGPoint(x: caret.midX, y: caret.midY), from: words)
        if let c = spot.cell, let t = table, let l = layout.table(spot.part) {
            let row = up ? t.cells[c].row - 1 : t.cells[c].row + t.cells[c].rows
            if row >= 0, row < t.rows {
                let q = l.layout.frames[c].midX
                let i = t.cells.indices.first { t.cells[$0].row <= row && row < t.cells[$0].row + t.cells[$0].rows && l.layout.frames[$0].minX <= q && q < l.layout.frames[$0].maxX }
                if let i { land(BoxSpot(part: spot.part, cell: i), x: p.x, up: up); return true }
            }
        }
        let n = spot.part + (up ? -1 : 1)
        guard parts.indices.contains(n) else { return false }
        var s = BoxSpot(part: n, cell: nil)
        if let l = layout.table(n) {
            let y = up ? l.frame.maxY - 2 : l.frame.minY + 2
            s = layout.spot(at: CGPoint(x: p.x, y: y))
        }
        land(s, x: p.x, up: up)
        return true
    }

    private func land(_ s: BoxSpot, x: CGFloat, up: Bool) {
        go(s, .start)
        go(s, .at(CGPoint(x: x, y: up ? words.frame.maxY - 8 : words.frame.minY + 8)))
    }

    // MARK: copy and paste

    /// The words you see selected, or the chosen cells.
    func copySelection(cut: Bool) {
        if let r = cells, table != nil {
            commit()
            guard let t = table else { return }
            let p = t.part(r)
            Clip.setText(p.html, plain: p.plainText())
            if cut { clear(r) }
            return
        }
        let sel = words.selectedRange
        guard sel.length > 0 else { return }
        let s = words.textStorage.attributedSubstring(from: sel)
        Clip.setText(PasteHTML.withoutIds(RichText.html(from: s, keepEmpty: true)), plain: RichText.plain(s))
        if cut { edit { $0.put(NSAttributedString()) } }
    }

    func paste(plain: Bool) {
        let p = UIPasteboard.general
        // a picture alone goes in as one
        if !plain, Clip.meansPicture, let r = Clip.picture() { putPicture(r); return }
        if !Clip.hasText { onPasteElse?(); return }
        if p.string?.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("nlink:") == true { onPasteElse?(); return }
        guard let html = Clip.html(plain: plain), !html.isEmpty else { return }
        put(html: html)
        fitPictures()
    }

    /// The first words of a new box (pasted on the page).
    func fill(html: String) { put(html: html); fitPictures() }

    // MARK: pictures

    /// The pictures of the box and where they are (in this view).
    var pictures: [(id: String, spot: BoxSpot, rect: CGRect)] {
        let mine = words.layoutManager.pictureRects.map { (id: $0.id, spot: spot, rect: $0.rect.offsetBy(dx: words.frame.minX, dy: words.frame.minY)) }
        return layout.pictures + mine
    }

    /// The picture at a point (one whose data is missing only keeps its room).
    func picture(at p: CGPoint) -> (id: String, spot: BoxSpot, rect: CGRect)? {
        pictures.first { $0.rect.contains(p) && TextPictureStore.record($0.id) != nil }
    }

    /// Touches on a picture are ours, not the text's (whose tap would move the cursor).
    override func hitTest(_ p: CGPoint, with event: UIEvent?) -> UIView? {
        guard let v = super.hitTest(p, with: event) else { return nil }
        return v.isDescendant(of: words) && picture(at: p) != nil ? self : v
    }

    /// The picture that is selected, like a letter is.
    var picked: (tag: TextPictures.Tag, index: Int, rect: CGRect)? {
        let r = words.selectedRange
        guard r.length == 1, cells == nil else { return nil }
        let e = TextEdit(text: words.textStorage, sel: r, typing: [:], light: light)
        guard let t = e.tag(at: r.location), TextPictureStore.record(t.id) != nil else { return nil }
        words.layoutManager.ensureLayout(for: words.textContainer)
        return (t, r.location, words.layoutManager.attachmentRect(at: r.location).offsetBy(dx: words.frame.minX, dy: words.frame.minY))
    }

    /// Select a picture of this box.
    func pick(_ id: String) {
        func find() -> Int? { words.layoutManager.pictureRects.first { $0.id == id }?.index }
        if find() == nil, let s = pictures.first(where: { $0.id == id })?.spot { go(s, .start) }
        guard let i = find() else { return }
        cells = nil
        words.selectedRange = NSRange(location: i, length: 1)
        keepTail()
        showPicked()
        layoutTools()
        onState?()
    }

    private var hidesSelection = false
    /// A selected picture has a frame of its own instead of the text's selection.
    private func showPicked() {
        let on = picked != nil
        guard on != hidesSelection else { return }
        hidesSelection = on
        words.tintColor = on ? .clear : nil
    }

    /// The room for a picture in the line you are in.
    private var room: CGFloat {
        let e = TextEdit(text: words.textStorage, sel: words.selectedRange, typing: words.typingAttributes, light: light)
        let p = e.lines.first.flatMap { e.attributes($0)[.paragraphStyle] as? NSParagraphStyle }
        return max(24, layout.frame(spot).width - (p?.headIndent ?? 0))
    }

    /// A new picture where the cursor is.
    func putPicture(_ record: JSON, size: TextPictures.Tag? = nil) {
        guard let id = record["id"]?.string else { return }
        TextPictureStore.remember(record)
        let w = size?.w ?? record["w"]?.double ?? 100, h = size?.h ?? record["h"]?.double ?? 100
        step()
        // a box that begins with a picture has room for it and for words
        if parts.count == 1, spot.cell == nil, words.textStorage.length == 0 { width = max(width, 460, CGFloat(min(w, 620))) }
        relayout()
        let s = size == nil ? TextPictures.firstSize(w, h, room: Double(room)) : (w: w, h: h)
        change { $0.putPicture(.init(id: id, w: s.w, h: s.h)) }
    }

    /// Pasted text can bring pictures larger than a cell of a table.
    private func fitPictures() {
        guard spot.cell != nil else { return }
        let most = Double(room), s = words.textStorage
        var large: [(NSRange, Double, Double)] = []
        s.enumerateAttribute(.snPicW, in: NSRange(location: 0, length: s.length), options: []) { v, r, _ in
            if let w = v as? Double, w > most, let h = s.attribute(.snPicH, at: r.location, effectiveRange: nil) as? Double { large.append((r, most.rounded(.down), max(1, (h * most / w).rounded()))) }
        }
        for (r, w, h) in large { resize(at: r.location, w, h) }
        if !large.isEmpty { touched() }
    }

    private func resize(at i: Int, _ w: Double, _ h: Double) {
        let s = words.textStorage
        var a = s.attributes(at: i, effectiveRange: nil)
        a[.snPicW] = w
        a[.snPicH] = h
        let sel = words.selectedRange
        busy = true
        s.setAttributes(RichText.styled(a, light: light), range: NSRange(location: i, length: 1))
        RichText.fitFormulas(s, light: light)
        if words.selectedRange != sel { words.selectedRange = sel }
        busy = false
    }

    private var sizing: (rect: CGRect, width: CGFloat)?

    /// A corner of the selected picture is dragged (by this much since it was touched): one undo step, however long.
    func sizePicked(corner: Int, dx: CGFloat, dy: CGFloat, state: UIGestureRecognizer.State) {
        guard let p = picked else { return }
        if state == .began { sizing = (p.rect, width); return }
        guard let was = sizing else { return }
        let size = TextPictures.resized(Double(was.rect.width), Double(was.rect.height), corner: corner, dx: Double(dx), dy: Double(dy),
                                        most: spot.cell == nil ? 2400 : Double(room))
        if size.w != p.tag.w || size.h != p.tag.h {
            if !sizeStep { step(); sizeStep = true }
            // a box grows with a picture larger than itself; a cell of a table does not
            if spot.cell == nil { width = max(was.width, CGFloat(size.w)) }
            resize(at: p.index, size.w, size.h)
            touched()
        }
        if state != .changed { sizing = nil; sizeStep = false }
    }
    private var sizeStep = false

    func deletePicked() {
        guard let p = picked else { return }
        edit { $0.takePicture(at: p.index) }
    }

    /// Between which two lines something dropped here goes (`mark`: the line that shows it, in this view).
    func gap(at p: CGPoint) -> (spot: BoxSpot, line: Int, after: Bool, mark: CGRect) { layout.gap(at: p, live: spot, words.layoutManager) }

    /// A new picture dropped between two lines.
    func dropPicture(_ record: JSON, at p: CGPoint) {
        guard let id = record["id"]?.string else { return }
        TextPictureStore.remember(record)
        let g = gap(at: p)
        if g.spot != spot { go(g.spot, .end) }
        let s = TextPictures.firstSize(record["w"]?.double ?? 100, record["h"]?.double ?? 100, room: Double(room))
        edit { $0.setPicture(.init(id: id, w: s.w, h: s.h), line: g.line, after: g.after, align: nil) }
        pick(id)
    }

    /// A picture that is on the page already, put between two lines.
    func setPicture(_ t: TextPictures.Tag, at p: CGPoint, align: String?) {
        let g = gap(at: p)
        if g.spot != spot { go(g.spot, .end) }
        var t = t
        if spot.cell != nil, t.w > Double(room) { t.h = max(1, (t.h * Double(room) / t.w).rounded()); t.w = Double(room).rounded(.down) }
        edit { $0.setPicture(t, line: g.line, after: g.after, align: align) }
        pick(t.id)
    }

    /// The selected picture to another place in this box: one step.
    func movePicked(to p: CGPoint) {
        guard let x = picked else { return }
        let g = gap(at: p)
        if g.spot == spot {
            step()
            var moved = false
            change { moved = $0.movePicture(at: x.index, line: g.line, after: g.after) }
            if !moved { past.removeLast() }
        } else {
            step()
            let align = pickedAlign
            change { $0.takePicture(at: x.index) }
            go(g.spot, .end)
            var t = x.tag
            if spot.cell != nil, t.w > Double(room) { t.h = max(1, (t.h * Double(room) / t.w).rounded()); t.w = Double(room).rounded(.down) }
            change { $0.setPicture(t, line: g.line, after: g.after, align: align) }
        }
        pick(x.tag.id)
    }

    /// The side chosen for the selected picture, when it has its line to itself.
    var pickedAlign: String? {
        guard let p = picked else { return nil }
        let e = TextEdit(text: words.textStorage, sel: words.selectedRange, typing: [:], light: light)
        guard let l = e.lines.first, e.content(l).length == 1 else { return nil }
        return e.text.attribute(.snAlign, at: p.index, effectiveRange: nil) as? String
    }

    /// HTML of our own kind where the cursor is.
    private func put(html: String) {
        if let t = TextPictures.only(html), let r = TextPictureStore.record(t.id) { putPicture(r, size: t); return }
        let new = HTML.parts(PasteHTML.withoutIds(html))
        let tables = new.contains { if case .table = $0 { return true }; return false }
        let here = place(spot)
        guard tables else { edit { $0.put(html: html, place: here) }; return }
        if spot.cell != nil {
            // cells into cells
            let only = new.compactMap { p -> HTMLTable? in if case .table(let t) = p { return t }; return nil }
            if new.count == 1, let t = only.first { fill(t); return }
            edit { e in
                for p in new {
                    switch p {
                    case .text(let h): e.put(html: h, place: here)
                    case .table(let t): e.put(html: Markdown.plainHTML(t.plainText()), place: here)
                    }
                }
            }
            return
        }
        step()
        insert(new, cursorIn: false)
        widen()
    }

    /// Pasted cells go into this one and those after it; the table grows when they need more room.
    private func fill(_ from: HTMLTable) {
        step()
        commit()
        guard let c = spot.cell, case .table(var t) = parts[spot.part] else { return }
        let a = t.cells[c]
        while t.rows < a.row + from.rows, t.apply(.rowBelow, to: .init(row: t.rows - 1, col: 0)) != nil {}
        while t.cols < a.col + from.cols, t.apply(t.rtl ? .columnLeft : .columnRight, to: .init(row: 0, col: t.cols - 1)) != nil {}
        for x in from.cells { if let i = t.index(a.row + x.row, a.col + x.col) { t.setHTML(x.html, at: i) } }
        parts[spot.part] = .table(t)
        spot = BoxSpot(part: spot.part, cell: t.index(a.row, a.col) ?? 0)
        changed = true
        reload(cells: nil)
        widen()
    }

    /// Words the app puts in (the date).
    func insert(words s: String) { edit { $0.put(s) } }

    func insertLink(tag: String, label: String) {
        edit { e in
            var a = TextEdit.plain(e.typing)
            let plain = e.look(a)
            a[.snLink] = tag
            let s = NSMutableAttributedString(string: label, attributes: e.look(a))
            s.append(NSAttributedString(string: " ", attributes: plain))
            e.put(s)
        }
    }

    /// Home › Copy link: a link to the line the cursor is in.
    private func copyLineLink() {
        guard let pageId else { return }
        let s = words.textStorage
        let e = TextEdit(text: s, sel: words.selectedRange, typing: words.typingAttributes, light: light)
        guard let line = e.lines.first, line.length > 0, line.location < s.length else {
            onNotice?("Put the cursor in a line with words first")
            return
        }
        var pid: String?
        s.enumerateAttribute(.snPid, in: line, options: []) { v, _, stop in if let v = v as? String { pid = v; stop.pointee = true } }
        let id = pid ?? newId()
        if pid == nil {
            busy = true
            s.addAttribute(.snPid, value: id, range: line)
            busy = false
            changed = true
            spotChanged = true
        }
        UIPasteboard.general.string = "nlink:\(pageId)/\(id)"
        onNotice?("Link to this line copied — Insert › Paste link puts it on any page")
    }

    // MARK: what the ribbon shows

    var state: TextState {
        let e = TextEdit(text: words.textStorage, sel: words.selectedRange, typing: words.typingAttributes, light: light)
        let a = e.firstLook
        var st = TextState(editing: true, bold: a[.snB] != nil, italic: a[.snI] != nil, underline: a[.snU] != nil, strike: a[.snS] != nil,
                           family: a[.snFamily] as? String ?? RichText.defaultFamily, size: TextEdit.size(a),
                           paragraph: a[.snPara] as? String ?? "div", direction: a[.snDir] as? String ?? "auto",
                           color: a[.snColor] as? String, highlight: a[.snBg] as? String)
        st.align = a[.snAlign] as? String
        if let t = table, let c = spot.cell, t.cells.indices.contains(c) {
            let one = t.cells[c]
            st.table = TableState(rtl: t.rtl, plain: t.plain, head: t.cells.first?.head ?? false, joined: one.rows > 1 || one.cols > 1,
                                  several: cells.map { r in t.cells.filter { r.contains($0) }.count > 1 } ?? false, shade: one.shade)
        }
        return st
    }

    /// Press and hold: the usual menu, with the table's and the formula's own commands.
    func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
        var more: [UIMenuElement] = []
        func act(_ title: String, _ symbol: String, _ f: @escaping (BoxEditor) -> Void) -> UIAction {
            UIAction(title: title, image: UIImage(systemName: symbol)) { [weak self] _ in if let self { f(self) } }
        }
        func cmd(_ title: String, _ symbol: String, _ c: HTMLTable.Command) -> UIAction { act(title, symbol) { $0.format(.table(c)) } }
        if spot.cell != nil {
            more.append(UIMenu(title: "Table", image: UIImage(systemName: "tablecells"), children: [
                UIMenu(title: "", options: .displayInline, children: [
                    cmd("Insert row above", "arrow.up.to.line", .rowAbove), cmd("Insert row below", "arrow.down.to.line", .rowBelow),
                    cmd("Insert column left", "arrow.left.to.line", .columnLeft), cmd("Insert column right", "arrow.right.to.line", .columnRight),
                ]),
                UIMenu(title: "", options: .displayInline, children: [cmd("Merge cells", "arrow.triangle.merge", .merge), cmd("Split cell", "square.split.2x1", .split)]),
                UIMenu(title: "", options: .displayInline, children: [
                    cmd("Delete rows", "minus.rectangle", .deleteRows), cmd("Delete columns", "minus.rectangle.portrait", .deleteColumns),
                    act("Delete table", "trash") { $0.format(.deleteTable) },
                ]),
            ]))
        }
        let s = words.textStorage
        if [range.location, range.location - 1].contains(where: { $0 >= 0 && $0 < s.length && s.attribute(.snMath, at: $0, effectiveRange: nil) != nil }) {
            more.append(act("Edit equation", "function") { b in if let e = b.formulaAtCursor() { b.onEquation?(e) } })
        }
        if Clip.hasText { more.append(act("Paste text only", "doc.plaintext") { $0.paste(plain: true) }) }
        return UIMenu(children: suggestedActions + more)
    }
}

extension BoxEditor: UIGestureRecognizerDelegate {
    nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        MainActor.assumeIsolated { g is UITapGestureRecognizer }
    }
}
