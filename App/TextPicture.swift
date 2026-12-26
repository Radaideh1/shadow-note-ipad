import UIKit
import ShadowCore

// Pictures among the words of a text box: where their data is, how they take room in a line, and how a new one is made.

/// The picture records the texts name by id. A text itself only has the tag; the picture is looked up when it is drawn.
/// The last few pages are kept, with what was just pasted.
enum TextPictureStore {
    private static let lock = NSLock()
    private static var pages: [(id: String, records: [String: JSON])] = []
    private static var fresh: [(id: String, record: JSON)] = []

    /// The pictures of a page that stand in its texts.
    static func learn(_ d: Doc) {
        var new: [String: JSON] = [:]
        for o in d.images where TextPictures.box(o) != nil {
            if let id = o["id"]?.string, o["src"]?.string != nil { new[id] = o }
        }
        lock.lock(); defer { lock.unlock() }
        let was = pages.firstIndex { $0.id == d.id }
        if new.isEmpty, was == nil { return }
        // what the page had before is kept too: Undo can bring it back
        var all = was.map { pages.remove(at: $0).records } ?? [:]
        all.merge(new) { _, n in n }
        pages.append((d.id, all))
        if pages.count > 8 { pages.removeFirst() }
    }

    /// A new picture, not on a page yet.
    static func remember(_ record: JSON) {
        guard let id = record["id"]?.string else { return }
        lock.lock(); defer { lock.unlock() }
        fresh.append((id, record))
        if fresh.count > 120 { fresh.removeFirst() }
    }

    static func record(_ id: String) -> JSON? {
        lock.lock(); defer { lock.unlock() }
        return pages.reversed().lazy.compactMap { $0.records[id] }.first ?? fresh.last { $0.id == id }?.record
    }

    static func source(_ id: String) -> String? { record(id)?["src"]?.string }

    /// The text with its pictures under new ids of their own (a copy must not share them with the text it comes from).
    /// `given`: the records that came with it.
    static func adopt(_ html: String, given: [JSON] = []) -> String {
        TextPictures.swap(html) { t in
            guard var m = (given.first { $0["id"]?.string == t.id } ?? record(t.id))?.object else { return "" }
            let id = newId()
            m["id"] = .string(id)
            m.removeValue(forKey: "in")
            remember(.object(m))
            return TextPictures.Tag(id: id, w: t.w, h: t.h).html
        }
    }
}

/// A picture as it is kept: not larger than needed, under a new id, without a place.
enum PictureMaker {
    static let maxSide: CGFloat = 1600

    static func record(_ image: UIImage) -> JSON? {
        let full = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard full.width >= 1, full.height >= 1 else { return nil }
        let k = min(1, maxSide / max(full.width, full.height))
        let size = CGSize(width: max(1, (full.width * k).rounded()), height: max(1, (full.height * k).rounded()))
        let alpha: Bool = {
            guard let a = image.cgImage?.alphaInfo else { return false }
            return a == .first || a == .last || a == .premultipliedFirst || a == .premultipliedLast
        }()
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = !alpha
        let small = UIGraphicsImageRenderer(size: size, format: f).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let bytes = alpha ? small.pngData() : small.jpegData(compressionQuality: 0.85) else { return nil }
        let src = (alpha ? "data:image/png;base64," : "data:image/jpeg;base64,") + bytes.base64EncodedString()
        return .object(["id": .string(newId()), "w": .number(Double(size.width)), "h": .number(Double(size.height)), "r": 0, "src": .string(src)])
    }

    static func record(_ data: Data) -> JSON? { UIImage(data: data).flatMap(record) }
}

/// Keeps the room of a picture in a line: wider than the box it is drawn smaller, in proportion.
/// `MathLayoutManager` draws it, looking it up by its id.
final class PictureAttachment: NSTextAttachment {
    let id: String, size: CGSize
    private static let nothing = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }

    init(id: String, size: CGSize) {
        self.id = id
        self.size = size
        super.init(data: nil, ofType: nil)
        image = Self.nothing
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect,
                                   glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
        var room = lineFrag.width
        if let w = textContainer?.size.width, w > 0 { room = min(room, w) }
        if let s = textContainer?.layoutManager?.textStorage, charIndex < s.length,
           let p = s.attribute(.paragraphStyle, at: charIndex, effectiveRange: nil) as? NSParagraphStyle { room = min(room, (textContainer?.size.width ?? room) - p.headIndent) }
        let k = min(1, max(8, room) / size.width)
        return CGRect(x: 0, y: 0, width: size.width * k, height: size.height * k)
    }

    func draw(in r: CGRect, ink: UIColor, ctx: CGContext) {
        guard let o = TextPictureStore.record(id), let src = o["src"]?.string else { return } // only its room
        if SVGImage.isSVGDataURL(src) {
            guard let svg = TemplateCache.parse(src) else { return }
            ctx.saveGState()
            ctx.translateBy(x: r.minX, y: r.minY)
            // drawn for dark pages: where the words are dark its colours turn, unless it has real colours
            svg.draw(in: ctx, size: r.size, invert: o["keep"]?.truthy != true && ink.lightness < 0.5)
            ctx.restoreGState()
        } else if let img = PictureCache.image(src) {
            ctx.saveGState()
            ctx.interpolationQuality = .high
            img.draw(in: r)
            ctx.restoreGState()
        }
    }
}

/// Finding things in laid out text.
extension NSLayoutManager {
    /// Where a formula or picture stands (its bottom edge is its glyph's place).
    func attachmentRect(at i: Int) -> CGRect {
        let g = glyphIndexForCharacter(at: i)
        let line = lineFragmentRect(forGlyphAt: g, effectiveRange: nil), at = location(forGlyphAt: g), size = attachmentSize(forGlyphAt: g)
        return CGRect(x: line.minX + at.x, y: line.minY + at.y - size.height, width: size.width, height: size.height)
    }

    /// The pictures of the text and where they stand.
    var pictureRects: [(id: String, index: Int, rect: CGRect)] {
        guard let s = textStorage, let c = textContainers.first else { return [] }
        var out: [(id: String, index: Int, rect: CGRect)] = []
        s.enumerateAttribute(.snPic, in: NSRange(location: 0, length: s.length), options: []) { v, r, _ in
            guard let id = v as? String else { return }
            if out.isEmpty { ensureLayout(for: c) }
            out.append((id, r.location, attachmentRect(at: r.location)))
        }
        return out
    }

    /// The nearest place between two lines: which line, before or after it, and at which height.
    func gap(at y: CGFloat) -> (line: Int, after: Bool, y: CGFloat) {
        guard let s = textStorage, let c = textContainers.first, s.length > 0 else { return (0, false, 0) }
        ensureLayout(for: c)
        let ns = s.string as NSString
        let lines = RichText.lines(ns)
        var best = (line: 0, after: false, y: CGFloat(0))
        for (i, l) in lines.enumerated() {
            var top = extraLineFragmentRect.minY, bottom = extraLineFragmentRect.maxY
            if l.location < ns.length {
                top = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: l.location), effectiveRange: nil).minY
                bottom = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: l.length > 0 ? NSMaxRange(l) - 1 : l.location), effectiveRange: nil).maxY
            } else if extraLineFragmentRect.height == 0 { continue }
            if i > 0, y < top { break }
            let after = y > (top + bottom) / 2
            best = (i, after, after ? bottom : top)
        }
        return best
    }
}
