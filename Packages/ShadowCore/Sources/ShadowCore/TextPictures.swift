import Foundation

/// Pictures that stand among the words of a text box. The page keeps two things of each: its record in `images`, with
/// the box's id in `in`, and a tag in the box's HTML: `<img data-id="x-ID" width="…" height="…">` (see FORMAT.md).
public enum TextPictures {
    public struct Tag: Equatable, Sendable {
        public var id: String, w: Double, h: Double
        public init(id: String, w: Double, h: Double) { self.id = id; self.w = w; self.h = h }
        public var html: String { "<img data-id=\"x-\(HTML.escape(id))\" width=\"\(TextPictures.number(w))\" height=\"\(TextPictures.number(h))\">" }
    }

    private static let tag = Re("<img\\b[^>]*>", .caseInsensitive)
    private static let idRe = Re(#"(?<![\w-])data-id\s*=\s*["']x-([^"']+)["']"#, .caseInsensitive)
    private static let wide = Re(#"(?<![\w-])width\s*=\s*["']?([\d.]+)(?![\d.%])"#, .caseInsensitive)
    private static let high = Re(#"(?<![\w-])height\s*=\s*["']?([\d.]+)(?![\d.%])"#, .caseInsensitive)
    private static let source = Re(#"(?<![\w-])src\s*=\s*(?:"([^"]*)"|'([^']*)')"#, .caseInsensitive)

    static func number(_ v: Double) -> String { v == v.rounded() && abs(v) < 1e9 ? String(Int(v)) : String(v) }

    /// What an `<img …>` says; nil when it is not one of ours.
    public static func read(_ t: String) -> Tag? {
        guard let id = idRe.first(t)?[1], !id.isEmpty, let w = Double(wide.first(t)?[1] ?? ""), let h = Double(high.first(t)?[1] ?? ""),
              w > 0, w < 1e5, h > 0, h < 1e5 else { return nil }
        return Tag(id: HTML.decode(id), w: w, h: h)
    }

    /// The pictures a text names, in their order.
    public static func tags(_ html: String) -> [Tag] {
        guard html.range(of: "<img", options: .caseInsensitive) != nil else { return [] }
        return tag.all(html).compactMap { read($0[0]) }
    }

    /// Every picture of ours put through `f`; any other `<img>` goes.
    public static func swap(_ html: String, _ f: (Tag) -> String) -> String {
        guard html.range(of: "<img", options: .caseInsensitive) != nil else { return html }
        return tag.swap(html) { read($0[0]).map(f) ?? "" }
    }

    /// The one picture this text consists of.
    public static func only(_ html: String) -> Tag? {
        let all = tags(html)
        guard all.count == 1, HTML.parse(html).allText.trimmed.isEmpty, !html.contains("todo"), !html.contains("<table"), !html.contains("<hr") else { return nil }
        return all[0]
    }

    /// The box a picture stands in; nil: it lies on the page by itself.
    public static func box(_ o: JSON) -> String? {
        guard let s = o["in"]?.string, !s.isEmpty else { return nil }
        return s
    }

    private static func names(_ blocks: [JSON]) -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        for b in blocks {
            guard let id = b["id"]?.string, let html = b["html"]?.string else { continue }
            out[id, default: []].formUnion(tags(html).map(\.id))
        }
        return out
    }

    /// A page just read: a picture whose text does not name it lies on the page by itself (it is never lost).
    public static func opened(_ d: Doc) -> Doc {
        guard d.images.contains(where: { $0.object?.keys.contains("in") == true }) else { return d }
        let named = names(d.blocks)
        var out = d
        out.raw["images"] = .array(d.images.map { o in
            guard var m = o.object, m.keys.contains("in") else { return o }
            if let b = box(o), let id = o["id"]?.string, named[b]?.contains(id) == true { return o }
            m.removeValue(forKey: "in")
            return .object(m)
        })
        return out
    }

    /// The records after the texts were changed here: those no text names any more go, new ones come from `known`.
    public static func synced(_ images: [JSON], blocks: [JSON], known: (String) -> JSON?) -> [JSON] {
        let named = names(blocks)
        var out = images.filter { o in
            guard let b = box(o) else { return true }
            return o["id"]?.string.map { named[b]?.contains($0) == true } ?? false
        }
        var have = Set(out.compactMap { $0["id"]?.string })
        for b in blocks {
            guard let id = b["id"]?.string, let html = b["html"]?.string else { continue }
            for t in tags(html) where !have.contains(t.id) {
                guard var m = known(t.id)?.object else { continue }
                have.insert(t.id)
                for k in ["lock", "back"] { m.removeValue(forKey: k) }
                m["id"] = .string(t.id)
                m["in"] = .string(id)
                m["x"] = b["x"] ?? 0
                m["y"] = b["y"] ?? 0
                m["w"] = .number(t.w)
                m["h"] = .number(t.h)
                m["r"] = 0
                out.append(.object(m))
            }
        }
        return out
    }

    /// The records at the places where their texts show them (for versions that do not know `in`).
    public static func placed(_ images: [JSON], at places: [String: PictureBox]) -> [JSON] {
        images.map { o in
            guard box(o) != nil, let id = o["id"]?.string, let p = places[id] else { return o }
            return PictureBox(x: p.x.rounded(), y: p.y.rounded(), w: max(1, p.w.rounded()), h: max(1, p.h.rounded()), r: 0).apply(to: o)
        }
    }

    /// How large a picture comes into a text.
    public static func firstSize(_ w: Double, _ h: Double, room: Double) -> (w: Double, h: Double) {
        let most = min(620, max(24, room))
        guard w > most else { return (max(1, w.rounded()), max(1, h.rounded())) }
        return (most.rounded(), max(1, (h * most / w).rounded()))
    }

    /// A corner dragged by dx, dy (0 top left, 1 top right, 2 bottom right, 3 bottom left): the new size, in proportion.
    public static func resized(_ w: Double, _ h: Double, corner: Int, dx: Double, dy: Double, most: Double) -> (w: Double, h: Double) {
        let gx = (corner == 1 || corner == 2 ? 1 : -1) * w, gy = (corner >= 2 ? 1 : -1) * h
        let k = 1 + (dx * gx + dy * gy) / max(1, gx * gx + gy * gy)
        let nw = min(max((w * k).rounded(), 24), max(24, most.rounded()))
        return (nw, max(1, (nw * h / max(1, w)).rounded()))
    }

    /// Formatted text from another program: pictures written into it are made ours by `make` (its source, the width it
    /// should have); all others go. Nothing is fetched.
    public static func embedded(_ html: String, _ make: (String, Double?) -> Tag?) -> String {
        guard html.range(of: "<img", options: .caseInsensitive) != nil else { return html }
        var n = 0
        return tag.swap(html) { m in
            guard n < 60, let s = source.first(m[0]) else { return "" }
            let src = s[1] + s[2]
            guard src.lowercased().hasPrefix("data:image/") else { return "" }
            n += 1
            let said = Double(wide.first(m[0])?[1] ?? "").flatMap { $0 >= 8 ? $0 : nil }
            return make(src, said)?.html ?? ""
        }
    }

    /// For other programs: with the pictures themselves in the text.
    public static func withSources(_ html: String, _ src: (String) -> String?) -> String {
        swap(html) { t in src(t.id).map { "<img src=\"\(HTML.escape($0))\" width=\"\(number(t.w))\" height=\"\(number(t.h))\">" } ?? "" }
    }
}
