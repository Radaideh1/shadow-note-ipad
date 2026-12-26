import UIKit
import ShadowCore

// MARK: - formulas in the text

/// Keeps the place of a formula in a line; `MathLayoutManager` draws it, as shapes, so it is sharp at any zoom and in PDFs.
final class MathAttachment: NSTextAttachment {
    let formula: Tex.Formula
    private static let nothing = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }

    init(tex: String, display: Bool, size: CGFloat) {
        formula = Tex.layout(tex, size: size, display: display)
        super.init(data: nil, ofType: nil)
        image = Self.nothing
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Wider than the text box: made smaller, but never less than 40 %.
    func scale(room: CGFloat) -> CGFloat { room > 1 && formula.width + 2 > room ? max(0.4, room / (formula.width + 2)) : 1 }

    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect,
                                   glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
        let k = scale(room: lineFrag.width)
        return CGRect(x: 0, y: -formula.descent * k, width: (formula.width + 2) * k, height: formula.height * k)
    }
}

final class MathLayoutManager: NSLayoutManager {
    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let text = textStorage, let ctx = UIGraphicsGetCurrentContext() else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        text.enumerateAttribute(.attachment, in: chars, options: []) { v, r, _ in
            if let p = v as? PictureAttachment {
                let ink = text.attribute(.foregroundColor, at: r.location, effectiveRange: nil) as? UIColor ?? RichText.ink
                p.draw(in: attachmentRect(at: r.location).offsetBy(dx: origin.x, dy: origin.y), ink: ink, ctx: ctx)
                return
            }
            guard let m = v as? MathAttachment else { return }
            let g = glyphIndexForCharacter(at: r.location)
            let line = lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
            let at = location(forGlyphAt: g)
            let size = attachmentSize(forGlyphAt: g)
            guard size.width > 0 else { return }
            let color = text.attribute(.foregroundColor, at: r.location, effectiveRange: nil) as? UIColor ?? RichText.ink
            let k = size.width / (m.formula.width + 2)
            // (for an attachment the place is its bottom edge, not the line the letters stand on)
            let y = origin.y + line.minY + at.y - m.formula.descent * k
            m.formula.draw(in: ctx, at: CGPoint(x: origin.x + line.minX + at.x + k, y: y), scale: k, color: color.cgColor)
        }
    }
}

// MARK: - text laid out in a width

/// Some text laid out in a width, ready to draw. The editor uses the same layout, so nothing moves when you start typing.
@MainActor
final class TextPiece {
    let storage: NSTextStorage
    let manager = MathLayoutManager()
    private let container: NSTextContainer
    let height: CGFloat

    init(_ text: NSAttributedString, width: CGFloat, least: CGFloat = 28) {
        storage = NSTextStorage(attributedString: text)
        container = NSTextContainer(size: CGSize(width: max(8, width), height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.usesFontLeading = false
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        height = max(least, ceil(max(manager.usedRect(for: container).maxY, manager.extraLineFragmentRect.maxY)))
    }

    func draw(at p: CGPoint) {
        let r = manager.glyphRange(for: container)
        manager.drawBackground(forGlyphRange: r, at: p)
        manager.drawGlyphs(forGlyphRange: r, at: p)
    }

    /// The width its longest line would like, without wrapping.
    fileprivate var widest: CGFloat {
        var w: CGFloat = 0
        manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(for: container)) { _, used, _, _, _ in w = max(w, used.width) }
        return ceil(w)
    }

    // kept, because the same cells are laid out again at every change of their table
    private static let pieces: NSCache<NSString, TextPiece> = { let c = NSCache<NSString, TextPiece>(); c.countLimit = 3000; return c }()
    private static let needs: NSCache<NSString, NSValue> = { let c = NSCache<NSString, NSValue>(); c.countLimit = 6000; return c }()

    static func make(_ html: String, width: CGFloat, look: BoxLook, place: RichText.Place = RichText.Place()) -> TextPiece {
        let key = look.key(place) + "\(Int(width * 4))|" + html as NSString
        if let p = pieces.object(forKey: key) { return p }
        let p = TextPiece(look.text(html, place), width: width, least: look.floor)
        pieces.setObject(p, forKey: key)
        return p
    }

    /// How narrow a cell's words can get (its longest word), and how wide they would like to be.
    static func need(_ html: String, look: BoxLook, place: RichText.Place) -> (min: CGFloat, max: CGFloat) {
        let key = look.key(place) + html as NSString
        if let v = needs.object(forKey: key)?.cgSizeValue { return (v.width, v.height) }
        let text = look.text(html, place)
        var indent: CGFloat = 0
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length), options: []) { v, _, _ in
            indent = max(indent, (v as? NSParagraphStyle)?.headIndent ?? 0)
        }
        let most = text.length == 0 ? 20 : TextPiece(text, width: 20000).widest + indent + 2
        var least: CGFloat = 20
        let ns = text.string as NSString
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byWords, .substringNotRequired]) { _, r, _, _ in
            least = max(least, ceil(text.attributedSubstring(from: r).size().width) + indent + 2)
        }
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: []) { v, _, _ in
            if let m = v as? MathAttachment { least = max(least, m.formula.width + 4) }
            if let p = v as? PictureAttachment { least = max(least, min(160, p.size.width + 4)) }
        }
        let out = CGSize(width: min(least, 240, most), height: most)
        needs.setObject(NSValue(cgSize: out), forKey: key)
        return (out.width, out.height)
    }
}

