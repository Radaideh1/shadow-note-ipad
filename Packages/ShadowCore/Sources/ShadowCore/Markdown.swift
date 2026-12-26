import Foundation

/// Markdown and LaTeX, as ChatGPT and other assistants write them, turned into the HTML of a text box.
public enum Markdown {
    // a formula or a piece of code set aside while the rest is read: open, its number, shut
    fileprivate static let open: Character = "\u{E000}", shut: Character = "\u{E001}"
    fileprivate static let escaped: UInt32 = 0xE100

    /// Every way a formula is written. Leftmost first, so a bracket inside one is never taken for another.
    fileprivate static let formulas = Re(
        #"(?<a>\\{1,2})\[(?<d1>.+?)\\{1,2}\]"#                                    // \[ … \], also with doubled backslashes
        + #"|(?<b>\\{1,2})\((?<i1>.+?)\\{1,2}\)"#                                 // \( … \)
        + #"|\$\$(?<d2>.+?)\$\$"#                                                 // $$ … $$
        + #"|(?<d3>\\begin\{(?<env>align|equation|gather|aligned|gathered|multline|eqnarray|cases|[pbvBV]?matrix)(?<star>\*?)\}.*?\\end\{\k<env>\k<star>\})"#
        + #"|(?<![\\$\w])\$(?=\S)(?<i2>[^$\n]{1,400}?)(?<=\S)\$(?![\w$])"#        // $ … $
        // the backslashes lost on the way: [ … ] and ( … ) around something that is plainly LaTeX
        + #"|(?:(?<=\n)|^)[ \t]*\[[ \t]*\n(?<d4>(?:(?!\n[ \t]*\n).)+?)\n[ \t]*\][ \t]*(?=\n|$)"#
        + #"|(?:(?<=\n)|^)[ \t]*\[ (?<d5>[^\n]*(?:\\[a-zA-Z]|[\^_=])[^\n]*) \][ \t]*(?=\n|$)"#
        + #"|(?<![\w\\}])\((?<i3>(?:[^()\n]|\([^()\n]*\))*\\[a-zA-Z]+(?:[^()\n]|\([^()\n]*\))*)\)"#,
        .dotMatchesLineSeparators)

