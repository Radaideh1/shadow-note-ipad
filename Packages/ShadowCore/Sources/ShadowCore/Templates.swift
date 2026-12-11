import Foundation

/// Templates, as the web app keeps them: pictures (`tpl: 1`) placed on a page, a library doc `tpl-lib` with your own
/// templates (in `images`, `gone: 1` once removed) and the built-in ones you removed (ids in `tl`).
public enum Templates {
    public static let libraryId = "tpl-lib"
    /// the colour "auto" ink gets in a saved template (light pages show it inverted, so dark)
    public static let autoInk = "#f2f2f2"

    /// A text block to put in a template: its place and its lines.
    public struct TextPart {
        public var x: Double, y: Double, w: Double, h: Double
        public var lines: [String]
        public init(x: Double, y: Double, w: Double, h: Double, lines: [String]) { self.x = x; self.y = y; self.w = w; self.h = h; self.lines = lines }
    }

    public struct Made: Equatable {
        public var svg: String
        public var w: Int
        public var h: Int
        public var src: String { "data:image/svg+xml;base64," + Data(svg.utf8).base64EncodedString() }
    }

    /// One of your own templates from ink, pictures and text on a page (like the web's "Template" button on a lasso
    /// selection): everything moved to the top-left corner with a small margin.
    public static func make(strokes: [Stroke], images: [JSON], texts: [TextPart], fontSize: Double = 18, lineHeight: Double = 28) -> Made? {
        var x0 = Double.infinity, y0 = Double.infinity, x1 = -Double.infinity, y1 = -Double.infinity
        func add(_ a: Double, _ b: Double, _ c: Double, _ d: Double) { x0 = min(x0, a); y0 = min(y0, b); x1 = max(x1, c); y1 = max(y1, d) }
        for s in strokes where s.pointCount > 0 {
            let b = s.bounds, w = s.width / 2
            add(b.minX - w, b.minY - w, b.maxX + w, b.maxY + w)
        }
        for o in images {
            let x = o["x"]?.double ?? 0, y = o["y"]?.double ?? 0
            add(x, y, x + (o["w"]?.double ?? 0), y + (o["h"]?.double ?? 0))
        }
        for t in texts where t.lines.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) { add(t.x, t.y, t.x + t.w, t.y + t.h) }
        guard x0 <= x1, y0 <= y1 else { return nil }
        x0 -= 6; y0 -= 6; x1 += 6; y1 += 6
        let W = Int((x1 - x0).rounded(.up)), H = Int((y1 - y0).rounded(.up))

