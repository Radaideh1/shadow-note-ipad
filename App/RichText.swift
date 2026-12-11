import UIKit

/// Turns the HTML of a text box (the small set of tags Shadow Note uses) into styled text.
/// Written by hand on purpose: Apple's HTML importer starts a web engine and can freeze the app.
enum RichText {
    static let ink = UIColor(red: 233 / 255, green: 233 / 255, blue: 235 / 255, alpha: 1)
    static let link = UIColor(red: 121 / 255, green: 176 / 255, blue: 255 / 255, alpha: 1)
    static let quote = UIColor(red: 184 / 255, green: 184 / 255, blue: 192 / 255, alpha: 1)

    private static var cache: [String: NSAttributedString] = [:]

    /// Text on light pages: dark ink, darker quotes and links.
    static let inkOnLight = UIColor(red: 29 / 255, green: 29 / 255, blue: 31 / 255, alpha: 1)
    static let quoteOnLight = UIColor(red: 90 / 255, green: 90 / 255, blue: 98 / 255, alpha: 1)
    static let linkOnLight = UIColor(red: 30 / 255, green: 100 / 255, blue: 210 / 255, alpha: 1)

    static func attributed(_ html: String, lightPage: Bool = false) -> NSAttributedString {
        let ink = lightPage ? inkOnLight : Self.ink
        let quote = lightPage ? quoteOnLight : Self.quote
        let link = lightPage ? linkOnLight : Self.link
        let key = (lightPage ? "L" : "D") + html
        if let c = cache[key] { return c }
        let out = convert(html, ink: ink, quote: quote, link: link)
        if cache.count > 400 { cache.removeAll() }
        cache[key] = out
        return out
    }

    private struct Style {
        var bold = false, italic = false, underline = false, strike = false, code = false
        var heading = 0
        var color: UIColor?
        var background: UIColor?
        var link = false
        var quote = false
    }

    private static func convert(_ html: String, ink: UIColor, quote: UIColor, link: UIColor) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var stack: [(tag: String, style: Style)] = []
        var style = Style()
        var lists: [(ordered: Bool, n: Int)] = []
        var atLineStart = true

        func paragraph(_ s: Style) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle()
            let lh: CGFloat = s.heading == 1 ? 36 : s.heading == 2 ? 32 : 28
            p.minimumLineHeight = lh
            p.maximumLineHeight = lh
            p.alignment = .natural
            p.baseWritingDirection = .natural
            if !lists.isEmpty { p.headIndent = 26; p.firstLineHeadIndent = 4 }
            return p
        }

        func font(_ s: Style) -> UIFont {
            if s.code { return UIFont.monospacedSystemFont(ofSize: 15, weight: s.bold ? .bold : .regular) }
            let size: CGFloat = s.heading == 1 ? 28 : s.heading == 2 ? 23 : s.heading == 3 ? 20 : 18
            var weight: UIFont.Weight = s.heading > 0 ? .bold : (s.bold ? .bold : .regular)
            if s.heading == 3 { weight = .semibold }
            var f = UIFont.systemFont(ofSize: size, weight: weight)
            if s.italic, let d = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(.traitItalic)) {
                f = UIFont(descriptor: d, size: size)
            }
            return f
        }

        func append(_ text: String) {
            guard !text.isEmpty else { return }
            var a: [NSAttributedString.Key: Any] = [.font: font(style), .paragraphStyle: paragraph(style),
                                                    .foregroundColor: style.color ?? (style.link ? link : style.quote ? quote : ink)]
            if style.underline || style.link { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if style.strike { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let bg = style.background { a[.backgroundColor] = bg }
            out.append(NSAttributedString(string: text, attributes: a))
            atLineStart = text.hasSuffix("\n")
        }

        func newLine() { if out.length > 0 && !atLineStart { append("\n") } }

        // the parts: tags and the text between them
        let pattern = try! NSRegularExpression(pattern: "<(/?)([a-zA-Z0-9]+)([^>]*)>", options: [])
        let ns = html as NSString
        var pos = 0
        for m in pattern.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > pos {
                let raw = ns.substring(with: NSRange(location: pos, length: m.range.location - pos))
                append(decode(raw))
            }
            pos = m.range.location + m.range.length
            let closing = ns.substring(with: m.range(at: 1)) == "/"
            let tag = ns.substring(with: m.range(at: 2)).lowercased()
            let attrs = ns.substring(with: m.range(at: 3))

            if closing {
                if let i = stack.lastIndex(where: { $0.tag == tag }) {
                    style = stack[i].style
                    stack.removeSubrange(i...)
                }
                switch tag {
                case "p", "div", "h1", "h2", "h3", "li", "blockquote", "pre", "tr": newLine()
                case "ul", "ol": if !lists.isEmpty { lists.removeLast() }; newLine()
                default: break
                }
                continue
            }

            switch tag {
            case "br": append("\n"); continue
            case "hr": newLine(); append("――――――――\n"); continue
            case "span" where attrs.contains("todo"):
                append(attrs.contains("data-on=\"1\"") ? "☑\u{00a0}" : "☐\u{00a0}")
                continue
            default: break
            }

            if attrs.hasSuffix("/") { continue } // self-closing
            stack.append((tag, style))
            switch tag {
            case "b", "strong": style.bold = true
            case "i", "em": style.italic = true
            case "u": style.underline = true
            case "s", "strike", "del": style.strike = true
            case "code", "pre": style.code = true
            case "a": style.link = true
            case "mark": style.background = UIColor(red: 1, green: 0.88, blue: 0.3, alpha: 0.35)
            case "blockquote": newLine(); style.quote = true
            case "h1": newLine(); style.heading = 1
            case "h2": newLine(); style.heading = 2
            case "h3": newLine(); style.heading = 3
            case "p", "div", "tr": newLine()
            case "ul": newLine(); lists.append((false, 0))
            case "ol": newLine(); lists.append((true, 0))
            case "li":
                newLine()
                if !lists.isEmpty {
                    lists[lists.count - 1].n += 1
                    let l = lists[lists.count - 1]
                    append(l.ordered ? "\(l.n). " : "•  ")
                }
            default: break
            }
            if let c = cssColor(attrs, "color") { style.color = c }
            if let c = cssColor(attrs, "background-color") ?? cssColor(attrs, "background") { style.background = c }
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

    /// `style="color: #e5534b"` or `rgb(…)`
    private static func cssColor(_ attrs: String, _ prop: String) -> UIColor? {
        guard let r = attrs.range(of: "\(prop)\\s*:\\s*([^;\"']+)", options: .regularExpression) else { return nil }
        let decl = String(attrs[r])
        guard let colon = decl.firstIndex(of: ":") else { return nil }
        let v = decl[decl.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        if v.hasPrefix("#"), v.count == 7, let n = UInt32(v.dropFirst(), radix: 16) {
            return UIColor(red: CGFloat(n >> 16 & 0xff) / 255, green: CGFloat(n >> 8 & 0xff) / 255, blue: CGFloat(n & 0xff) / 255, alpha: 1)
        }
        if v.hasPrefix("rgb") {
            let nums = v.components(separatedBy: CharacterSet(charactersIn: "0123456789.").inverted).compactMap(Double.init)
            if nums.count >= 3 {
                return UIColor(red: nums[0] / 255, green: nums[1] / 255, blue: nums[2] / 255, alpha: nums.count > 3 ? nums[3] : 1)
            }
        }
        return nil
    }
}