/// On a light or a dark page, or for white paper.
struct BoxLook: Equatable {
    var light: Bool
    var white = false
    /// of a box from OneNote (`fs`, `lh`): the size of letters that have none, the least line height (0: as the font has it)
    var size: Double?, least: Double?

    init(light: Bool, white: Bool = false, block: JSON? = nil) {
        self.light = light
        self.white = white
        if let v = block?["fs"]?.double, v >= 6, v <= 200 { size = v }
        if let v = block?["lh"]?.double { least = min(max(v, 0), 200) }
    }

    /// No text is lower than this.
    var floor: CGFloat { least.map { max(8, CGFloat($0)) } ?? 28 }
    func place(head: Bool = false, right: Bool = false) -> RichText.Place { RichText.Place(head: head, right: right, size: size, least: least) }

    func key(_ p: RichText.Place) -> String { sizes + (light ? "L" : "D") + (white ? "w" : "") + (p.head ? "h" + ThemeStore.shared.accentHex : "") + (p.right ? "r" : "") }
    private var sizes: String { RichText.sizeKey(RichText.Place(size: size, least: least)) }
    @MainActor func text(_ html: String, _ place: RichText.Place) -> NSAttributedString {
        let t = RichText.attributed(html, lightPage: light, place: self.place(head: place.head, right: place.right))
        return white ? PaperView.forWhitePaper(t) : t
    }
    var line: UIColor { (light || white ? UIColor(rgb: 0x6e6e73) : UIColor(rgb: 0x8e8e94)).withAlphaComponent(0.67) }
    var accent: UIColor { InkConvert.color(hex: ThemeStore.shared.accentHex) ?? .systemYellow }
}

// MARK: - tables

/// Where the columns, rows and cells of a table are.
@MainActor
final class TableLayout {
    static let pad: CGFloat = 6
    let table: HTMLTable
    let width: CGFloat
    /// by column, in the table's own order
    let widths: [CGFloat]
    private(set) var tops: [CGFloat] = []
    private(set) var frames: [CGRect] = []
    private(set) var pieces: [TextPiece?] = []
    private(set) var height: CGFloat = 0

