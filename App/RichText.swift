import UIKit

/// What a piece of text *is* (bold, a heading, in a list…), kept on the text itself so a text box can be edited
/// and written back as the same HTML the web app uses. How it *looks* (font, colour) is worked out from these.
extension NSAttributedString.Key {
    static let snB = NSAttributedString.Key("snB")
    static let snI = NSAttributedString.Key("snI")
    static let snU = NSAttributedString.Key("snU")
    static let snS = NSAttributedString.Key("snS")
    static let snCode = NSAttributedString.Key("snCode")
    /// `#rrggbb`
    static let snColor = NSAttributedString.Key("snColor")
    /// `#rrggbb`, or `mark` for the yellow `<mark>`
    static let snBg = NSAttributedString.Key("snBg")
    /// in px (page units), as a Double
    static let snSize = NSAttributedString.Key("snSize")
    /// a web font name, e.g. `IBM Plex Sans Arabic`
    static let snFamily = NSAttributedString.Key("snFamily")
    /// the whole opening `<a …>` tag, kept as it was
    static let snLink = NSAttributedString.Key("snLink")
    static let snSub = NSAttributedString.Key("snSub")
    static let snSup = NSAttributedString.Key("snSup")
    /// characters that are drawn but not written back: a list bullet or number (`list`) or a to-do box (`todo0`, `todo1`)
    static let snMarker = NSAttributedString.Key("snMarker")
    /// the paragraph: `div h1 h2 h3 pre blockquote ul ol hr`
    static let snPara = NSAttributedString.Key("snPara")
    /// list depth (1 = top level), as an Int
    static let snLevel = NSAttributedString.Key("snLevel")
    /// `auto rtl ltr`
    static let snDir = NSAttributedString.Key("snDir")
    /// the paragraph's `data-id` (paragraph links point to it)
    static let snPid = NSAttributedString.Key("snPid")
}

/// Turns the HTML of a text box (the small set of tags Shadow Note uses) into styled text, and back.
/// Written by hand on purpose: Apple's HTML importer starts a web engine and can freeze the app.
enum RichText {
    static let ink = UIColor(red: 233 / 255, green: 233 / 255, blue: 235 / 255, alpha: 1)
    static let link = UIColor(red: 121 / 255, green: 176 / 255, blue: 255 / 255, alpha: 1)
    static let quote = UIColor(red: 184 / 255, green: 184 / 255, blue: 192 / 255, alpha: 1)

    /// Text on light pages: dark ink, darker quotes and links.
    static let inkOnLight = UIColor(red: 29 / 255, green: 29 / 255, blue: 31 / 255, alpha: 1)
    static let quoteOnLight = UIColor(red: 90 / 255, green: 90 / 255, blue: 98 / 255, alpha: 1)
    static let linkOnLight = UIColor(red: 30 / 255, green: 100 / 255, blue: 210 / 255, alpha: 1)

    /// The fonts and sizes on the Home tab (the same as the web app).
    static let fonts: [(name: String, label: String)] = [
        ("IBM Plex Sans Arabic", "Plex Sans Arabic"), ("Noto Naskh Arabic", "Naskh (Arabic)"), ("Calibri", "Calibri"),
        ("Segoe UI", "Segoe UI"), ("Arial", "Arial"), ("Times New Roman", "Times New Roman"), ("JetBrains Mono", "Mono"),
    ]
    static let sizes: [Double] = [10, 11, 12, 14, 16, 18, 20, 22, 24, 28, 32, 40, 48]
    static let defaultFamily = "IBM Plex Sans Arabic"
    static let defaultSize: Double = 18

    static let bullet = "•\u{00a0}\u{00a0}"
    static let todoOff = "☐\u{00a0}"
    static let todoOn = "☑\u{00a0}"
    static let markerChars = CharacterSet(charactersIn: "•☐☑.0123456789\u{00a0}")

    private static var cache: [String: NSAttributedString] = [:]

