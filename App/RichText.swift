import UIKit
import ShadowCore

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
    /// `left center right`, when one was chosen for the line
    static let snAlign = NSAttributedString.Key("snAlign")
    /// a formula: its LaTeX (on one U+FFFC), and whether it has a line of its own (`\\[ … \\]`)
    static let snMath = NSAttributedString.Key("snMath")
    static let snMathDisplay = NSAttributedString.Key("snMathDisplay")
    /// in a header cell (bold, in the look's colour; never saved), and in a table that runs from the right
    static let snHead = NSAttributedString.Key("snHead")
    static let snCellRight = NSAttributedString.Key("snCellRight")
    /// a picture among the words: its record's id (on one U+FFFC) and the size its tag says, as Doubles
    static let snPic = NSAttributedString.Key("snPic")
    static let snPicW = NSAttributedString.Key("snPicW")
    static let snPicH = NSAttributedString.Key("snPicH")
    /// of the whole box, from OneNote (never saved with the words): the size of letters that have none, the least line height
    static let snBase = NSAttributedString.Key("snBase")
    static let snLeast = NSAttributedString.Key("snLeast")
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

    /// Where the text stands: in a header cell, in a table that runs from the right, in a box with sizes of its own.
    struct Place: Equatable {
        var head = false, right = false
        var size: Double?, least: Double?
        var attributes: [NSAttributedString.Key: Any] {
            var a: [NSAttributedString.Key: Any] = [:]
            if head { a[.snHead] = true }
            if right { a[.snCellRight] = true }
            if let size { a[.snBase] = size }
            if let least { a[.snLeast] = least }
            return a
        }
    }

    static func attributed(_ html: String, lightPage: Bool = false, place: Place = Place()) -> NSAttributedString {
        let key = (lightPage ? "L" : "D") + (place.head ? "h" + ThemeStore.shared.accentHex : "") + (place.right ? "r" : "") + sizeKey(place) + "|" + html
        if let c = cache[key] { return c }
        let out = convert(html, light: lightPage, place: place)
        if cache.count > 600 { cache.removeAll() }
        cache[key] = out
        return out
    }

    static func sizeKey(_ p: Place) -> String { p.size == nil && p.least == nil ? "" : "s\(p.size ?? 0)l\(p.least ?? -1)" }

    /// How a line looks that has no letters yet (an empty cell can have a direction and an alignment).
    static func emptyLook(_ html: String, place: Place = Place()) -> [NSAttributedString.Key: Any] {
        var a = place.attributes
        a[.snPara] = "div"
        a[.snDir] = "auto"
        if let n = HTML.parse(html).kids.last(where: { !$0.tag.isEmpty }) {
            if ["h1", "h2", "h3", "pre", "blockquote"].contains(n.tag) { a[.snPara] = n.tag }
            if let d = n.attrs["dir"], ["rtl", "ltr"].contains(d) { a[.snDir] = d }
            if let t = n.css["text-align"], ["left", "center", "right"].contains(t) { a[.snAlign] = t }
            // the size an empty line was given
            var k: HTMLNode? = n
            while let x = k {
                if x.tag == "span" {
                    if let px = x.css["font-size"].flatMap({ Double($0.replacingOccurrences(of: "px", with: "")) }) { a[.snSize] = px }
                    if let f = x.css["font-family"]?.components(separatedBy: ",").first?.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")), !f.isEmpty { a[.snFamily] = f }
                }
                k = x.kids.first
            }
        }
        return a
    }

    /// Boxes the iPad can't edit without losing something (a table inside a table).
    static func canEdit(_ html: String) -> Bool { !HTML.hasNestedTables(html) }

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
        let head = a[.snHead] != nil
        let bold = a[.snB] != nil || head, italic = a[.snI] != nil
        let code = a[.snCode] != nil || para == "pre"
        let small = a[.snSub] != nil || a[.snSup] != nil
        let heading = para == "h1" ? 1 : para == "h2" ? 2 : para == "h3" ? 3 : 0
        let body: Double = a[.snBase] as? Double ?? defaultSize
        let usual: Double = heading == 1 ? 28 : heading == 2 ? 23 : heading == 3 ? 20 : code ? 15 : body
        var size = CGFloat(a[.snSize] as? Double ?? usual)
        if small { size *= 0.75 }
        out[.font] = font(family: a[.snFamily] as? String, size: size, bold: bold || heading > 0, italic: italic, mono: code,
                          semibold: heading == 3 && !bold)
        let isLink = a[.snLink] != nil
        let ink = light ? inkOnLight : Self.ink
        let quoteC = light ? quoteOnLight : Self.quote
        let linkC = light ? linkOnLight : Self.link
        out[.foregroundColor] = (a[.snColor] as? String).flatMap(color(hex:)) ?? (isLink ? linkC : head ? (color(hex: ThemeStore.shared.accentHex) ?? ink) : para == "blockquote" ? quoteC : ink)
        if a[.snU] != nil || isLink { out[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if a[.snS] != nil { out[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let bg = a[.snBg] as? String {
            out[.backgroundColor] = bg == "mark" ? UIColor(red: 1, green: 0.88, blue: 0.3, alpha: 0.35) : color(hex: bg)
        }
        if a[.snSup] != nil { out[.baselineOffset] = size * 0.45 }
        if a[.snSub] != nil { out[.baselineOffset] = -size * 0.2 }

        let p = NSMutableParagraphStyle()
        let lh: CGFloat = max(heading == 1 ? 36 : heading == 2 ? 32 : 28, ceil(size * 1.35))
        if let least = a[.snLeast] as? Double {
            p.minimumLineHeight = least > 0 ? max(CGFloat(least), ceil(size * 1.35)) : 0
            p.maximumLineHeight = p.minimumLineHeight
        } else {
            p.minimumLineHeight = lh
            p.maximumLineHeight = lh
        }
        p.alignment = .natural
        switch a[.snDir] as? String {
        case "rtl": p.baseWritingDirection = .rightToLeft; p.alignment = .right
        case "ltr": p.baseWritingDirection = .leftToRight; p.alignment = .left
        default:
            p.baseWritingDirection = .natural
            // in a table that runs from the right, numbers and Latin words stand at the right too
            if a[.snCellRight] != nil { p.alignment = .right }
        }
        switch a[.snAlign] as? String {
        case "left": p.alignment = .left
        case "center": p.alignment = .center
        case "right": p.alignment = .right
        default: break
        }
        if para == "ul" || para == "ol" {
            p.firstLineHeadIndent = 4 + CGFloat(max(0, level - 1)) * 26
            p.headIndent = CGFloat(max(1, level)) * 26
        } else if para == "blockquote" {
            p.firstLineHeadIndent = 14
            p.headIndent = 14
        }
        out[.paragraphStyle] = p
        if let tex = a[.snMath] as? String {
            out[.attachment] = MathAttachment(tex: tex, display: a[.snMathDisplay] != nil, size: size * 1.12)
            out.removeValue(forKey: .underlineStyle)
        }
        if let id = a[.snPic] as? String, let w = a[.snPicW] as? Double, let h = a[.snPicH] as? Double {
            out[.attachment] = PictureAttachment(id: id, size: CGSize(width: w, height: h))
            for k in [NSAttributedString.Key.underlineStyle, .strikethroughStyle, .backgroundColor, .baselineOffset] { out.removeValue(forKey: k) }
        }
        return out
    }

    /// A line whose direction is "auto" runs, and stands, as its first letter says.
    private static func direct(_ p: NSMutableParagraphStyle, _ words: String, _ a: [NSAttributedString.Key: Any]) {
        guard !["rtl", "ltr"].contains(a[.snDir] as? String ?? "auto") else { return }
        let arabic = HTML.startsArabic(words)
        p.baseWritingDirection = arabic.map { $0 ? .rightToLeft : .leftToRight } ?? .natural
        guard a[.snAlign] == nil else { return }
        p.alignment = a[.snCellRight] != nil ? .right : arabic.map { $0 ? .right : .left } ?? .natural
    }

    /// Lines with formulas grow as tall as they need, and a formula alone on its line stands in the middle.
    /// Lines without a direction of their own go by their first letter.
    static func fitFormulas(_ s: NSMutableAttributedString, light: Bool) {
        let ns = s.string as NSString
        var loc = 0
        while loc < ns.length {
            let line = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            loc = line.location + max(1, line.length)
            guard let style = s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle else { continue }
            let words = ns.substring(with: line)
            guard words.contains("\u{fffc}") else {
                if style.paragraphSpacing != 0 || (style.maximumLineHeight == 0 && (s.attribute(.snLeast, at: line.location, effectiveRange: nil) as? Double) != 0) { restyle(s, range: line, light: light) }
                guard let now = s.attribute(.paragraphStyle, at: line.location, effectiveRange: nil) as? NSParagraphStyle,
                      let want = now.mutableCopy() as? NSMutableParagraphStyle else { continue }
                direct(want, words, s.attributes(at: line.location, effectiveRange: nil))
                if want != now { s.addAttribute(.paragraphStyle, value: want, range: line) }
                continue
            }
            let alone = words.trimmingCharacters(in: .whitespacesAndNewlines) == "\u{fffc}"
                && s.attribute(.snMathDisplay, at: ns.range(of: "\u{fffc}", options: [], range: line).location, effectiveRange: nil) != nil
            let look = styled(s.attributes(at: line.location, effectiveRange: nil), light: light)[.paragraphStyle] as? NSParagraphStyle
            guard let want = look?.mutableCopy() as? NSMutableParagraphStyle else { continue }
            want.maximumLineHeight = 0
            want.paragraphSpacing = 2
            direct(want, words, s.attributes(at: line.location, effectiveRange: nil))
            if alone, s.attribute(.snAlign, at: line.location, effectiveRange: nil) == nil { want.alignment = .center }
            if want != style { s.addAttribute(.paragraphStyle, value: want, range: line) }
        }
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

    /// `#rrggbb`, `rgb(…)` or `rgba(…)`
    static func color(hex: String) -> UIColor? {
        let v = hex.trimmingCharacters(in: .whitespaces)
        if v.hasPrefix("rgb") {
            let n = v.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init)
            guard n.count >= 3 else { return nil }
            return UIColor(red: n[0] / 255, green: n[1] / 255, blue: n[2] / 255, alpha: n.count > 3 ? n[3] : 1)
        }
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
        var align: String?
        var place = Place()

        func attributes() -> [NSAttributedString.Key: Any] {
            var a = place.attributes
            a[.snPara] = para
            a[.snDir] = dir
            if let align { a[.snAlign] = align }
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

    private static func convert(_ html: String, light: Bool, place: Place) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var stack: [(tag: String, style: Style)] = []
        var style = Style()
        style.place = place
        var lists: [(ordered: Bool, n: Int)] = []
        var atLineStart = true
        // a <br> that something follows is a line break inside the line; at the end of a line it only holds it open
        var pendingBreak = false
        // an empty line has the size its break was given
        var breakLook: [NSAttributedString.Key: Any] = [:]

        func put(_ text: String, _ a: [NSAttributedString.Key: Any]) {
            guard !text.isEmpty else { return }
            out.append(NSAttributedString(string: text, attributes: styled(a, light: light)))
            atLineStart = text.hasSuffix("\n")
        }
        func flush() { if pendingBreak { pendingBreak = false; put("\u{2028}", style.attributes()) } }
        func marker(_ text: String, _ kind: String) {
            flush()
            var a = style.attributes()
            a[.snMarker] = kind
            a.removeValue(forKey: .snLink)
            put(text, a)
        }
        /// Text between two tags, as it stands in the HTML.
        func words(_ raw: String) {
            var text = raw
            if style.para == "pre" {
                text = HTML.decode(raw.replacingOccurrences(of: "\r", with: "")).replacingOccurrences(of: "\n", with: "\u{2028}")
            } else {
                text = raw.replacingOccurrences(of: "[ \\t\\r\\n]+", with: " ", options: .regularExpression)
                if (atLineStart || pendingBreak || out.length == 0), text.hasPrefix(" ") { text.removeFirst() }
                text = HTML.decode(text)
            }
            guard !text.isEmpty else { return }
            flush()
            let a = style.attributes()
            guard style.para != "pre", !style.code, text.contains("\\") else { put(text, a); return }
            let ns = text as NSString
            var last = 0
            for f in PasteHTML.formulas(in: text) {
                put(ns.substring(with: NSRange(location: last, length: f.range.location - last)), a)
                var m = a
                m[.snMath] = f.tex
                if f.display { m[.snMathDisplay] = true }
                put("\u{fffc}", m)
                last = f.range.location + f.range.length
            }
            put(ns.substring(from: last), a)
        }
        /// The line ends here, if there is one.
        func newLine() {
            if pendingBreak {
                pendingBreak = false
                put("\n", breakLook)
            } else if out.length > 0 && !atLineStart { put("\n", style.attributes()) }
        }

        let ns = html as NSString
        var pos = 0
        for m in tagPattern.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > pos {
                words(ns.substring(with: NSRange(location: pos, length: m.range.location - pos)))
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
            case "br":
                if stack.isEmpty { pendingBreak = false; put("\n", style.attributes()) } else { flush(); pendingBreak = true; breakLook = style.attributes() }
                continue
            case "img":
                // one without an id of ours is none; one whose picture is missing keeps its room
                if let t = TextPictures.read("<img" + attrs + ">") {
                    flush()
                    var a = style.attributes()
                    a.removeValue(forKey: .snLink)
                    a[.snPic] = t.id
                    a[.snPicW] = t.w
                    a[.snPicH] = t.h
                    put("\u{fffc}", a)
                }
                continue
            case "hr":
                newLine()
                let keep = style
                style.para = "hr"; style.level = 0
                put("――――――――", style.attributes())
                put("\n", style.attributes())
                style = keep
                continue
            default: break
            }
            let selfClosing = attrs.hasSuffix("/")
            if tag == "span", attrs.contains("todo") {
                marker(attrs.contains("data-on=\"1\"") ? todoOn : todoOff, attrs.contains("data-on=\"1\"") ? "todo1" : "todo0")
                if !selfClosing { stack.append((tag, style)) }
                continue
            }
            if selfClosing { continue }
            stack.append((tag, style))
            let dir = attribute(attrs, "dir").flatMap { ["auto", "rtl", "ltr"].contains($0) ? $0 : nil }
            let pid = attribute(attrs, "data-id")
            let align = cssValue(attrs, "text-align").flatMap { ["left", "center", "right"].contains($0) ? $0 : nil }
            func block(_ kind: String) {
                newLine()
                if !((kind == "div") && (style.para == "blockquote" || style.para == "pre")) { style.para = kind }
                if kind != "ul" && kind != "ol" { style.level = 0 }
                if let dir { style.dir = dir }
                if let align { style.align = align }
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
                    if let align { style.align = align }
                    style.pid = pid
                    marker(l.ordered ? "\(l.n).\u{00a0}" : bullet, "list")
                }
            default: break
            }
            if let c = cssValue(attrs, "color").flatMap(cssColor) { style.color = c }
            if let c = (cssValue(attrs, "background-color") ?? cssValue(attrs, "background")).flatMap(cssColor) { style.bg = c }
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
        if pos < ns.length { words(ns.substring(from: pos)) }
        newLine()
        // the last line's break is not a line of its own
        if out.string.hasSuffix("\n") { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        freeSpaces(out)
        fitFormulas(out, light: light)
        return out
    }

    private static func endsWords(_ ns: NSString, _ s: NSAttributedString, _ i: Int) -> Bool {
        guard i >= 0, i < ns.length else { return true }
        let c = ns.character(at: i)
        return c == 0x20 || c == 0xa0 || c == 0x2028 || c == 0x0a || s.attribute(.snMarker, at: i, effectiveRange: nil) != nil
    }

    /// Fixed spaces that stand for several in a row, or for one at the end of a line, are ordinary again.
    private static func freeSpaces(_ s: NSMutableAttributedString) {
        let ns = NSString(string: s.string)
        guard s.string.contains("\u{00a0}") else { return }
        for i in 0..<ns.length where ns.character(at: i) == 0xa0 && s.attribute(.snMarker, at: i, effectiveRange: nil) == nil {
            if endsWords(ns, s, i - 1) || endsWords(ns, s, i + 1) { s.replaceCharacters(in: NSRange(location: i, length: 1), with: " ") }
        }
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
        // (a font's name stands in quotes of its own: font-family:'Calibri')
        let attrs = attrs.replacingOccurrences(of: "&quot;", with: "'")
        guard let r = attrs.range(of: "(^|[\\s;\"'])\(prop)\\s*:\\s*[\"']?([^;\"']+)", options: .regularExpression) else { return nil }
        let decl = String(attrs[r])
        guard let colon = decl.firstIndex(of: ":") else { return nil }
        return decl[decl.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n\"'"))
    }

    /// `#abc` → `#aabbcc`; `rgb(…)` → `#aabbcc`; see-through colours stay as they are, invisible ones are dropped
    private static func cssColor(_ v: String) -> String? {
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
            if nums.count > 3 && nums[3] < 1 { return v }
            return String(format: "#%02x%02x%02x", Int(nums[0]) & 0xff, Int(nums[1]) & 0xff, Int(nums[2]) & 0xff)
        }
        return nil
    }

    // MARK: - text → HTML

    /// Nothing but spaces and empty lines.
    static func isBlank(_ s: NSAttributedString) -> Bool {
        !s.string.contains { !$0.isWhitespace } && !s.string.contains("\u{00a0}")
    }

    /// Every line gets an id of its own (links point to them); of two with the same one, the first keeps it.
    static func stamp(_ s: NSMutableAttributedString) {
        let ns = NSString(string: s.string)
        var used = Set<String>()
        for line in lines(ns) where line.length > 0 {
            var pid: String?
            s.enumerateAttribute(.snPid, in: line, options: []) { v, _, stop in if let v = v as? String { pid = v; stop.pointee = true } }
            let own = pid.map { !used.contains($0) } ?? false
            let id = own ? pid! : newId()
            used.insert(id)
            if !own { s.addAttribute(.snPid, value: id, range: line) }
        }
    }

    /// The text as HTML for the page file (what every version reads and writes). Empty text gives "", unless
    /// `keepEmpty`. `typing`: the look of an empty last line. `cell`: one simple line in a table needs no id.
    static func html(from s: NSAttributedString, typing: [NSAttributedString.Key: Any] = [:], keepEmpty: Bool = false, cell: Bool = false) -> String {
        let ns = s.string as NSString
        if !keepEmpty, ns.length == 0 || isBlank(s) { return "" }
        var out = ""
        var open: [String] = [] // the lists that are open, outermost first
        func closeLists(to depth: Int) {
            while open.count > depth { out += "</li></\(open.removeLast())>" }
        }
        var lastAttrs = typing
        var usedIds = Set<String>()
        let all = lines(ns)
        for content in all {
            // an empty line takes its look from its line break (or the line before it)
            let a: [NSAttributedString.Key: Any] = content.location < ns.length ? s.attributes(at: content.location, effectiveRange: nil) : typing.isEmpty ? lastAttrs : typing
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
            } else if content.location < ns.length { pid = a[.snPid] as? String } // an empty line keeps it in its line break
            if let p = pid, usedIds.contains(p) { pid = nil }
            if let p = pid { usedIds.insert(p) }
            if cell, all.count == 1, para == "div" { pid = nil } else if pid == nil, !cell { pid = newId() }
            let pidAttr = (pid.map { " data-id=\"\(escape($0))\"" } ?? "") + ((a[.snAlign] as? String).map { " style=\"text-align:\($0)\"" } ?? "")
            var inner = inline(s, content, pre: para == "pre")
            // in a box with sizes of its own an empty line keeps its size
            if content.length == 0, a[.snBase] != nil || a[.snLeast] != nil {
                let c = css(a, colours: false)
                if !c.isEmpty { inner = "<span style=\"\(c)\"><br></span>" }
            }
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

    /// The style of a `<span>`: colours, size and font.
    private static func css(_ a: [NSAttributedString.Key: Any], colours: Bool = true) -> String {
        var css: [String] = []
        if colours, let c = a[.snColor] as? String { css.append("color:\(c)") }
        if colours, let bg = a[.snBg] as? String, bg != "mark" { css.append("background-color:\(bg)") }
        if let sz = a[.snSize] as? Double { css.append("font-size:\(sz.rounded() == sz ? String(Int(sz)) : String(sz))px") }
        if let f = a[.snFamily] as? String { css.append("font-family:\"\(f)\"") }
        return escape(css.joined(separator: ";")).replacingOccurrences(of: "&quot;", with: "'")
    }

    /// One line's words with their bold, colour, links… (bullets and numbers are left out; to-do boxes are kept).
    private static func inline(_ s: NSAttributedString, _ range: NSRange, pre: Bool) -> String {
        guard range.length > 0 else { return "" }
        let ns = s.string as NSString
        let end = range.location + range.length
        /// HTML joins spaces into one and drops those at the ends: the ones that count are written as fixed.
        func spaced(_ r: NSRange) -> String {
            let t = ns.substring(with: r)
            guard !pre, t.contains(" ") else { return t }
            var u = Array(t.utf16)
            for k in u.indices where u[k] == 0x20 {
                let at = r.location + k
                if at == range.location || endsWords(ns, s, at - 1) || at + 1 >= end || ns.character(at: at + 1) == 0x2028 { u[k] = 0xa0 }
            }
            return String(decoding: u, as: UTF16.self)
        }
        var out = ""
        var linkOpen: String?
        s.enumerateAttributes(in: range, options: []) { a, r, _ in
            if let m = a[.snMarker] as? String {
                if m == "todo0" || m == "todo1" {
                    if linkOpen != nil { out += "</a>"; linkOpen = nil }
                    out += "<span class=\"todo\" contenteditable=\"false\" data-on=\"\(m == "todo1" ? 1 : 0)\"></span>"
                }
                return
            }
            if let id = a[.snPic] as? String, let w = a[.snPicW] as? Double, let h = a[.snPicH] as? Double {
                if linkOpen != nil { out += "</a>"; linkOpen = nil }
                out += TextPictures.Tag(id: id, w: w, h: h).html
                return
            }
            let link = a[.snLink] as? String
            if link != linkOpen {
                if linkOpen != nil { out += "</a>" }
                if let link { out += link }
                linkOpen = link
            }
            let css = Self.css(a)
            var opens = "", closes = ""
            func wrap(_ tag: String, _ extra: String = "") { opens += "<\(tag)\(extra)>"; closes = "</\(tag)>" + closes }
            if !css.isEmpty { wrap("span", " style=\"\(css)\"") }
            if (a[.snBg] as? String) == "mark" { wrap("mark") }
            if a[.snB] != nil { wrap("b") }
            if a[.snI] != nil { wrap("i") }
            if a[.snU] != nil { wrap("u") }
            if a[.snS] != nil { wrap("s") }
            if a[.snCode] != nil { wrap("code") }
            if a[.snSub] != nil { wrap("sub") }
            if a[.snSup] != nil { wrap("sup") }
            var words: String
            if let tex = a[.snMath] as? String {
                words = String(repeating: escape(a[.snMathDisplay] != nil ? "\\[" + tex + "\\]" : "\\(" + tex + "\\)"), count: r.length)
            } else {
                words = escape(spaced(r)).replacingOccurrences(of: "\u{fffc}", with: "").replacingOccurrences(of: "\u{2028}", with: pre ? "\n" : "<br>")
            }
            out += opens + words + closes
        }
        if linkOpen != nil { out += "</a>" }
        // a break at the very end is only seen with another one after it
        if !pre, ns.character(at: end - 1) == 0x2028 { out += "<br>" }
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

    static func escape(_ s: String) -> String { HTML.escape(s) }

    /// The words for other apps: formulas as LaTeX, no bullets of ours lost.
    static func plain(_ s: NSAttributedString) -> String {
        var out = ""
        s.enumerateAttributes(in: NSRange(location: 0, length: s.length), options: []) { a, r, _ in
            if let tex = a[.snMath] as? String { out += "\\(" + tex + "\\)" } else if a[.snPic] == nil { out += (s.string as NSString).substring(with: r) }
        }
        return out.replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{00a0}", with: " ")
    }

    /// The same for a whole box; cells of a table are parted by tabs.
    static func plain(html: String) -> String {
        HTML.parts(html).map { p -> String in
            switch p {
            case .text(let h): return plain(attributed(h))
            case .table(let t): return t.plainText()
            }
        }.joined(separator: "\n")
    }

    // MARK: - editing helpers

    /// The paragraphs (line ranges, with their line break) that `range` touches.
    static func paragraphs(in s: NSAttributedString, touching range: NSRange) -> [NSRange] {
        let ns = s.string as NSString
        var out: [NSRange] = []
        var loc = min(range.location, ns.length)
        let end = min(range.location + range.length, ns.length)
        repeat {
            let r = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            out.append(r)
            if r.length == 0 { break }
            loc = r.location + r.length
        } while loc < end
        return out
    }

    private static let lineKeys: [NSAttributedString.Key] = [.snPara, .snLevel, .snDir, .snAlign, .snPid]

    /// After pasting, a line can be made of two halves: all of it takes the kind of its first letter.
    static func evenLines(_ s: NSMutableAttributedString, light: Bool) {
        let ns = NSString(string: s.string)
        var loc = 0
        while loc < ns.length {
            let line = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            loc = line.location + max(1, line.length)
            let first = s.attributes(at: line.location, effectiveRange: nil)
            s.enumerateAttributes(in: line, options: []) { a, r, _ in
                guard lineKeys.contains(where: { "\(a[$0] ?? "")" != "\(first[$0] ?? "")" }) else { return }
                var m = a
                for k in lineKeys { m[k] = first[k] }
                s.setAttributes(styled(m, light: light), range: r)
            }
        }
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