    /// `widths`: keep these (typing in a cell must not move the columns). `live`: the cell being typed in and its height for a width.
    init(_ t: HTMLTable, width: CGFloat, look: BoxLook, widths fixed: [CGFloat]?, live: Int?, liveHeight: (CGFloat) -> CGFloat) {
        table = t
        self.width = width
        if let fixed, fixed.count == t.cols {
            let sum = fixed.reduce(0, +)
            widths = sum > 0 ? fixed.map { $0 * width / sum } : fixed
        } else if t.shares.count == t.cols { widths = t.shares.map { CGFloat($0) * width / 100 } } else { widths = Self.fit(t, width: width, look: look) }

        var need = [CGFloat](repeating: look.floor + 2 * Self.pad, count: t.rows)
        var heights: [CGFloat] = []
        for (i, c) in t.cells.enumerated() {
            let w = widths[c.col..<min(t.cols, c.col + c.cols)].reduce(0, +) - 2 * Self.pad
            if i == live { pieces.append(nil); heights.append(liveHeight(w) + 2 * Self.pad) } else {
                let p = TextPiece.make(c.html, width: w, look: look, place: .init(head: c.head, right: t.rtl))
                pieces.append(p)
                heights.append(p.height + 2 * Self.pad)
            }
            if c.rows == 1 { need[c.row] = max(need[c.row], heights[i]) }
        }
        for (i, c) in t.cells.enumerated() where c.rows > 1 {
            let last = min(t.rows, c.row + c.rows) - 1
            let have = need[c.row...last].reduce(0, +)
            if have < heights[i] { need[last] += heights[i] - have }
        }
        var y: CGFloat = 0
        for h in need { tops.append(y); y += h }
        tops.append(y)
        height = y
        frames = t.cells.map { frame(HTMLTable.Range(row: $0.row, col: $0.col, rows: $0.rows, cols: $0.cols)) }
    }

    func frame(_ r: HTMLTable.Range) -> CGRect {
        let a = widths[..<min(r.col, widths.count)].reduce(0, +)
        let w = widths[min(r.col, widths.count)..<min(widths.count, r.col + r.cols)].reduce(0, +)
        let top = tops[min(r.row, table.rows)], bottom = tops[min(r.row + r.rows, table.rows)]
        return CGRect(x: table.rtl ? width - a - w : a, y: top, width: w, height: bottom - top)
    }

    /// Columns as wide as their words need, filling the width.
    private static func fit(_ t: HTMLTable, width: CGFloat, look: BoxLook) -> [CGFloat] {
        var low = [CGFloat](repeating: 0, count: t.cols), high = low
        let pads = 2 * pad
        for spanning in [false, true] {
            for c in t.cells where (c.cols > 1) == spanning {
                let n = TextPiece.need(c.html, look: look, place: .init(head: c.head, right: t.rtl))
                let cols = c.col..<min(t.cols, c.col + c.cols)
                let moreLow = n.min + pads - low[cols].reduce(0, +), moreHigh = n.max + pads - high[cols].reduce(0, +)
                for k in cols {
                    if moreLow > 0 { low[k] += moreLow / CGFloat(cols.count) }
                    if moreHigh > 0 { high[k] += moreHigh / CGFloat(cols.count) }
                }
            }
        }
        let least = low.reduce(0, +), most = high.reduce(0, +)
        if most <= width, most > 0 { return high.map { $0 * width / most } }
        if least >= width, least > 0 { return low.map { $0 * width / least } }
        let k = most > least ? (width - least) / (most - least) : 0
        return zip(low, high).map { $0 + ($1 - $0) * k }
    }

