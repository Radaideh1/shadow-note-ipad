import Foundation

/// Regular expressions with short names (built once, used often).
struct Re {
    let re: NSRegularExpression

    init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        re = try! NSRegularExpression(pattern: pattern, options: options)
    }

    struct Match {
        let result: NSTextCheckingResult
        let source: NSString
        var range: NSRange { result.range }
        /// A group's text; "" when it took no part.
        subscript(_ i: Int) -> String { text(result.range(at: i)) }
        subscript(_ name: String) -> String { text(result.range(withName: name)) }
        private func text(_ r: NSRange) -> String { r.location == NSNotFound ? "" : source.substring(with: r) }
    }

    func all(_ s: String) -> [Match] {
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { Match(result: $0, source: ns) }
    }

    func first(_ s: String, from: Int = 0) -> Match? {
        let ns = s as NSString
        guard from <= ns.length else { return nil }
        return re.firstMatch(in: s, range: NSRange(location: from, length: ns.length - from)).map { Match(result: $0, source: ns) }
    }

    func test(_ s: String) -> Bool { first(s) != nil }

    func replace(_ s: String, with template: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: template)
    }

    /// Every match put through `f`.
    func swap(_ s: String, _ f: (Match) -> String) -> String {
        let found = all(s)
        guard !found.isEmpty else { return s }
        let ns = s as NSString
        var out = "", last = 0
        for m in found {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + f(m)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Spaces and line breaks in a row become one space, none at the ends.
    var simplified: String { components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ") }
}

/// A piece of HTML as a tree: tolerant, small, made for text boxes and for what is pasted.
public final class HTMLNode {
    /// empty: a piece of text
    public let tag: String
    public internal(set) var text = ""
    public internal(set) var attrs: [String: String] = [:]
    public internal(set) var kids: [HTMLNode] = []
    /// what stands between its tags, exactly as it was written
    public internal(set) var inner = ""
    fileprivate var start = 0

    init(tag: String) { self.tag = tag }

    func hasClass(_ c: String) -> Bool { (attrs["class"] ?? "").split(separator: " ").contains { $0 == c } }
    public var css: [String: String] { HTML.styles(attrs["style"] ?? "") }

    public var allText: String { tag.isEmpty ? text : kids.map { $0.tag == "br" ? "\n" : $0.allText }.joined() }

    func find(_ name: String) -> HTMLNode? {
        if tag == name { return self }
        for k in kids { if let f = k.find(name) { return f } }
        return nil
    }
}

public enum HTML {
    static let blocks: Set<String> = ["div", "p", "ul", "ol", "li", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "blockquote", "table", "hr"]
    private static let voids: Set<String> = ["br", "hr", "img", "meta", "link", "input", "col"]
    private static let dropped: Set<String> = ["script", "style", "head", "title", "iframe", "object", "svg", "noscript",
                                               "template", "video", "audio", "canvas", "select", "textarea", "button"]
    private static let tagRe = Re(#"<!--.*?-->|<![^>]*>|<(/?)([a-zA-Z][a-zA-Z0-9:-]*)((?:"[^"]*"|'[^']*'|[^'">])*)>"#, .dotMatchesLineSeparators)
    private static let attrRe = Re(#"([^\s=/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?"#)
    private static let entityRe = Re("&(#[xX]?[0-9a-fA-F]+|[a-zA-Z]+);")
    private static let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00a0}"]

    public static func parse(_ html: String) -> HTMLNode {
        let ns = html as NSString
        let root = HTMLNode(tag: "body")
        var stack = [root]
        var last = 0
        var skipping = ""
        func text(to end: Int) {
            guard end > last, skipping.isEmpty else { return }
            let n = HTMLNode(tag: "")
            n.text = decode(ns.substring(with: NSRange(location: last, length: end - last)))
            stack[stack.count - 1].kids.append(n)
        }
        func close(downTo i: Int, at end: Int) {
            while stack.count > i {
                let n = stack.removeLast()
                n.inner = ns.substring(with: NSRange(location: n.start, length: max(0, end - n.start)))
            }
        }
        for m in tagRe.all(html) {
            text(to: m.range.location)
            last = m.range.location + m.range.length
            let tag = m[2].lowercased()
            if tag.isEmpty { continue }
            let closing = m[1] == "/"
            if !skipping.isEmpty {
                if closing && tag == skipping { skipping = "" }
                continue
            }
            if closing {
                if let i = stack.indices.dropFirst().last(where: { stack[$0].tag == tag }) { close(downTo: i, at: m.range.location) }
                continue
            }
            let attrs = m[3]
            if dropped.contains(tag) {
                if !attrs.hasSuffix("/") { skipping = tag }
                continue
            }
            let n = HTMLNode(tag: tag)
            for a in attrRe.all(attrs) { n.attrs[a[1].lowercased()] = decode(a[2] + a[3] + a[4]) }
            n.start = last
            stack[stack.count - 1].kids.append(n)
            if !voids.contains(tag) && !attrs.hasSuffix("/") && stack.count < 200 { stack.append(n) }
        }
        text(to: ns.length)
        close(downTo: 0, at: ns.length)
        return root
    }

    static func styles(_ css: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in css.split(separator: ";") {
            guard let i = part.firstIndex(of: ":") else { continue }
            out[part[..<i].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = part[part.index(after: i)...].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return out
    }

    public static func decode(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return entityRe.swap(s) { m in
            let e = m[1]
            if e.hasPrefix("#") {
                let hex = e.dropFirst().first == "x" || e.dropFirst().first == "X"
                guard let v = UInt32(e.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10), v > 0, let u = Unicode.Scalar(v) else { return m[0] }
                return String(Character(u))
            }
            return named[e] ?? m[0]
        }
    }

    public static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "\u{00a0}", with: "&nbsp;")
    }

    /// Arabic letters, in every form they are written in.
    public static func isArabic(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x600...0x6FF, 0x750...0x77F, 0x8A0...0x8FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF: return true
        default: return false
        }
    }

    static func isLetter(_ u: Unicode.Scalar) -> Bool {
        switch u.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: return true
        default: return false
        }
    }

    static func count(_ s: String) -> (arabic: Int, latin: Int) {
        var ar = 0, latin = 0
        for u in s.unicodeScalars where isLetter(u) && !(0xE000...0xF8FF).contains(u.value) { if isArabic(u) { ar += 1 } else { latin += 1 } }
        return (ar, latin)
    }

    /// Does its first letter run from the right? nil: it has no letters.
    public static func startsArabic(_ s: String) -> Bool? { s.unicodeScalars.first(where: isLetter).map(isArabic) }

    public static func mostlyArabic(_ s: String) -> Bool { let n = count(s); return n.arabic > n.latin }

    private static let bareLine = Re(#"<(div|li|h[1-3]|pre|blockquote|p)((?:\s(?!data-id=)[^\s>]*)*)>"#)
    /// Lines that have no id get one (links point to them).
    static func stamped(_ html: String) -> String { bareLine.swap(html) { "<\($0[1])\($0[2]) data-id=\"\(newId())\">" } }

    // MARK: a box in parts

    /// What a text box is made of: lines of text, and tables between them.
    public enum Part: Equatable {
        case text(String)
        case table(HTMLTable)
    }

    private static let tableTag = Re("<(/?)table(?=[\\s>])", .caseInsensitive)

    public static func parts(_ html: String) -> [Part] {
        guard html.range(of: "<table", options: .caseInsensitive) != nil else { return [.text(html)] }
        let ns = html as NSString
        var out: [Part] = []
        func text(_ a: Int, _ b: Int) {
            let s = ns.substring(with: NSRange(location: a, length: max(0, b - a)))
            let t = parse(s)
            if !t.allText.trimmed.isEmpty || t.find("br") != nil || t.find("hr") != nil || t.find("img") != nil || s.contains("todo") || s.contains("&nbsp;") { out.append(.text(s)) }
        }
        var last = 0, open = 0, depth = 0
        for m in tableTag.all(html) {
            if m[1].isEmpty {
                if depth == 0 { open = m.range.location; text(last, open) }
                depth += 1
            } else if depth > 0 {
                depth -= 1
                guard depth == 0 else { continue }
                let close = ns.range(of: ">", range: NSRange(location: m.range.location, length: ns.length - m.range.location))
                last = close.location == NSNotFound ? ns.length : close.location + 1
                let s = ns.substring(with: NSRange(location: open, length: last - open))
                if let n = parse(s).find("table"), let t = HTMLTable(n) { out.append(.table(t)) } else { out.append(.text(s)) }
            }
        }
        if depth > 0 { // never closed: read to the end
            if let n = parse(ns.substring(from: open)).find("table"), let t = HTMLTable(n) { out.append(.table(t)) }
        } else { text(last, ns.length) }
        return out
    }

    /// Tables inside tables are shown and edited as their words only, so a box with one is left alone.
    public static func hasNestedTables(_ html: String) -> Bool {
        var depth = 0
        for m in tableTag.all(html) {
            depth += m[1].isEmpty ? 1 : -1
            if depth > 1 { return true }
        }
        return false
    }
}
