import Foundation

/// HTML from web pages, Word, Google Docs and assistants, turned into the few tags a text box uses: headings, lists,
/// tables, links and formulas stay; colours, fonts and sizes go (the words take the page's own look).
public enum PasteHTML {
    /// `pictures`: the ids of those pictures in it that are ours; every other one goes.
    public static func clean(_ html: String, pictures: Set<String> = []) -> String {
        let b = Builder(pictures)
        b.children(HTML.parse(html), Look(), "auto", "div", 0)
        return b.html()
    }

    /// Bold, links… of a piece of text.
    struct Look: Equatable {
        var b = false, i = false, u = false, s = false, code = false, sub = false, sup = false
        /// the opening `<a …>`
        var link = ""
    }

    private struct Line {
        var tag = "div", dir = "auto", align = "", level = 0, ordered = false
        var pieces: [(look: Look, html: String)] = []
        var isEmpty: Bool { pieces.isEmpty }
    }

    private enum Out { case line(Line), table(HTMLTable) }

    private static let ws = Re("[ \\t\\r\\n]+")
    static let math = Re(#"(\\{1,2})(?:\((.+?)\1\)|\[(.+?)\1\])"#, .dotMatchesLineSeparators)
    private static let level = Re("level(\\d+)")
    private static let counted = Re("^\\(?[0-9a-zA-Z]{1,4}[.)]")

    private final class Builder {
        private var out: [Out] = [.line(Line())]
        private var fresh = true   // the last line is still empty and unused
        private var split = false  // what comes next starts a line of its own (after a formula that has one)
        private var lastDir = "auto"
        private let given: Set<String>

        init(_ pictures: Set<String>) { given = pictures }

        private var line: Line {
            get { if case .line(let l) = out[out.count - 1] { return l }; return Line() }
            set { out[out.count - 1] = .line(newValue) }
        }

        func html(trim: Bool = false) -> String {
            var s = "", open: [String] = []
            func close(_ to: Int) { while open.count > to { s += "</\(open.removeLast())>" } }
            var all = out
            func empty(_ o: Out?) -> Bool { if case .line(let l)? = o { return l.isEmpty && l.tag != "hr" }; return false }
            while all.count > 1, empty(all.last) { all.removeLast() }
            while all.count > 1, empty(all.first) { all.removeFirst() }
            for o in all {
                switch o {
                case .table(let t): close(0); s += t.html
                case .line(let l):
                    var inner = PasteHTML.write(l.pieces)
                    if trim { inner = inner.trimmed }
                    if inner.isEmpty { inner = "<br>" }
                    let at = " dir=\"\(l.dir)\"" + (l.align.isEmpty ? "" : " style=\"text-align:\(l.align)\"")
                    if l.tag == "li" {
                        let kind = l.ordered ? "ol" : "ul"
                        close(l.level)
                        if open.count == l.level, open.last != kind { close(l.level - 1) }
                        while open.count < l.level { s += "<\(kind) dir=\"auto\">"; open.append(kind) }
                        s += "<li\(at)>\(inner)</li>"
                    } else {
                        close(0)
                        s += l.tag == "hr" ? "<hr>" : "<\(l.tag)\(at)>\(inner)</\(l.tag)>"
                    }
                }
            }
            close(0)
            return s == "<div dir=\"auto\"><br></div>" ? "" : s
        }

        private func start(_ tag: String, _ n: HTMLNode?, _ dir: String) {
            var l = Line()
            l.tag = tag
            let d = n?.attrs["dir"]?.lowercased() ?? dir
            l.dir = d == "rtl" || d == "ltr" ? d : "auto"
            if let n {
                let a = n.css["text-align"]?.lowercased() ?? n.attrs["align"]?.lowercased() ?? ""
                if a == "center" || a == "right" { l.align = a }
            }
            split = false
            lastDir = dir
            if fresh { line = l } else { out.append(.line(l)) }
            fresh = false
        }

        private func insert(_ text: String, _ look: Look, raw: Bool = false) {
            var text = text
            if split {
                text = text.trimmed
                if text.isEmpty { return }
                start("div", nil, lastDir)
            }
            fresh = false
            line.pieces.append((look, raw ? text : HTML.escape(text)))
        }

        private func formula(_ tex: String, _ own: Bool, _ look: Look, _ dir: String, _ tag: String) {
            guard !tex.trimmed.isEmpty else { return }
            let apart = own && tag != "li" // in a list it stays with its item
            if (apart && !line.isEmpty) || split { start("div", nil, dir) }
            fresh = false
            let t = tex.simplified
            line.pieces.append((look, HTML.escape(own ? "\\[\(t)\\]" : "\\(\(t)\\)")))
            if apart { split = true; lastDir = dir }
        }

        private func words(_ t: String, _ look: Look, _ dir: String, _ tag: String) {
            var last = 0
            let ns = t as NSString
            if tag != "pre", !look.code, t.contains("\\") {
                for m in PasteHTML.math.all(t) {
                    if m.range.location > last { insert(ns.substring(with: NSRange(location: last, length: m.range.location - last)), look) }
                    formula(m[2] + m[3], !m[3].isEmpty, look, dir, tag)
                    last = m.range.location + m.range.length
                }
            }
            if last < ns.length { insert(ns.substring(from: last), look) }
        }

        func children(_ n: HTMLNode, _ look: Look, _ dir: String, _ tag: String, _ depth: Int) {
            var afterBlock = false
            for (i, k) in n.kids.enumerated() {
                let block = HTML.blocks.contains(k.tag)
                if !block, afterBlock {
                    if k.tag.isEmpty, k.text.trimmed.isEmpty { continue }
                    start("div", nil, dir)
                }
                node(k, look, dir, tag, depth, i + 1 == n.kids.count)
                afterBlock = block
            }
        }

        private func node(_ n: HTMLNode, _ was: Look, _ around: String, _ tag: String, _ depth: Int, _ isLast: Bool) {
            var look = was, dir = around
            if depth > 60 { insert(n.allText.simplified, look); return }
            if n.tag.isEmpty {
                let t = tag == "pre" ? n.text : PasteHTML.ws.replace(n.text, with: " ")
                if tag != "pre", t == " ", line.isEmpty || fresh || split { return }
                if !t.isEmpty { words(line.isEmpty && tag != "pre" ? String(t.drop { $0 == " " }) : t, look, dir, tag) }
                return
            }
            let t = n.tag
            if n.hasClass("katex-html") || t == "annotation" { return } // the drawn copy of a formula
            if let f = PasteHTML.formula(in: n) { formula(f.tex, f.own, look, dir, tag); return }
            if t == "br" {
                if split { return }
                if !isLast { insert("<br>", look, raw: true) }
                return
            }
            let css = n.css
            if css["mso-list"] == "Ignore" || css["display"] == "none" { return }
            if let d = css["direction"], n.attrs["dir"] == nil { dir = d.lowercased() == "rtl" ? "rtl" : "ltr" }
            let weight = css["font-weight"] ?? ""
            if weight == "bold" || (Int(weight) ?? 0) >= 600 { look.b = true }
            if css["font-style"] == "italic" { look.i = true }
            let deco = (css["text-decoration-line"] ?? "") + (css["text-decoration"] ?? "")
            if deco.contains("underline"), t != "a" { look.u = true }
            if deco.contains("line-through") { look.s = true }
            switch t {
            // Google Docs wraps everything in a <b> that is not bold
            case "b", "strong": if weight != "normal" && weight != "400" { look.b = true }
            case "i", "em": look.i = true
            case "u": look.u = true
            case "s", "strike", "del": look.s = true
            case "sub": look.sub = true
            case "sup": look.sup = true
            case "code", "kbd", "samp", "tt": if tag != "pre" { look.code = true }
            case "span" where (n.attrs["class"] ?? "").contains("todo"):
                insert("<span class=\"todo\" contenteditable=\"false\" data-on=\"\(n.attrs["data-on"] == "1" ? 1 : 0)\"></span>", Look(), raw: true)
                return
            case "input" where n.attrs["type"] == "checkbox":
                insert("<span class=\"todo\" contenteditable=\"false\" data-on=\"\(n.attrs["checked"] != nil ? 1 : 0)\"></span>", Look(), raw: true)
                return
            case "a":
                if n.hasClass("nlink"), let p = n.attrs["data-p"] {
                    look.link = "<a class=\"nlink\" contenteditable=\"false\" data-p=\"\(HTML.escape(p))\" data-b=\"\(HTML.escape(n.attrs["data-b"] ?? ""))\" href=\"#\">"
                } else if let h = n.attrs["href"], h.lowercased().hasPrefix("http://") || h.lowercased().hasPrefix("https://") { look.link = PasteHTML.link(h) }
            case "img":
                if let p = n.attrs["data-id"], p.hasPrefix("x-"), given.contains(String(p.dropFirst(2))),
                   let w = Double(n.attrs["width"] ?? ""), let h = Double(n.attrs["height"] ?? "") {
                    insert(TextPictures.Tag(id: String(p.dropFirst(2)), w: w, h: h).html, Look(), raw: true)
                }
                return
            case "hr":
                start("hr", nil, dir)
                fresh = false
                return
            case "ul", "ol": list(n, look, n.attrs["dir"]?.lowercased() ?? dir, depth, t == "ol"); return
            case "table":
                let made = HTMLTable(n, pasting: true, around: dir) { cell in
                    let b = Builder(self.given)
                    var l = Line()
                    let d = cell.attrs["dir"]?.lowercased() ?? ""
                    l.dir = d == "rtl" || d == "ltr" ? d : "auto"
                    let a = cell.css["text-align"]?.lowercased() ?? cell.attrs["align"]?.lowercased() ?? ""
                    if a == "center" || a == "right" { l.align = a }
                    b.line = l
                    b.children(cell, Look(), l.dir, "div", depth + 1)
                    return b.html(trim: true)
                }
                guard let made else { return }
                split = false
                if line.isEmpty, line.tag == "div" { out.removeLast() }
                out.append(.table(made))
                out.append(.line(Line()))
                fresh = true
                return
            case "pre": // only the code, without the bar above it
                start("pre", nil, "ltr")
                var s = (n.find("code") ?? n).allText.replacingOccurrences(of: "\r", with: "")
                while s.hasSuffix("\n") { s.removeLast() }
                insert(s, Look())
                return
            case "p" where (css["mso-list"] ?? "").hasPrefix("l"): wordItem(n, look, dir, depth, css["mso-list"] ?? ""); return
            default: break
            }
            if HTML.blocks.contains(t) {
                var kind = t == "h4" || t == "h5" || t == "h6" ? "h3" : t == "p" || t == "li" ? "div" : t
                if tag == "blockquote", kind == "div" { kind = tag }
                start(kind, n, dir)
                if let d = n.attrs["dir"]?.lowercased() { dir = d }
                if kind.hasPrefix("h") { look.b = false }
                fresh = true // a block inside takes this line over
                children(n, look, dir, kind, depth + 1)
                fresh = false
                return
            }
            for (i, k) in n.kids.enumerated() { node(k, look, dir, tag, depth + 1, isLast && i + 1 == n.kids.count) }
        }

        private func list(_ n: HTMLNode, _ look: Look, _ dir: String, _ depth: Int, _ ordered: Bool, _ level: Int = 1) {
            func inside(_ k: HTMLNode, _ last: Bool) {
                if k.tag == "ul" || k.tag == "ol" { list(k, look, dir, depth + 1, k.tag == "ol", min(level + 1, 6)) }
                else if k.tag == "div" || k.tag == "p" { // a line wrapper inside an item stays on the item's line
                    for (i, x) in k.kids.enumerated() { inside(x, last && i + 1 == k.kids.count) }
                } else { node(k, look, dir, "li", depth + 1, last) }
            }
            for k in n.kids where !k.tag.isEmpty {
                guard k.tag == "li" else { inside(k, false); continue }
                start("li", k, dir)
                line.level = level
                line.ordered = ordered
                for (i, x) in k.kids.enumerated() { inside(x, i + 1 == k.kids.count) }
                fresh = false
            }
        }

        /// Word writes its lists as paragraphs with a mark in front.
        private func wordItem(_ n: HTMLNode, _ look: Look, _ dir: String, _ depth: Int, _ how: String) {
            func mark(_ x: HTMLNode) -> String {
                if x.css["mso-list"] == "Ignore" { return x.allText.trimmed }
                for k in x.kids { let m = mark(k); if !m.isEmpty { return m } }
                return ""
            }
            start("li", n, dir)
            line.level = min(max(1, Int(PasteHTML.level.first(how)?[1] ?? "") ?? 1), 6)
            line.ordered = PasteHTML.counted.test(mark(n))
            for (i, k) in n.kids.enumerated() { node(k, look, dir, "li", depth + 1, i + 1 == n.kids.count) }
        }
    }

    /// The formulas written in a text, `\\( … \\)` and `\\[ … \\]` (also with doubled backslashes).
    public static func formulas(in text: String) -> [(range: NSRange, tex: String, display: Bool)] {
        math.all(text).compactMap { m in
            let tex = (m[2] + m[3]).trimmed
            return tex.isEmpty ? nil : (m.range, tex, !m[3].isEmpty)
        }
    }

    /// For other programs: no ids, and the lines of a table are seen.
    public static func forOthers(_ html: String) -> String {
        ids.replace(html, with: "").replacingOccurrences(of: "<table", with: "<table border=\"1\" cellspacing=\"0\" cellpadding=\"4\" style=\"border-collapse:collapse\"")
    }
    private static let ids = Re(#" (data-id|contenteditable)="[^"]*""#), lineIds = Re(#" data-id="(?!x-)[^"]*""#)
    /// Pasted lines get ids of their own.
    public static func withoutIds(_ html: String) -> String { lineIds.replace(html, with: "") }

    public static func link(_ url: String) -> String { "<a href=\"\(HTML.escape(url))\" target=\"_blank\" rel=\"noopener\">" }

    private static func write(_ pieces: [(look: Look, html: String)]) -> String {
        var joined: [(look: Look, html: String)] = []
        for p in pieces {
            if let l = joined.last, l.look == p.look { joined[joined.count - 1].html += p.html } else { joined.append(p) }
        }
        var out = ""
        for (l, h) in joined {
            var s = h
            for (on, tag) in [(l.code, "code"), (l.b, "b"), (l.i, "i"), (l.u, "u"), (l.s, "s"), (l.sub, "sub"), (l.sup, "sup")] where on { s = "<\(tag)>\(s)</\(tag)>" }
            out += l.link.isEmpty ? s : l.link + s + "</a>"
        }
        return out
    }

    // MARK: - formulas drawn on web pages

    /// The LaTeX of a formula (KaTeX, MathJax, Gemini, plain MathML); nil when `n` is not one.
    private static func formula(in n: HTMLNode) -> (tex: String, own: Bool)? {
        for a in ["data-math", "data-latex", "data-tex"] {
            if let tex = n.attrs[a], !tex.isEmpty {
                let c = n.attrs["class"] ?? ""
                return (tex, c.contains("block") || c.contains("display"))
            }
        }
        guard n.tag == "math" else { return nil }
        let own = n.attrs["display"] == "block"
        if let a = n.find("annotation"), (a.attrs["encoding"] ?? "").lowercased().contains("tex") { return (a.allText.trimmed, own) }
        if let alt = n.attrs["alttext"], !alt.isEmpty { return (alt, own) }
        return (tex(n).trimmed, own)
    }

    /// MathML, as browsers and Word give it, in LaTeX.
    private static func tex(_ n: HTMLNode) -> String {
        let t = n.tag
        if t == "annotation" || t == "annotation-xml" { return "" }
        if t.isEmpty { return n.text.simplified }
        let kids = n.kids.filter { !$0.tag.isEmpty || !$0.text.trimmed.isEmpty }
        func bare(_ i: Int) -> String { i < kids.count ? tex(kids[i]) : "" }
        func kid(_ i: Int) -> String { "{" + bare(i) + "}" }
        let all = kids.map(tex).joined(separator: t == "mtr" ? " & " : t == "mtable" ? " \\\\ " : "")
        switch t {
        case "mfrac": return "\\frac" + kid(0) + kid(1)
        case "msup": return kid(0) + "^" + kid(1)
        case "msub": return kid(0) + "_" + kid(1)
        case "msubsup", "munderover": return bare(0) + "_" + kid(1) + "^" + kid(2)
        case "msqrt": return "\\sqrt{" + all + "}"
        case "mroot": return "\\sqrt[" + bare(1) + "]" + kid(0)
        case "munder": return bare(0) + "_" + kid(1)
        case "mover":
            let marks = ["^": "hat", "\u{2C6}": "hat", "\u{AF}": "overline", "\u{2015}": "overline", "\u{203E}": "overline", "\u{2192}": "vec",
                         "\u{20D7}": "vec", "\u{2D9}": "dot", ".": "dot", "~": "tilde"]
            if let m = marks[bare(1).trimmed] { return "\\" + m + kid(0) }
            return "\\overset" + kid(1) + kid(0)
        case "mtable": return "\\begin{matrix}" + all + "\\end{matrix}"
        case "mtext", "ms": return "\\text{" + n.allText + "}"
        case "mspace": return "\\,"
        case "mfenced": return "\\left" + (n.attrs["open"] ?? "(") + all + "\\right" + (n.attrs["close"] ?? ")")
        case "mi" where all.count > 1:
            let known = ["sin", "cos", "tan", "cot", "sec", "csc", "ln", "log", "exp", "lim", "max", "min", "det"]
            return known.contains(all) ? "\\" + all + " " : "\\mathrm{" + all + "}"
        case "mo" where all == "\u{2061}": return ""
        default: return all
        }
    }
}