    func draw(at o: CGPoint, in ctx: CGContext, clip: CGRect, look: BoxLook, editing: Bool) {
        let seen = frames.indices.filter { frames[$0].offsetBy(dx: o.x, dy: o.y).insetBy(dx: -1, dy: -1).intersects(clip) }
        for i in seen {
            let c = table.cells[i]
            if let col = c.shade.flatMap(RichText.color(hex:)) { ctx.setFillColor(col.cgColor) }
            else if c.head { ctx.setFillColor(look.accent.withAlphaComponent(0.13).cgColor) } else { continue }
            ctx.fill(frames[i].offsetBy(dx: o.x, dy: o.y))
        }
        // one path: lines two cells share are not drawn darker
        if !table.plain || editing {
            for i in seen { ctx.addRect(frames[i].offsetBy(dx: o.x, dy: o.y).insetBy(dx: 0, dy: 0)) }
            ctx.setStrokeColor(table.plain ? look.line.withAlphaComponent(0.25).cgColor : look.line.cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
        for i in seen { pieces[i]?.draw(at: CGPoint(x: o.x + frames[i].minX + Self.pad, y: o.y + frames[i].minY + Self.pad)) }
    }
}

// MARK: - a whole box

/// A place to type in a box: a piece of text, or a cell of a table.
struct BoxSpot: Equatable {
    var part: Int
    var cell: Int?
}

/// Everything in a text box laid out in its width: text, tables, text…
@MainActor
final class BoxLayout {
    enum Piece { case text(TextPiece?), table(TableLayout) }
    let look: BoxLook
    let width: CGFloat
    private(set) var pieces: [(piece: Piece, frame: CGRect)] = []
    private(set) var height: CGFloat = 0
    static let gap: CGFloat = 6

    init(_ parts: [HTML.Part], width: CGFloat, look: BoxLook, live: BoxSpot? = nil, widths: [Int: [CGFloat]] = [:],
         liveHeight: (CGFloat) -> CGFloat = { _ in 28 }) {
        self.look = look
        self.width = width
        var y: CGFloat = 0
        for (i, p) in parts.enumerated() {
            switch p {
            case .text(let html):
                let here = live?.part == i
                let piece = here ? nil : TextPiece.make(html, width: width, look: look)
                let h = piece?.height ?? liveHeight(width)
                pieces.append((.text(piece), CGRect(x: 0, y: y, width: width, height: h)))
                y += h
            case .table(let t):
                if i > 0 { y += Self.gap }
                let l = TableLayout(t, width: width, look: look, widths: widths[i], live: live?.part == i ? live?.cell : nil, liveHeight: liveHeight)
                pieces.append((.table(l), CGRect(x: 0, y: y, width: width, height: l.height)))
                y += l.height + (i + 1 < parts.count ? Self.gap : 1)
            }
        }
        height = max(look.floor, ceil(y))
    }

    func table(_ part: Int) -> (layout: TableLayout, frame: CGRect)? {
        guard pieces.indices.contains(part), case .table(let l) = pieces[part].piece else { return nil }
        return (l, pieces[part].frame)
    }

    /// Where the words of a place stand.
    func frame(_ s: BoxSpot) -> CGRect {
        guard pieces.indices.contains(s.part) else { return CGRect(x: 0, y: 0, width: width, height: 28) }
        guard let c = s.cell, let t = table(s.part), t.layout.frames.indices.contains(c) else { return pieces[s.part].frame }
        return t.layout.frames[c].offsetBy(dx: t.frame.minX, dy: t.frame.minY).insetBy(dx: TableLayout.pad, dy: TableLayout.pad)
    }

    /// The text laid out in a place (nil: it is being typed in, or empty).
    func text(_ s: BoxSpot) -> TextPiece? {
        guard pieces.indices.contains(s.part) else { return nil }
        switch pieces[s.part].piece {
        case .text(let t): return t
        case .table(let t): return s.cell.flatMap { t.pieces.indices.contains($0) ? t.pieces[$0] : nil }
        }
    }

    /// The pictures in it and where they stand (not those of the place being typed in).
    var pictures: [(id: String, spot: BoxSpot, rect: CGRect)] {
        var out: [(id: String, spot: BoxSpot, rect: CGRect)] = []
        for (i, p) in pieces.enumerated() {
            var spots = [BoxSpot(part: i, cell: nil)]
            if case .table(let t) = p.piece { spots = t.pieces.indices.map { BoxSpot(part: i, cell: $0) } }
            for s in spots {
                guard let t = text(s) else { continue }
                let f = frame(s)
                for x in t.manager.pictureRects { out.append((x.id, s, x.rect.offsetBy(dx: f.minX, dy: f.minY))) }
            }
        }
        return out
    }

    /// The place nearest to a point.
    func spot(at p: CGPoint) -> BoxSpot {
        var best = 0
        for i in pieces.indices where p.y >= pieces[i].frame.minY { best = i }
        guard let t = table(best) else { return BoxSpot(part: best, cell: nil) }
        let q = CGPoint(x: min(max(p.x - t.frame.minX, 1), t.frame.width - 1), y: min(max(p.y - t.frame.minY, 1), t.frame.height - 1))
        return BoxSpot(part: best, cell: t.layout.frames.firstIndex { $0.contains(q) } ?? 0)
    }

    /// Between which two lines something dropped at `p` goes. `live`: the place being typed in, and its layout.
    func gap(at p: CGPoint, live: BoxSpot? = nil, _ manager: NSLayoutManager? = nil) -> (spot: BoxSpot, line: Int, after: Bool, mark: CGRect) {
        let s = spot(at: p), f = frame(s)
        guard let m = s == live ? manager : text(s)?.manager else { return (s, 0, false, CGRect(x: f.minX, y: f.minY, width: f.width, height: 0)) }
        let g = m.gap(at: p.y - f.minY)
        return (s, g.line, g.after, CGRect(x: f.minX, y: f.minY + g.y, width: f.width, height: 0))
    }

    func draw(in ctx: CGContext, clip: CGRect, editing: Bool = false) {
        for (p, f) in pieces where f.insetBy(dx: -2, dy: -2).intersects(clip) {
            switch p {
            case .text(let t): t?.draw(at: f.origin)
            case .table(let t): t.draw(at: f.origin, in: ctx, clip: clip, look: look, editing: editing)
            }
        }
    }

    func sameShape(as o: BoxLayout?) -> Bool {
        guard let o, o.width == width, o.pieces.count == pieces.count else { return false }
        for (a, b) in zip(pieces, o.pieces) {
            if a.frame != b.frame { return false }
            if case .table(let x) = a.piece {
                guard case .table(let y) = b.piece, x.frames == y.frames, x.table == y.table else { return false }
            }
        }
        return true
    }
}

/// Draws a text box. Tall ones are drawn in strips, and strips far from the screen are left out.
@MainActor
final class BoxContentView: UIView {
    private(set) var layout: BoxLayout?
    var editing = false
    private var strips: [Strip] = []
    private var sharpness: CGFloat = UIScreen.main.scale
    private static let stripHeight: CGFloat = 1000

    private final class Strip: UIView {
        weak var owner: BoxContentView?
        override func draw(_ rect: CGRect) {
            guard let ctx = UIGraphicsGetCurrentContext(), let owner else { return }
            ctx.translateBy(x: 0, y: -frame.minY)
            owner.layout?.draw(in: ctx, clip: rect.offsetBy(dx: 0, dy: frame.minY), editing: owner.editing)
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Show this layout; the view takes its size.
    func show(_ l: BoxLayout) {
        layout = l
        bounds = CGRect(x: 0, y: 0, width: l.width, height: l.height)
        let n = max(1, Int(ceil(l.height / Self.stripHeight)))
        while strips.count > n { strips.removeLast().removeFromSuperview() }
        while strips.count < n {
            let s = Strip()
            s.owner = self
            s.isOpaque = false
            s.backgroundColor = .clear
            s.contentMode = .redraw
            s.contentScaleFactor = sharpness
            s.isHidden = strips.count > 3
            addSubview(s)
            strips.append(s)
        }
        for (i, s) in strips.enumerated() {
            let y = CGFloat(i) * Self.stripHeight
            // a hair wider, so the lines at the edges of a table are whole
            s.frame = CGRect(x: 0, y: y, width: l.width + 1, height: min(Self.stripHeight, l.height - y))
            s.bounds.origin = .zero
            s.setNeedsDisplay()
        }
    }

    /// `near`: the part of this view close to the screen (nil: all of it).
    func sharpen(zoom: CGFloat, near: CGRect?) {
        for (i, s) in strips.enumerated() {
            let here = near.map { s.frame.intersects($0) } ?? true
            if strips.count > 4 { s.isHidden = near == nil ? i > 3 : !here }
            guard here else { continue }
            let k = PaperView.textScale(zoom, size: s.bounds.size)
            sharpness = k
            if s.contentScaleFactor != k { s.contentScaleFactor = k; s.setNeedsDisplay() }
        }
    }

    /// For the PDF: words and lines, not pixels.
    func drawVector(in ctx: CGContext) { layout?.draw(in: ctx, clip: ctx.boundingBoxOfClipPath) }
}