    static func attributed(_ html: String, lightPage: Bool = false) -> NSAttributedString {
        let key = (lightPage ? "L" : "D") + html
        if let c = cache[key] { return c }
        let out = convert(html, light: lightPage)
        if cache.count > 400 { cache.removeAll() }
        cache[key] = out
        return out
    }

    /// Text boxes the iPad can't edit yet without losing something (tables).
    static func canEdit(_ html: String) -> Bool { !html.lowercased().contains("<table") }

    // MARK: - looks

    /// Set font, colour, lines and paragraph from the meaning attributes, for every run in `range`.
    static func restyle(_ s: NSMutableAttributedString, range: NSRange? = nil, light: Bool) {
        let r = range ?? NSRange(location: 0, length: s.length)
        guard r.length > 0 else { return }
        s.enumerateAttributes(in: r, options: []) { a, sub, _ in
            s.setAttributes(styled(a, light: light), range: sub)
        }
    }

    /// The meaning attributes plus how they look.
    static func styled(_ a: [NSAttributedString.Key: Any], light: Bool) -> [NSAttributedString.Key: Any] {
        var out: [NSAttributedString.Key: Any] = [:]
        for (k, v) in a where k.rawValue.hasPrefix("sn") { out[k] = v }
        let para = a[.snPara] as? String ?? "div"
        let level = a[.snLevel] as? Int ?? 0
        let bold = a[.snB] != nil, italic = a[.snI] != nil
        let code = a[.snCode] != nil || para == "pre"
        let small = a[.snSub] != nil || a[.snSup] != nil
        let heading = para == "h1" ? 1 : para == "h2" ? 2 : para == "h3" ? 3 : 0
        var size = CGFloat(a[.snSize] as? Double ?? (heading == 1 ? 28 : heading == 2 ? 23 : heading == 3 ? 20 : (code ? 15 : defaultSize)))
        if small { size *= 0.75 }
        out[.font] = font(family: a[.snFamily] as? String, size: size, bold: bold || heading > 0, italic: italic, mono: code,
                          semibold: heading == 3 && !bold)
        let isLink = a[.snLink] != nil
        let ink = light ? inkOnLight : Self.ink
        let quoteC = light ? quoteOnLight : Self.quote
        let linkC = light ? linkOnLight : Self.link
        out[.foregroundColor] = (a[.snColor] as? String).flatMap(color(hex:)) ?? (isLink ? linkC : para == "blockquote" ? quoteC : ink)
        if a[.snU] != nil || isLink { out[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if a[.snS] != nil { out[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let bg = a[.snBg] as? String {
            out[.backgroundColor] = bg == "mark" ? UIColor(red: 1, green: 0.88, blue: 0.3, alpha: 0.35) : color(hex: bg)
        }
        if a[.snSup] != nil { out[.baselineOffset] = size * 0.45 }
        if a[.snSub] != nil { out[.baselineOffset] = -size * 0.2 }

        let p = NSMutableParagraphStyle()
        let lh: CGFloat = max(heading == 1 ? 36 : heading == 2 ? 32 : 28, ceil(size * 1.35))
        p.minimumLineHeight = lh
        p.maximumLineHeight = lh
        p.alignment = .natural
        switch a[.snDir] as? String {
        case "rtl": p.baseWritingDirection = .rightToLeft; p.alignment = .right
        case "ltr": p.baseWritingDirection = .leftToRight; p.alignment = .left
        default: p.baseWritingDirection = .natural
        }
        if para == "ul" || para == "ol" {
            p.firstLineHeadIndent = 4 + CGFloat(max(0, level - 1)) * 26
            p.headIndent = CGFloat(max(1, level)) * 26
        } else if para == "blockquote" {
            p.firstLineHeadIndent = 14
            p.headIndent = 14
        }
        out[.paragraphStyle] = p
        return out
    }

    static func font(family: String?, size: CGFloat, bold: Bool, italic: Bool, mono: Bool, semibold: Bool = false) -> UIFont {
        if mono || family == "JetBrains Mono" { return UIFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular) }
        let weight: UIFont.Weight = bold ? .bold : semibold ? .semibold : .regular
        var f: UIFont
        switch family {
        case "Times New Roman": f = UIFont(name: "TimesNewRomanPSMT", size: size) ?? UIFont.systemFont(ofSize: size, weight: weight)
        case "Arial": f = UIFont(name: "ArialMT", size: size) ?? UIFont.systemFont(ofSize: size, weight: weight)
        case "Noto Naskh Arabic": f = UIFont(name: "GeezaPro", size: size) ?? UIFont.systemFont(ofSize: size, weight: weight)
        default: f = UIFont.systemFont(ofSize: size, weight: weight)
        }
        var traits = f.fontDescriptor.symbolicTraits
        if bold && family != nil && family != defaultFamily { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        if traits != f.fontDescriptor.symbolicTraits, let d = f.fontDescriptor.withSymbolicTraits(traits) {
            f = UIFont(descriptor: d, size: size)
        }
        return f
    }

    static func color(hex: String) -> UIColor? {
        let v = hex.trimmingCharacters(in: .whitespaces)
        guard v.hasPrefix("#"), v.count == 7, let n = UInt32(v.dropFirst(), radix: 16) else { return nil }
        return UIColor(red: CGFloat(n >> 16 & 0xff) / 255, green: CGFloat(n >> 8 & 0xff) / 255, blue: CGFloat(n & 0xff) / 255, alpha: 1)
    }

    // MARK: - HTML → text

    private struct Style {
        var b = false, i = false, u = false, s = false, code = false, sub = false, sup = false
        var color: String?
        var bg: String?
        var size: Double?
        var family: String?
        var link: String?
        var para = "div"
        var level = 0
        var dir = "auto"
        var pid: String?

        func attributes() -> [NSAttributedString.Key: Any] {
            var a: [NSAttributedString.Key: Any] = [.snPara: para, .snDir: dir]
            if level > 0 { a[.snLevel] = level }
            if let pid { a[.snPid] = pid }
            if b { a[.snB] = true }
            if i { a[.snI] = true }
            if u { a[.snU] = true }
            if s { a[.snS] = true }
            if code { a[.snCode] = true }
            if sub { a[.snSub] = true }
            if sup { a[.snSup] = true }
            if let color { a[.snColor] = color }
            if let bg { a[.snBg] = bg }
            if let size { a[.snSize] = size }
            if let family { a[.snFamily] = family }
            if let link { a[.snLink] = link }
            return a
        }
    }

    private static let tagPattern = try! NSRegularExpression(pattern: "<(/?)([a-zA-Z0-9]+)([^>]*)>", options: [])

    private static func convert(_ html: String, light: Bool) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var stack: [(tag: String, style: Style)] = []
        var style = Style()
        var lists: [(ordered: Bool, n: Int)] = []
        var atLineStart = true

        func append(_ text: String, marker: String? = nil) {
            guard !text.isEmpty else { return }
            var a = style.attributes()
            if let marker { a[.snMarker] = marker; a.removeValue(forKey: .snLink) }
            out.append(NSAttributedString(string: text, attributes: styled(a, light: light)))
            atLineStart = text.hasSuffix("\n")
        }
        func newLine() { if out.length > 0 && !atLineStart { append("\n") } }

        let ns = html as NSString
        var pos = 0
        for m in tagPattern.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > pos {
                append(decode(ns.substring(with: NSRange(location: pos, length: m.range.location - pos))))
            }
            pos = m.range.location + m.range.length
            let closing = ns.substring(with: m.range(at: 1)) == "/"
            let tag = ns.substring(with: m.range(at: 2)).lowercased()
            let attrs = ns.substring(with: m.range(at: 3))

            if closing {
                // a block that ends gives its line to what comes next (the line break carries the block's look)
                switch tag {
                case "p", "div", "h1", "h2", "h3", "li", "blockquote", "pre", "tr":
                    if !(lists.count > 0 && (tag == "p" || tag == "div")) { newLine() }
                case "ul", "ol": newLine()
                default: break
                }
                if let i = stack.lastIndex(where: { $0.tag == tag }) {
                    style = stack[i].style
                    stack.removeSubrange(i...)
                }
                if tag == "ul" || tag == "ol", !lists.isEmpty { lists.removeLast() }
                continue
            }

            switch tag {
            case "br": append("\n"); continue
            case "hr":
                newLine()
                let keep = style
                style.para = "hr"; style.level = 0
                append("――――――――", marker: nil)
                append("\n")
                style = keep
                continue
            default: break
            }
            let selfClosing = attrs.hasSuffix("/")
            if tag == "span", attrs.contains("todo") {
                append(attrs.contains("data-on=\"1\"") ? todoOn : todoOff, marker: attrs.contains("data-on=\"1\"") ? "todo1" : "todo0")
                if !selfClosing { stack.append((tag, style)) }
                continue
            }
            if selfClosing { continue }
            stack.append((tag, style))
            let dir = attribute(attrs, "dir").flatMap { ["auto", "rtl", "ltr"].contains($0) ? $0 : nil }
            let pid = attribute(attrs, "data-id")
            func block(_ kind: String) {
                newLine()
                if !((kind == "div") && (style.para == "blockquote" || style.para == "pre")) { style.para = kind }
                if kind != "ul" && kind != "ol" { style.level = 0 }
                if let dir { style.dir = dir }
                style.pid = pid
            }
            switch tag {
            case "b", "strong": style.b = true
            case "i", "em": style.i = true
            case "u": style.u = true
            case "s", "strike", "del": style.s = true
            case "code": style.code = true
            case "sub": style.sub = true
            case "sup": style.sup = true
            case "a": style.link = "<a" + attrs + ">"
            case "mark": style.bg = "mark"
            case "h1", "h2", "h3", "pre", "blockquote": block(tag)
            case "p", "div", "tr":
                if lists.isEmpty { block("div") } else if let dir { style.dir = dir }
            case "ul", "ol":
                newLine()
                lists.append((tag == "ol", 0))
                if let dir { style.dir = dir }
            case "li":
                newLine()
                if !lists.isEmpty {
                    lists[lists.count - 1].n += 1
                    let l = lists[lists.count - 1]
                    style.para = l.ordered ? "ol" : "ul"
                    style.level = lists.count
                    if let dir { style.dir = dir }
                    style.pid = pid
                    append(l.ordered ? "\(l.n).\u{00a0}" : bullet, marker: "list")
                }
            default: break
            }
            if let c = cssValue(attrs, "color").flatMap(hexColor) { style.color = c }
            if let c = (cssValue(attrs, "background-color") ?? cssValue(attrs, "background")).flatMap(hexColor) { style.bg = c }
            if let v = cssValue(attrs, "font-size"), let px = Double(v.replacingOccurrences(of: "px", with: "").trimmingCharacters(in: .whitespaces)) {
                style.size = px
            }
            if let v = cssValue(attrs, "font-family") {
                let name = v.components(separatedBy: ",").first?.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) ?? ""
                if !name.isEmpty { style.family = name }
            }
            if let w = cssValue(attrs, "font-weight"), w == "bold" || (Int(w) ?? 0) >= 600 { style.b = true }
            if cssValue(attrs, "font-style") == "italic" { style.i = true }
            if let d = cssValue(attrs, "text-decoration-line") ?? cssValue(attrs, "text-decoration") {
                if d.contains("underline") { style.u = true }
                if d.contains("line-through") { style.s = true }
            }
        }
        if pos < ns.length { append(decode(ns.substring(from: pos))) }
        // no empty line at the end
        while out.length > 0, out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        return out
    }

    private static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s.replacingOccurrences(of: "\n", with: " ") }
        var r = s.replacingOccurrences(of: "\n", with: " ")
        for (k, v) in [("&nbsp;", "\u{00a0}"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'")] {
            r = r.replacingOccurrences(of: k, with: v)
        }
        // numeric ones: &#1234; and &#x4d2;
        if r.contains("&#") {
            let re = try! NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);")
            let ns = r as NSString
            var out = ""
            var last = 0
            for m in re.matches(in: r, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let hex = ns.substring(with: m.range(at: 1)) == "x"
                if let v = UInt32(ns.substring(with: m.range(at: 2)), radix: hex ? 16 : 10), let u = Unicode.Scalar(v) { out.unicodeScalars.append(u) }
                last = m.range.location + m.range.length
            }
            out += ns.substring(from: last)
            r = out
        }
        return r.replacingOccurrences(of: "&amp;", with: "&")
    }

    /// `dir="rtl"` → `rtl`
    private static func attribute(_ attrs: String, _ name: String) -> String? {
        guard let r = attrs.range(of: "\\b\(name)\\s*=\\s*[\"']([^\"']*)[\"']", options: .regularExpression) else { return nil }
        let s = String(attrs[r])
        guard let q = s.firstIndex(where: { $0 == "\"" || $0 == "'" }) else { return nil }
        return String(s[s.index(after: q)...].dropLast())
    }

    /// `style="color: #e5534b"` → `#e5534b`
    private static func cssValue(_ attrs: String, _ prop: String) -> String? {
        guard let r = attrs.range(of: "(^|[\\s;\"'])\(prop)\\s*:\\s*([^;\"']+)", options: .regularExpression) else { return nil }
        let decl = String(attrs[r])
        guard let colon = decl.firstIndex(of: ":") else { return nil }
        return decl[decl.index(after: colon)...].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "&quot;", with: "")
    }

    /// `#abc`, `#aabbcc` or `rgb(…)` → `#aabbcc` (transparent ones are dropped)
    private static func hexColor(_ v: String) -> String? {
        let v = v.trimmingCharacters(in: .whitespaces).lowercased()
        if v.hasPrefix("#") {
            if v.count == 7, UInt32(v.dropFirst(), radix: 16) != nil { return v }
            if v.count == 4 { return "#" + v.dropFirst().map { "\($0)\($0)" }.joined() }
            return nil
        }
        if v.hasPrefix("rgb") {
            let nums = v.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init)
            guard nums.count >= 3 else { return nil }
            if nums.count > 3 && nums[3] == 0 { return nil }
            return String(format: "#%02x%02x%02x", Int(nums[0]) & 0xff, Int(nums[1]) & 0xff, Int(nums[2]) & 0xff)
        }
        return nil
    }

    // MARK: - text → HTML

    /// The text box as HTML for the page file (what the web app reads and writes). Empty text gives "".
    static func html(from s: NSAttributedString) -> String {
        let ns = s.string as NSString
        guard ns.length > 0, s.string.contains(where: { !$0.isWhitespace || $0 == "\u{00a0}" }) || s.string.contains("☐") || s.string.contains("☑") else { return "" }
        var out = ""
        var open: [String] = [] // the lists that are open, outermost first
        func closeLists(to depth: Int) {
            while open.count > depth { out += "</li></\(open.removeLast())>" }
        }
        var lastAttrs: [NSAttributedString.Key: Any] = [:]
        var usedIds = Set<String>()
        for content in lines(ns) {
            // an empty line takes its look from its line break (or the line before it)
            let a: [NSAttributedString.Key: Any] = content.location < ns.length ? s.attributes(at: content.location, effectiveRange: nil) : lastAttrs
            lastAttrs = a
            let para = a[.snPara] as? String ?? "div"
            let dir = a[.snDir] as? String ?? "auto"
            let dirAttr = " dir=\"\(dir)\""
            // the line's id (a line split in two keeps it on the first part only)
            var pid: String?
            if content.length > 0 {
                s.enumerateAttribute(.snPid, in: content, options: []) { v, _, stop in
                    if let v = v as? String { pid = v; stop.pointee = true }
                }
            }
            if let p = pid, usedIds.contains(p) { pid = nil }
            if let p = pid { usedIds.insert(p) }
            let pidAttr = pid.map { " data-id=\"\(escape($0))\"" } ?? ""
            let inner = inline(s, content)
            if para == "ul" || para == "ol" {
                let level = max(1, a[.snLevel] as? Int ?? 1)
                closeLists(to: level)
                if open.count == level, open.last != para { closeLists(to: level - 1) }
                if open.count == level { out += "</li>" }
                while open.count < level { out += "<\(para)\(dirAttr)>"; open.append(para) }
                out += "<li\(dirAttr)\(pidAttr)>" + (inner.isEmpty ? "<br>" : inner)
            } else {
                closeLists(to: 0)
                switch para {
                case "hr": out += "<hr>"
                case "h1", "h2", "h3", "pre", "blockquote": out += "<\(para)\(dirAttr)\(pidAttr)>" + (inner.isEmpty ? "<br>" : inner) + "</\(para)>"
                default: out += "<div\(dirAttr)\(pidAttr)>" + (inner.isEmpty ? "<br>" : inner) + "</div>"
                }
            }
        }
        closeLists(to: 0)
        return out
    }

    /// Every line's range, without its line break (text ending in a line break has an empty last line).
    static func lines(_ ns: NSString) -> [NSRange] {
        var out: [NSRange] = []
        var loc = 0
        while true {
            let r = ns.range(of: "\n", options: [], range: NSRange(location: loc, length: ns.length - loc))
            if r.location == NSNotFound { out.append(NSRange(location: loc, length: ns.length - loc)); break }
            out.append(NSRange(location: loc, length: r.location - loc))
            loc = r.location + 1
        }
        return out
    }

    /// One line's words with their bold, colour, links… (bullets and numbers are left out; to-do boxes are kept).
    private static func inline(_ s: NSAttributedString, _ range: NSRange) -> String {
        guard range.length > 0 else { return "" }
        var out = ""
        var linkOpen: String?
        s.enumerateAttributes(in: range, options: []) { a, r, _ in
            let text = (s.string as NSString).substring(with: r)
            if let m = a[.snMarker] as? String {
                if m == "todo0" || m == "todo1" {
                    if linkOpen != nil { out += "</a>"; linkOpen = nil }
                    out += "<span class=\"todo\" contenteditable=\"false\" data-on=\"\(m == "todo1" ? 1 : 0)\"></span>"
                }
                return
            }
            let link = a[.snLink] as? String
            if link != linkOpen {
                if linkOpen != nil { out += "</a>" }
                if let link { out += link }
                linkOpen = link
            }
            var css: [String] = []
            if let c = a[.snColor] as? String { css.append("color:\(c)") }
            if let bg = a[.snBg] as? String, bg != "mark" { css.append("background-color:\(bg)") }
            if let sz = a[.snSize] as? Double { css.append("font-size:\(sz.rounded() == sz ? String(Int(sz)) : String(sz))px") }
            if let f = a[.snFamily] as? String { css.append("font-family:\"\(f)\"") }
            var opens = "", closes = ""
            func wrap(_ tag: String, _ extra: String = "") { opens += "<\(tag)\(extra)>"; closes = "</\(tag)>" + closes }
            if !css.isEmpty { wrap("span", " style=\"\(escape(css.joined(separator: ";")).replacingOccurrences(of: "&quot;", with: "'"))\"") }
            if (a[.snBg] as? String) == "mark" { wrap("mark") }
            if a[.snB] != nil { wrap("b") }
            if a[.snI] != nil { wrap("i") }
            if a[.snU] != nil { wrap("u") }
            if a[.snS] != nil { wrap("s") }
            if a[.snCode] != nil { wrap("code") }
            if a[.snSub] != nil { wrap("sub") }
            if a[.snSup] != nil { wrap("sup") }
            out += opens + escape(text).replacingOccurrences(of: "\n", with: "<br>") + closes
        }
        if linkOpen != nil { out += "</a>" }
        return out
    }

    /// A text box that is only a link to a page: shown as a small pin, not as text.
    static func isPin(_ html: String) -> Bool {
        html.range(of: #"^\s*<a class="nlink"[^>]*>[^<]*</a>\s*(&nbsp;|\x{00a0})?\s*$"#, options: .regularExpression) != nil
    }

    /// Where a link goes: the page and the line (or "").
    static func linkTarget(_ html: String) -> (page: String, block: String)? {
        func attr(_ name: String) -> String? {
            guard let r = html.range(of: name + #"="([\w-]*)""#, options: .regularExpression) else { return nil }
            return String(html[r]).components(separatedBy: "\"").dropFirst().first
        }
        guard let page = attr("data-p"), !page.isEmpty else { return nil }
        return (page, attr("data-b") ?? "")
    }

    /// The words of a link.
    static func linkLabel(_ html: String) -> String {
        guard let a = html.range(of: ">"), let b = html.range(of: "</a>") , a.upperBound <= b.lowerBound else { return "Link" }
        let t = String(html[a.upperBound..<b.lowerBound])
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? "Link" : t
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - editing helpers

    /// The paragraphs (line ranges, with their line break) that `range` touches.
    static func paragraphs(in s: NSAttributedString, touching range: NSRange) -> [NSRange] {
        let ns = s.string as NSString
        var out: [NSRange] = []
        var loc = min(range.location, ns.length)
        let end = min(range.location + range.length, ns.length)
        repeat {
            let r = ns.lineRange(for: NSRange(location: loc, length: 0))
            out.append(r)
            if r.length == 0 { break }
            loc = r.location + r.length
        } while loc < end
        return out
    }

    /// How many characters at the start of this line are bullets, numbers or to-do boxes.
    static func markerLength(_ s: NSAttributedString, line: NSRange) -> Int {
        var n = 0
        while n < line.length, s.attribute(.snMarker, at: line.location + n, effectiveRange: nil) != nil { n += 1 }
        return n
    }

    /// Give every list line its bullet or number again (and take them off lines that left a list), keeping to-do boxes.
    /// Returns how far the cursor at `cursor` moves.
    static func renumber(_ s: NSMutableAttributedString, light: Bool, cursor: Int) -> (shift: Int, changed: Bool) {
        let ns = s.string as NSString
        // first work out every line's marker, then change them from the last line up (so ranges stay right)
        var changes: [(range: NSRange, text: String, attrs: [NSAttributedString.Key: Any])] = []
        var counters: [Int] = []
        for line in lines(ns) {
            let a: [NSAttributedString.Key: Any] = line.location < ns.length ? s.attributes(at: line.location, effectiveRange: nil) : [:]
            let para = a[.snPara] as? String ?? "div"
            let level = max(1, a[.snLevel] as? Int ?? 1)
            var have = 0
            while have < line.length, (s.attribute(.snMarker, at: line.location + have, effectiveRange: nil) as? String) == "list" { have += 1 }
            var want = ""
            if para == "ul" || para == "ol" {
                while counters.count < level { counters.append(0) }
                if counters.count > level { counters.removeLast(counters.count - level) }
                if para == "ol" { counters[level - 1] += 1; want = "\(counters[level - 1]).\u{00a0}" } else { counters[level - 1] = 0; want = bullet }
            } else {
                counters = []
            }
            let r = NSRange(location: line.location, length: have)
            if ns.substring(with: r) != want {
                var ma = a
                ma[.snMarker] = "list"
                ma.removeValue(forKey: .snLink)
                changes.append((r, want, ma))
            }
        }
        var shift = 0
        for c in changes.reversed() {
            if c.text.isEmpty && c.range.length == 0 { continue }
            s.replaceCharacters(in: c.range, with: NSAttributedString(string: c.text, attributes: styled(c.attrs, light: light)))
            if c.range.location < cursor {
                let delta = (c.text as NSString).length - c.range.length
                // a cursor inside a removed marker goes to where the marker was
                shift += max(delta, c.range.location - cursor)
            }
        }
        return (shift, !changes.isEmpty)
    }
}