        var body = ""
        for o in images {
            guard let src = o["src"]?.string, src.hasPrefix("data:image/") else { continue }
            let x = o["x"]?.double ?? 0, y = o["y"]?.double ?? 0, w = o["w"]?.double ?? 0, h = o["h"]?.double ?? 0
            let r = o["r"]?.double ?? 0
            body += "<image href=\"\(src)\" x=\"\(f(x))\" y=\"\(f(y))\" width=\"\(f(w))\" height=\"\(f(h))\" preserveAspectRatio=\"none\""
            if r != 0 { body += " transform=\"rotate(\(f(r)) \(f(x + w / 2)) \(f(y + h / 2)))\"" }
            body += "/>"
        }
        let hls = strokes.filter { $0.tool == .hl }
        if !hls.isEmpty { body += "<g opacity=\".38\">" + hls.map { strokeSVG($0) }.joined() + "</g>" }
        for s in strokes where s.tool == .pen { body += strokeSVG(s) }
        for t in texts {
            for (i, line) in t.lines.enumerated() where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                let rtl = line.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) }
                let y = t.y + fontSize + Double(i) * lineHeight
                body += "<text x=\"\(f(rtl ? t.x + t.w : t.x))\" y=\"\(f(y))\" font-size=\"\(f(fontSize))\" fill=\"\(autoInk)\"\(rtl ? " direction=\"rtl\"" : "")>\(escape(line))</text>"
            }
        }
        let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(W)\" height=\"\(H)\" viewBox=\"0 0 \(W) \(H)\" font-family=\"Helvetica Neue,Helvetica,Arial,sans-serif\">"
            + "<g transform=\"translate(\(f(-x0)) \(f(-y0)))\">\(body)</g></svg>"
        return Made(svg: svg, w: W, h: H)
    }

    /// A stroke as SVG paths: one even line, or pieces of the same width for pressure.
    static func strokeSVG(_ s: Stroke) -> String {
        let c = s.color == "auto" || !s.color.hasPrefix("#") ? autoInk : s.color
        var out = "<g fill=\"none\" stroke=\"\(c)\" stroke-linecap=\"round\" stroke-linejoin=\"round\">"
        let n = s.pointCount
        func pt(_ i: Int) -> String { f(s.points[i * 3]) + "," + f(s.points[i * 3 + 1]) }
        func pw(_ i: Int) -> Double {
            (InkConvert.pressureWidth(s.width, (s.points[(i - 1) * 3 + 2] + s.points[i * 3 + 2]) / 2) * 4).rounded() / 4
        }
        if n == 1 {
            out += "<path d=\"M\(pt(0))l.01,0\" stroke-width=\"\(f(s.tool == .hl || s.noPressure ? s.width : InkConvert.pressureWidth(s.width, s.points[2])))\"/>"
        } else if s.tool == .hl || s.noPressure || s.straight {
            out += "<path d=\"M\(pt(0))" + (1..<n).map { "L" + pt($0) }.joined() + "\" stroke-width=\"\(f(s.width))\"/>"
        } else {
            var i = 1
            while i < n {
                let w = pw(i)
                var d = "M\(pt(i - 1))L\(pt(i))"
                var j = i + 1
                while j < n, pw(j) == w { d += "L" + pt(j); j += 1 }
                out += "<path d=\"\(d)\" stroke-width=\"\(f(w))\"/>"
                i = j
            }
        }
        return out + "</g>"
    }

    /// The lines of a text block's HTML, as plain text.
    public static func lines(html: String) -> [String] {
        var s = html
        for t in ["<br>", "<br/>", "<br />", "</div>", "</p>", "</li>", "</h1>", "</h2>", "</h3>"] {
            s = s.replacingOccurrences(of: t, with: "\n", options: .caseInsensitive)
        }
        s = s.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        for (k, v) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: k, with: v)
        }
        s = s.replacingOccurrences(of: "\u{200B}", with: "")
        var out = s.components(separatedBy: "\n")
        while out.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { out.removeLast() }
        return out
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Numbers like the web writes them: at most one decimal, no trailing ".0".
    static func f(_ v: Double) -> String {
        let r = (v * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    // MARK: the library doc

    /// Your own templates (not removed), newest last.
    public static func mine(_ lib: Doc) -> [JSON] { lib.images.filter { $0["tpl"]?.truthy == true && $0["gone"]?.truthy != true } }
    /// Your own templates you removed (they can be restored or deleted for good).
    public static func removedMine(_ lib: Doc) -> [JSON] { lib.images.filter { $0["tpl"]?.truthy == true && $0["gone"]?.truthy == true } }
    /// Built-in templates you removed.
    public static func hidden(_ lib: Doc) -> [String] { lib.raw["tl"]?.array?.compactMap(\.string) ?? [] }

    /// Remove templates: built-in ones by id (into `tl`), your own get `gone`.
    public static func remove(_ ids: Set<String>, builtIn: Set<String>, from lib: inout Doc) {
        var tl = hidden(lib)
        for id in ids where builtIn.contains(id) && !tl.contains(id) { tl.append(id) }
        lib.raw["tl"] = .array(tl.map { .string($0) })
        lib.raw["images"] = .array(lib.images.map { (o: JSON) -> JSON in
            guard let id = o["id"]?.string, ids.contains(id), !builtIn.contains(id), var m = o.object else { return o }
            m["gone"] = 1
            return .object(m)
        })
    }

    public static func restore(_ id: String, in lib: inout Doc) {
        lib.raw["tl"] = .array(hidden(lib).filter { $0 != id }.map { .string($0) })
        lib.raw["images"] = .array(lib.images.map { (o: JSON) -> JSON in
            guard o["id"]?.string == id, var m = o.object else { return o }
            m["gone"] = nil
            return .object(m)
        })
    }

    public static func deleteForever(_ id: String, in lib: inout Doc) {
        lib.raw["images"] = .array(lib.images.filter { $0["id"]?.string != id })
    }

    public static func addMine(_ made: Made, name: String, to lib: inout Doc) -> String {
        let id = newId()
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let item: JSON = .object(["id": .string(id), "x": 0, "y": 0, "w": .number(Double(made.w)), "h": .number(Double(made.h)),
                                  "src": .string(made.src), "tpl": 1, "name": .string(String((n.isEmpty ? "My template" : n).prefix(80)))])
        lib.raw["images"] = .array(lib.images + [item])
        return id
    }

    /// Where a template goes: in the middle of what you see, at most 80% of it, moved a little if another picture
    /// is already right there (like the web).
    public static func place(w: Double, h: Double, visible v: (x: Double, y: Double, w: Double, h: Double), zoom: Double = 1,
                             existing: [JSON]) -> (x: Double, y: Double, w: Double, h: Double) {
        let k = min(1, v.w * 0.8 / w, v.h * 0.8 / h)
        let W = (w * k).rounded(), H = (h * k).rounded()
        var x = max(0, (v.x + v.w / 2 - W / 2).rounded()), y = max(0, (v.y + v.h / 2 - H / 2).rounded())
        for _ in 0..<20 where existing.contains(where: { abs(($0["x"]?.double ?? -1e9) - x) < 10 && abs(($0["y"]?.double ?? -1e9) - y) < 10 }) {
            x += 28; y += 28
        }
        return (x, y, W, H)
    }
}