    private static let sign = Re(#"[\\\^_={}+*/<>]"#), money = Re(#"^\d[\d.,]*( \w+)*$"#), word = Re("[A-Za-z]{4,} [A-Za-z]{3,}")
    fileprivate static func isDollarFormula(_ s: String) -> Bool {
        if money.test(s) { return false }
        if sign.test(s) { return s.contains("\\") || !word.test(s) }
        return s.count <= 3
    }

    fileprivate static let tableRule = Re(#"^\s*\|?\s*:?-{1,}:?\s*(\|\s*:?-{1,}:?\s*)*\|?\s*$"#)
    fileprivate static let listItem = Re(#"^(\s*)(?:([-*+•])|(\d{1,3})[.)])\s+(.*)$"#)
    private static let mark = Re(#"(^|\n)#{1,6} \S|\*\*\S[^\n]*?\*\*|(^|\n)\s*(```|~~~)|(^|\n)> \S|(^|\n)\s*- \[[ xX]\] "#)

    fileprivate static func tabTable(_ lines: [String], _ i: Int) -> Bool {
        let n = lines[i].filter { $0 == "\t" }.count
        return n > 0 && i + 1 < lines.count && lines[i + 1].filter { $0 == "\t" }.count == n && !lines[i].trimmed.isEmpty
    }

    fileprivate static func split(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n").components(separatedBy: "\n")
    }

    /// Is this Markdown or LaTeX, not just words?
    public static func looksLike(_ text: String) -> Bool {
        let lines = split(text)
        let text = lines.joined(separator: "\n")
        if mark.test(text) { return true }
        for m in formulas.all(text) where m["i2"].isEmpty || isDollarFormula(m["i2"]) { return true }
        var items = 0
        for i in lines.indices {
            if i > 0, lines[i].contains("|"), lines[i].contains("-"), lines[i - 1].contains("|"), tableRule.test(lines[i]) { return true }
            if tabTable(lines, i) { return true }
            if listItem.test(lines[i]) { items += 1 }
        }
        return items >= 2
    }

    private static let drawn = Re(#"<(h[1-6]|b|strong|li|table|math|blockquote|pre)[\s>]|class="[^"]*katex|data-math="#, .caseInsensitive)

    /// What is on the clipboard as the HTML of a text box: formatted HTML first, then Markdown, then plain words.
    public static func pasted(text: String, html: String?, pictures: Set<String> = []) -> String {
        let written = looksLike(text)
        if let html, !html.isEmpty, !(written && pictures.isEmpty && !drawn.test(html)) {
            let c = PasteHTML.clean(html, pictures: pictures)
            if !c.isEmpty { return c }
        }
        return written ? toHTML(text) : plainHTML(text)
    }

    /// The direction to write on a line: Arabic sentences that open with a Latin word still run from the right.
    fileprivate static func direction(_ s: String) -> String {
        var bare = "", aside = false
        for u in s.unicodeScalars {
            if u == "\u{E000}" { aside = true } else if u == "\u{E001}" { aside = false } else if !aside { bare.unicodeScalars.append(u) }
        }
        let n = HTML.count(bare)
        guard n.arabic > 0, let first = bare.unicodeScalars.first(where: { HTML.isLetter($0) && !(0xE000...0xF8FF).contains($0.value) }) else { return "auto" }
        return !HTML.isArabic(first) && n.arabic * 2 >= n.latin ? "rtl" : "auto"
    }

    public static func toHTML(_ text: String) -> String {
        let w = Writer()
        return w.write(split(text).joined(separator: "\n"))
    }

    private static let url = Re(#"https?://[^\s<>"]+[^\s<>".,;:!?)\]']"#)

    /// Plain words, line by line; web addresses become links.
    public static func plainHTML(_ text: String) -> String {
        split(text).map { l in
            if l.trimmed.isEmpty { return "<div dir=\"auto\"><br></div>" }
            var line = "", last = 0
            let ns = l as NSString
            for m in url.all(l) {
                line += spaced(ns.substring(with: NSRange(location: last, length: m.range.location - last))) + PasteHTML.link(m[0]) + HTML.escape(m[0]) + "</a>"
                last = m.range.location + m.range.length
            }
            return "<div dir=\"\(direction(l))\">" + line + spaced(ns.substring(from: last)) + "</div>"
        }.joined()
    }

    private static let gaps = Re("  +|\t")
    private static func spaced(_ s: String) -> String { gaps.swap(HTML.escape(s)) { String(repeating: "&nbsp;", count: $0[0] == "\t" ? 4 : $0[0].count) } }

    private final class Writer {
        private var aside: [String] = []
        private var lines: [String] = []
        private var out = ""
        private var i = 0
        private var open: [(indent: Int, tag: String)] = []
        private var afterText = false // an empty line here parts two paragraphs

        private static let ends = Re(#"^(<div dir="auto"><br></div>)+|(<div dir="auto"><br></div>)+$"#)

        func write(_ text: String) -> String {
            lines = setAside(text).components(separatedBy: "\n")
            i = 0
            while i < lines.count { line(); i += 1 }
            closeLists()
            return Self.ends.replace(out, with: "")
        }

        private func keep(_ html: String) -> String {
            aside.append(html)
            return "\(Markdown.open)\(aside.count - 1)\(Markdown.shut)"
        }

        private static let fence = Re(#"(^|\n)([ \t]*)(```+|~~~+)[^\n]*\n(.*?)(?:\n[ \t]*\3[ \t]*(?=\n|$)|$)"#, .dotMatchesLineSeparators)
        private static let code = Re("`([^`\\n]+)`")

        private func setAside(_ s: String) -> String {
            var text = Self.fence.swap(s) { $0[1] + "\n" + self.keep("<pre dir=\"ltr\">" + HTML.escape($0[4]) + "</pre>") + "\n" }
            text = Self.code.swap(text) { self.keep("<code>" + HTML.escape($0[1]) + "</code>") }
            text = HTML.decode(text)
            return Markdown.formulas.swap(text) { m in
                let dollar = m["i2"]
                if !dollar.isEmpty, !Markdown.isDollarFormula(dollar) { return m[0] }
                let own = m["d1"] + m["d2"] + m["d3"] + m["d4"] + m["d5"]
                if !own.isEmpty { return "\n" + self.keep("\\[" + HTML.escape(own.simplified) + "\\]") + "\n" }
                return self.keep("\\(" + HTML.escape((m["i1"] + dollar + m["i3"]).simplified) + "\\)")
            }
        }

        private func isAside(_ l: String, _ start: String) -> Bool {
            let t = l.trimmed
            guard t.count >= 3, t.first == Markdown.open, t.firstIndex(of: Markdown.shut) == t.index(before: t.endIndex),
                  let n = Int(t.dropFirst().dropLast()), aside.indices.contains(n) else { return false }
            return aside[n].hasPrefix(start)
        }

        private static let escapes = Re(#"\\([\\*_#~`|\[\]{}()!<>.+\-])"#), image = Re(#"!\[([^\]\n]*)\]\([^)\s]+\)"#)
        private static let link = Re(#"\[([^\]\n]+)\]\((https?://[^)\s]+)(?: "[^"]*")?\)"#)
        private static let bare = Re(#"(?<![\w"/])https?://[^\s<>"\x{E000}]+[^\s<>".,;:!?)\]\x{E000}*']"#)
        private static let marks: [(Re, String)] = [
            (Re(#"\*\*\*(\S(?:.*?\S)?)\*\*\*"#), "<b><i>$1</i></b>"), (Re(#"\*\*(.+?)\*\*"#), "<b>$1</b>"),
            (Re(#"(?<!\w)__(\S(?:.*?\S)?)__(?!\w)"#), "<b>$1</b>"), (Re(#"~~(\S(?:.*?\S)?)~~"#), "<s>$1</s>"),
            (Re(#"(?<![\*\w])\*(?=\S)([^*]+?)(?<=\S)\*(?![\*\w])"#), "<i>$1</i>"), (Re(#"(?<!\w)_(?=\S)([^_]+?)(?<=\S)_(?!\w)"#), "<i>$1</i>"),
            (Re(#"&lt;br\s*/?&gt;"#, .caseInsensitive), "<br>"), (Re("&lt;(/?)(b|i|u|s|sub|sup|strong|em)&gt;", .caseInsensitive), "<$1$2>"),
        ]

        private func inlined(_ text: String) -> String {
            var s = Self.escapes.swap(text) { String(Character(Unicode.Scalar(Markdown.escaped + ($0[1].unicodeScalars.first?.value ?? 32))!)) }
            s = Self.image.replace(s, with: "$1")
            s = Self.link.swap(s) { self.keep(PasteHTML.link($0[2])) + $0[1] + self.keep("</a>") }
            s = Self.bare.swap(s) { self.keep(PasteHTML.link($0[0]) + HTML.escape($0[0]) + "</a>") }
            s = HTML.escape(s)
            for (re, to) in Self.marks { s = re.replace(s, with: to) }
            return back(s)
        }

        /// What was set aside, in its place again.
        private func back(_ s: String) -> String {
            var r = "", number: String?
            for u in s.unicodeScalars {
                if u == "\u{E000}" { number = "" } else if u == "\u{E001}" {
                    if let n = number.flatMap({ Int($0) }), aside.indices.contains(n) { r += back(aside[n]) }
                    number = nil
                } else if number != nil { number?.unicodeScalars.append(u) } else if (Markdown.escaped..<(Markdown.escaped + 128)).contains(u.value) {
                    r += HTML.escape(String(Character(Unicode.Scalar(u.value - Markdown.escaped)!)))
                } else { r.unicodeScalars.append(u) }
            }
            return r
        }

        private func closeLists(_ to: Int = 0) { while open.count > to { out += "</" + open.removeLast().tag + ">" } }

        private func block(_ tag: String, _ text: String) {
            out += "<\(tag) dir=\"\(Markdown.direction(text))\">\(inlined(text))</\(tag)>"
        }

        private func cells(_ line: String) -> [String] {
            var row = Substring(line.trimmed)
            if row.hasPrefix("|") { row.removeFirst() }
            if row.hasSuffix("|"), !row.hasSuffix("\\|") { row.removeLast() }
            var list: [String] = [], one = "", slash = false
            for c in row {
                if c == "|", !slash { list.append(one.trimmed); one = "" } else { one.append(c) }
                slash = c == "\\"
            }
            return list + [one.trimmed]
        }

        private func table(_ rows: [[String]], _ align: [String], head: Bool) {
            closeLists()
            var bare = rows.flatMap { $0 }.joined(separator: " ")
            for (k, a) in aside.enumerated() where bare.contains(Markdown.open) { bare = bare.replacingOccurrences(of: "\(Markdown.open)\(k)\(Markdown.shut)", with: a.hasPrefix("\\") ? "" : " ") }
            let n = HTML.count(bare)
            let first = rows[0].first ?? ""
            let rtl = n.arabic > n.latin || (n.arabic > 0 && Markdown.direction(rows[0].joined(separator: " ")) == "rtl")
                || (n.arabic * 2 > n.latin && first.unicodeScalars.contains(where: HTML.isArabic))
            out += rtl ? "<table dir=\"rtl\"><tbody>" : "<table><tbody>"
            let cols = rows.map(\.count).max() ?? 1
            for (r, row) in rows.enumerated() {
                let tag = head && r == 0 ? "th" : "td"
                out += "<tr>"
                for c in 0..<cols {
                    let a = c < align.count ? align[c] : "", text = c < row.count ? row[c] : ""
                    out += "<\(tag)" + (Markdown.direction(text) == "rtl" ? " dir=\"rtl\"" : "") + (a.isEmpty ? "" : " style=\"text-align:\(a)\"") + ">\(inlined(text))</\(tag)>"
                }
                out += "</tr>"
            }
            out += "</tbody></table>"
            afterText = false
        }

        private static let special = Re(#"^\s*(#{1,6} |> |([-*_])( *\2){2,}\s*$)"#)
        private static let heading = Re(#"^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$"#), rule = Re(#"^\s*([-*_])(\s*\1){2,}\s*$"#), quote = Re(#"^\s*>\s?(.*)$"#)
        private static let wrapped = Re(#"^\*\*(.*)\*\*$"#), todo = Re(#"^\[([ xX])\]\s+"#)

        private func line() {
            let l = lines[i], t = l.trimmed
            if t.isEmpty {
                // an empty line shows only between two paragraphs
                var next = i + 1
                while next < lines.count, lines[next].trimmed.isEmpty { next += 1 }
                if next >= lines.count { return }
                let n = lines[next]
                let item = Markdown.listItem.test(n)
                if !open.isEmpty, item || n.hasPrefix("  ") || isAside(n, "\\[") { i = next - 1; return }
                closeLists()
                let tableNext = next + 1 < lines.count && n.contains("|") && Markdown.tableRule.test(lines[next + 1])
                if afterText, !item, !Self.special.test(n), !isAside(n, "\\["), !isAside(n, "<pre"), !tableNext { out += "<div dir=\"auto\"><br></div>" }
                i = next - 1
                return
            }
            if isAside(l, "<pre") { closeLists(); out += back(t); afterText = false; return }
            if isAside(l, "\\[") {
                if !open.isEmpty, out.hasSuffix("</li>") { out.removeLast(5); out += "<br>" + back(t) + "</li>"; return } // stays with its item
                closeLists()
                out += "<div dir=\"ltr\">" + back(t) + "</div>"
                afterText = false
                return
            }
            if let m = Self.heading.first(l) {
                closeLists()
                var text = m[2]
                if let w = Self.wrapped.first(text), !w[1].contains("**") { text = w[1] } else { text = text.replacingOccurrences(of: "**", with: "") }
                block("h\(min(3, m[1].count))", text)
                afterText = false
                return
            }
            if l.contains("|"), i + 1 < lines.count, lines[i + 1].contains("-"), lines[i + 1].contains("|") || cells(l).count == 1,
               Markdown.tableRule.test(lines[i + 1]) {
                let align = cells(lines[i + 1]).map { $0.hasPrefix(":") && $0.hasSuffix(":") ? "center" : $0.hasSuffix(":") ? "right" : "" }
                var rows = [cells(l)]
                i += 2
                while i < lines.count, lines[i].contains("|"), !lines[i].trimmed.isEmpty { rows.append(cells(lines[i])); i += 1 }
                i -= 1
                table(rows, align, head: true)
                return
            }
            if Markdown.tabTable(lines, i) {
                let n = l.filter { $0 == "\t" }.count
                var rows: [[String]] = []
                while i < lines.count, lines[i].filter({ $0 == "\t" }).count == n { rows.append(lines[i].components(separatedBy: "\t")); i += 1 }
                i -= 1
                table(rows, [], head: false)
                return
            }
            if Self.rule.test(l) { closeLists(); out += "<hr>"; afterText = false; return }
            if let m = Self.quote.first(l) {
                closeLists()
                var text = m[1]
                while i + 1 < lines.count, let q = Self.quote.first(lines[i + 1]) { text += "\n" + q[1]; i += 1 }
                out += "<blockquote dir=\"\(Markdown.direction(text))\">" + inlined(text).replacingOccurrences(of: "\n", with: "<br>") + "</blockquote>"
                afterText = false
                return
            }
            if let m = Markdown.listItem.first(l) {
                let tag = m[3].isEmpty ? "ul" : "ol"
                var text = m[4]
                let indent = m[1].replacingOccurrences(of: "\t", with: "    ").count
                while let last = open.last, indent < last.indent { closeLists(open.count - 1) }
                if let last = open.last, indent <= last.indent + 1, last.tag != tag { closeLists(open.count - 1) }
                if let b = Self.todo.first(text) { // a box takes the place of the bullet
                    closeLists()
                    text = (text as NSString).substring(from: b.range.length)
                    out += "<div dir=\"\(Markdown.direction(text))\"><span class=\"todo\" contenteditable=\"false\" data-on=\"\(b[1] == " " ? 0 : 1)\"></span> \(inlined(text))</div>"
                    afterText = false
                    return
                }
                if open.isEmpty || indent > open[open.count - 1].indent + 1 {
                    if open.isEmpty, tag == "ol", (Int(m[3]) ?? 1) > 1 { // its number would be lost: it stays as words
                        block("div", t)
                        afterText = true
                        return
                    }
                    if open.count < 6 { out += "<\(tag) dir=\"auto\">"; open.append((indent, tag)) }
                }
                out += "<li dir=\"\(Markdown.direction(text))\">\(inlined(text))</li>"
                afterText = false
                return
            }
            if !open.isEmpty, l.hasPrefix("  "), out.hasSuffix("</li>") { // the rest of an item
                out.removeLast(5)
                out += "<br>" + inlined(t) + "</li>"
                return
            }
            closeLists()
            block("div", t)
            afterText = true
        }
    }
}
