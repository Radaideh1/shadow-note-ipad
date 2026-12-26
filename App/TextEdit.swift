import UIKit
import ShadowCore

/// Changes to a piece of text: the words you type in, or a cell of a table chosen with others. The text itself is
/// changed in place; the selection and the look of what is typed next are handed back.
struct TextEdit {
    typealias Look = [NSAttributedString.Key: Any]
    let text: NSMutableAttributedString
    var sel: NSRange
    var typing: Look
    let light: Bool

    /// The look words were given for a highlight, so they can be read on it.
    static let onHighlight = "#1d1d1f"

    func look(_ a: Look) -> Look { RichText.styled(a, light: light) }
    private var ns: NSString { text.string as NSString }

    /// The look of ordinary words after `a`: not a bullet, a link or a formula any more.
    static func plain(_ a: Look) -> Look {
        var t = a
        for k in [NSAttributedString.Key.snMarker, .snLink, .snMath, .snMathDisplay, .snPic, .snPicW, .snPicH] { t.removeValue(forKey: k) }
        return t
    }

    // MARK: lines

    var lines: [NSRange] { RichText.paragraphs(in: text, touching: sel) }

    func attributes(_ line: NSRange) -> Look {
        line.length > 0 && line.location < text.length ? text.attributes(at: line.location, effectiveRange: nil) : typing
    }

    /// A line without its line break.
    func content(_ line: NSRange) -> NSRange {
        line.length > 0 && ns.character(at: line.location + line.length - 1) == 10 ? NSRange(location: line.location, length: line.length - 1) : line
    }

    /// Change whole lines (lists, headings, direction), then put bullets and numbers right.
    mutating func paragraphs(_ which: [NSRange]? = nil, _ change: (inout Look) -> Void) {
        text.beginEditing()
        for line in which ?? lines where line.length > 0 {
            text.enumerateAttributes(in: line, options: []) { a, sub, _ in
                var m = a
                change(&m)
                text.setAttributes(look(m), range: sub)
            }
        }
        text.endEditing()
        change(&typing)
        typing = look(typing)
        renumber()
        RichText.fitFormulas(text, light: light)
    }

    mutating func renumber() {
        let r = RichText.renumber(text, light: light, cursor: sel.location)
        guard r.changed else { return }
        let at = max(0, min(text.length, sel.location + r.shift))
        sel = NSRange(location: at, length: min(sel.length, text.length - at))
    }

    static func toBody(_ a: inout Look) { a[.snPara] = "div"; a.removeValue(forKey: .snLevel) }

    /// One level less; from the first level the line leaves the list.
    static func outdent(_ a: inout Look) {
        guard let p = a[.snPara] as? String, p == "ul" || p == "ol" else { return }
        let l = (a[.snLevel] as? Int ?? 1) - 1
        if l < 1 { toBody(&a) } else { a[.snLevel] = l }
    }

    // MARK: words

    /// Put `f` through every run of the selection (or what is typed next, when nothing is selected).
    mutating func words(_ f: (inout Look) -> Void) {
        guard sel.length > 0 else {
            f(&typing)
            typing = look(typing)
            return
        }
        let r = NSIntersectionRange(sel, NSRange(location: 0, length: text.length))
        text.beginEditing()
        text.enumerateAttributes(in: r, options: []) { a, sub, _ in
            var m = a
            f(&m)
            text.setAttributes(look(m), range: sub)
        }
        text.endEditing()
        RichText.fitFormulas(text, light: light)
    }

    /// Does all of the selection have it?
    func has(_ key: NSAttributedString.Key) -> Bool {
        guard sel.length > 0 else { return typing[key] != nil }
        var all = true, any = false
        text.enumerateAttributes(in: NSIntersectionRange(sel, NSRange(location: 0, length: text.length)), options: []) { a, _, _ in
            if a[.snMarker] != nil { return }
            any = true
            if a[key] == nil { all = false }
        }
        return any && all
    }

    var firstLook: Look { sel.length > 0 && sel.location < text.length ? text.attributes(at: sel.location, effectiveRange: nil) : typing }

    static func size(_ a: Look) -> Double {
        if let v = a[.snSize] as? Double { return v }
        switch a[.snPara] as? String { case "h1": return 28; case "h2": return 23; case "h3": return 20; default: return a[.snBase] as? Double ?? RichText.defaultSize }
    }

    // MARK: the Home tab

    /// `on`: for bold, italic…: switch it on or off (worked out once when several cells are chosen).
    mutating func apply(_ c: TextCommand, on: Bool? = nil) {
        func flag(_ key: NSAttributedString.Key) -> Bool { on ?? !has(key) }
        switch c {
        case .bold: let v = flag(.snB); words { $0[.snB] = v ? true : nil }
        case .italic: let v = flag(.snI); words { $0[.snI] = v ? true : nil }
        case .underline: let v = flag(.snU); words { $0[.snU] = v ? true : nil }
        case .strike: let v = flag(.snS); words { $0[.snS] = v ? true : nil }
        case .family(let f): words { $0[.snFamily] = f == RichText.defaultFamily ? nil : f }
        case .size(let v): words { $0[.snSize] = v }
        case .grow(let by):
            words { a in
                let now = Self.size(a)
                let next = by > 0 ? RichText.sizes.first { $0 > now } : RichText.sizes.last { $0 < now }
                if let next { a[.snSize] = next }
            }
        case .color(let hex): words { $0[.snColor] = hex }
        case .highlight(let hex):
            words { a in
                a[.snBg] = hex
                if hex != nil { a[.snColor] = Self.onHighlight } else if a[.snColor] as? String == Self.onHighlight { a.removeValue(forKey: .snColor) }
            }
        case .bullets, .numbers:
            let kind = c == .bullets ? "ul" : "ol"
            let all = !(on ?? !lines.allSatisfy { attributes($0)[.snPara] as? String == kind })
            paragraphs { a in
                if all { Self.toBody(&a) } else { a[.snPara] = kind; a[.snLevel] = max(1, a[.snLevel] as? Int ?? 1) }
            }
        case .indent:
            paragraphs { a in
                guard let p = a[.snPara] as? String, p == "ul" || p == "ol" else { return }
                a[.snLevel] = min((a[.snLevel] as? Int ?? 1) + 1, 6)
            }
        case .outdent: paragraphs { Self.outdent(&$0) }
        case .paragraph(let kind): paragraphs { a in a[.snPara] = kind; a.removeValue(forKey: .snLevel) }
        case .direction(let d): paragraphs { $0[.snDir] = d }
        case .align(let v): paragraphs { $0[.snAlign] = v }
        case .todo: toggleTodo()
        case .clear:
            words { a in
                for k in [NSAttributedString.Key.snB, .snI, .snU, .snS, .snCode, .snColor, .snBg, .snSize, .snFamily, .snSub, .snSup] { a.removeValue(forKey: k) }
            }
            paragraphs { Self.toBody(&$0); $0.removeValue(forKey: .snAlign) }
        case .pasteStyle: brush()
        default: break
        }
    }

    /// Add a to-do box to each line (after its bullet), or take it away.
    private mutating func toggleTodo() {
        var cursor = sel.location
        for line in lines.reversed() {
            var listLen = 0
            while listLen < line.length, (text.attribute(.snMarker, at: line.location + listLen, effectiveRange: nil) as? String) == "list" { listLen += 1 }
            var todoLen = 0
            while listLen + todoLen < line.length,
                  let m = text.attribute(.snMarker, at: line.location + listLen + todoLen, effectiveRange: nil) as? String, m.hasPrefix("todo") { todoLen += 1 }
            let at = line.location + listLen
            if todoLen > 0 {
                text.replaceCharacters(in: NSRange(location: at, length: todoLen), with: "")
                if at < cursor { cursor -= min(todoLen, cursor - at) }
            } else {
                var a = Self.plain(attributes(line))
                a[.snMarker] = "todo0"
                text.insert(NSAttributedString(string: RichText.todoOff, attributes: look(a)), at: at)
                if at <= cursor { cursor += (RichText.todoOff as NSString).length }
            }
        }
        sel = NSRange(location: max(0, min(cursor, text.length)), length: 0)
    }

    // MARK: copying how text looks

    private static let wordLooks: [NSAttributedString.Key] = [.snB, .snI, .snU, .snS, .snCode, .snColor, .snBg, .snSize, .snFamily, .snSub, .snSup]
    /// kept from page to page
    static var held: (words: Look, para: String, align: String?)?

    func holdLook() {
        var a = firstLook
        if sel.length == 0, text.length > 0 { a = text.attributes(at: max(0, min(sel.location, text.length) - 1), effectiveRange: nil) }
        var w: Look = [:]
        for k in Self.wordLooks { w[k] = a[k] }
        Self.held = (w, a[.snPara] as? String ?? "div", a[.snAlign] as? String)
    }

    /// The held look on the selection, or on the word at the cursor.
    private mutating func brush() {
        guard let h = Self.held else { return }
        let keep = sel
        var whole = false
        if sel.length == 0 {
            sel = word(at: sel.location)
            if sel.length == 0 { sel = keep; return }
        } else if let a = lines.first, let z = lines.last {
            let first = a.location + RichText.markerLength(text, line: a)
            whole = sel.location <= first && sel.location + sel.length >= NSMaxRange(content(z))
        }
        let heading = ["h1", "h2", "h3", "pre", "blockquote"].contains(h.para)
        words { a in
            if a[.snMarker] != nil || (a[.snLink] as? String)?.contains("nlink") == true { return }
            for k in Self.wordLooks { a[k] = h.words[k] }
            // a heading's size, given to words that are no heading
            if !whole, heading, h.para.hasPrefix("h"), h.words[.snSize] == nil {
                a[.snSize] = Self.size([.snPara: h.para])
                a[.snB] = true
            }
        }
        if whole {
            let was = attributes(lines[0])[.snPara] as? String ?? "div"
            if heading || ["h1", "h2", "h3", "pre", "blockquote"].contains(was) {
                paragraphs { a in a[.snPara] = heading ? h.para : "div"; a.removeValue(forKey: .snLevel) }
            }
            if let al = h.align { paragraphs { $0[.snAlign] = al } }
        }
        sel = keep
    }

    private func word(at i: Int) -> NSRange {
        let stop = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{fffc}"))
        func ends(_ k: Int) -> Bool {
            guard k >= 0, k < text.length else { return true }
            if text.attribute(.snMarker, at: k, effectiveRange: nil) != nil { return true }
            return Unicode.Scalar(ns.character(at: k)).map(stop.contains) ?? false
        }
        var a = min(i, text.length), z = a
        while !ends(a - 1) { a -= 1 }
        while !ends(z) { z += 1 }
        return NSRange(location: a, length: z - a)
    }

    // MARK: putting things in

    /// Replace the selection with some text; the cursor goes behind it.
    mutating func put(_ s: NSAttributedString) {
        text.replaceCharacters(in: sel, with: s)
        sel = NSRange(location: sel.location + s.length, length: 0)
        RichText.evenLines(text, light: light)
        renumber()
        RichText.fitFormulas(text, light: light)
    }

    mutating func put(_ s: String) { put(NSAttributedString(string: s, attributes: look(Self.plain(typing)))) }

    /// Pasted words. A single line keeps to the line it is put in; several lines keep what they are.
    mutating func put(html: String, place: RichText.Place) {
        let s = NSMutableAttributedString(attributedString: RichText.attributed(PasteHTML.withoutIds(html), lightPage: light, place: place))
        guard s.length > 0 else { return }
        let line = ns.paragraphRange(for: NSRange(location: min(sel.location, text.length), length: 0))
        var here = attributes(line)
        let mk = RichText.markerLength(text, line: line)
        let onEmpty = content(line).length <= mk
        let several = s.string.contains("\n")
        let kind = s.attribute(.snPara, at: 0, effectiveRange: nil) as? String ?? "div"
        if here[.snPara] as? String == "pre" { // code takes only the letters
            put(RichText.plain(s).replacingOccurrences(of: "\n", with: "\u{2028}"))
            return
        }
        if onEmpty, several || kind != "div" {
            // the empty line becomes the first pasted one
            let full = NSRange(location: line.location, length: mk)
            text.replaceCharacters(in: full, with: "")
            sel = NSRange(location: line.location, length: max(0, sel.length - max(0, NSMaxRange(sel) - text.length)))
            if line.location < text.length { // its line break too
                let a = s.attributes(at: s.length - 1, effectiveRange: nil)
                text.setAttributes(look(Self.plain(a)), range: NSRange(location: line.location, length: 1))
            }
        } else {
            if onEmpty, let d = s.attribute(.snDir, at: 0, effectiveRange: nil) as? String, d != "auto" { here[.snDir] = d }
            // the first line joins the one it is put in: without its bullet, and of that line's kind
            let first = NSRange(location: 0, length: (s.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0)).length)
            let bullets = RichText.markerLength(s, line: first)
            let size = here[.snPara] as? String == "div" ? typing[.snSize] : nil
            s.enumerateAttributes(in: first, options: []) { a, r, _ in
                var m = a
                for k in [NSAttributedString.Key.snPara, .snLevel, .snDir, .snAlign, .snPid] { m[k] = here[k] }
                if m[.snSize] == nil, let size { m[.snSize] = size }
                s.setAttributes(look(m), range: r)
            }
            if (here[.snPara] as? String).map({ $0 != "div" }) == true || kind == "ul" || kind == "ol" {
                if (s.attribute(.snMarker, at: 0, effectiveRange: nil) as? String) == "list" { s.replaceCharacters(in: NSRange(location: 0, length: bullets), with: "") }
            }
        }
        var after = Self.plain(s.length > 0 ? s.attributes(at: s.length - 1, effectiveRange: nil) : typing)
        after.removeValue(forKey: .snPid)
        put(s)
        if several { typing = look(after) }
    }

    /// A formula where the cursor is; `own`: on a line of its own.
    mutating func putFormula(_ tex: String, own: Bool) {
        var a = Self.plain(typing)
        a[.snMath] = tex
        if own { a[.snMathDisplay] = true }
        let s = NSMutableAttributedString(string: "\u{fffc}", attributes: look(a))
        if own {
            let line = ns.paragraphRange(for: NSRange(location: min(sel.location, text.length), length: 0))
            let c = content(line)
            var body = Self.plain(typing)
            body.removeValue(forKey: .snPid)
            let br = NSAttributedString(string: "\n", attributes: look(body))
            if sel.location > c.location + RichText.markerLength(text, line: line) { s.insert(br, at: 0) }
            s.append(br)
        }
        put(s)
    }

    // MARK: pictures

    /// The line (without its break) and whether it is in a list.
    private func isList(_ line: NSRange) -> Bool { ["ul", "ol"].contains(attributes(line)[.snPara] as? String ?? "") }

    /// Does the text run from the right here? A line without letters is as the lines before it.
    func fromRight(_ line: NSRange) -> Bool {
        var l = line
        while true {
            let a = attributes(l)
            if let d = a[.snDir] as? String, d != "auto" { return d == "rtl" }
            if let r = HTML.startsArabic(ns.substring(with: l)) { return r }
            guard l.location > 0 else { return a[.snCellRight] != nil }
            l = ns.paragraphRange(for: NSRange(location: l.location - 1, length: 0))
        }
    }

    private func picture(_ t: TextPictures.Tag, _ around: Look) -> NSAttributedString {
        var a = Self.plain(around)
        for k in [NSAttributedString.Key.snColor, .snBg, .snU, .snS, .snSub, .snSup] { a.removeValue(forKey: k) }
        a[.snPic] = t.id
        a[.snPicW] = t.w
        a[.snPicH] = t.h
        return NSAttributedString(string: "\u{fffc}", attributes: look(a))
    }

    /// The look of a picture's own line beside `line`: the side the words are written from, said outright.
    private func pictureLine(_ line: NSRange, align: String?) -> Look {
        var a = Self.plain(attributes(line))
        for k in [NSAttributedString.Key.snPid, .snLevel, .snAlign] { a.removeValue(forKey: k) }
        a[.snPara] = "div"
        a[.snDir] = fromRight(line) ? "rtl" : "ltr"
        a[.snAlign] = align
        return a
    }

    /// A new picture at the cursor, on a line of its own; the cursor goes to the line after it. In a list it stands
    /// under the words of its item.
    mutating func putPicture(_ t: TextPictures.Tag) {
        if sel.length > 0 {
            text.replaceCharacters(in: sel, with: "")
            sel.length = 0
        }
        let line = ns.paragraphRange(for: NSRange(location: min(sel.location, text.length), length: 0))
        let body = content(line), start = body.location + RichText.markerLength(text, line: line)
        let atStart = sel.location <= start, atEnd = sel.location >= NSMaxRange(body)
        let here = Self.plain(attributes(line))
        if isList(line) {
            let s = NSMutableAttributedString(attributedString: picture(t, here))
            let br = NSAttributedString(string: "\u{2028}", attributes: look(here))
            if !atStart { s.insert(br, at: 0) }
            if !atEnd { s.append(br) }
            put(s)
            return
        }
        let own = pictureLine(line, align: here[.snAlign] as? String == "center" ? "center" : nil)
        var next = Self.plain(typing)
        for k in [NSAttributedString.Key.snPara, .snLevel, .snDir, .snAlign] { next[k] = here[k] }
        next.removeValue(forKey: .snPid)
        // after a heading's end comes normal text
        if atEnd, (here[.snPara] as? String ?? "").hasPrefix("h") { next[.snPara] = "div"; next.removeValue(forKey: .snSize) }
        let s = NSMutableAttributedString(attributedString: picture(t, own))
        if !atStart || start > body.location { s.insert(NSAttributedString(string: "\n", attributes: look(here)), at: 0) }
        s.append(NSAttributedString(string: "\n", attributes: look(own)))
        if atStart, start > body.location { sel.location = start }
        put(s)
        if atEnd {
            // the empty line to go on in
            let l = ns.paragraphRange(for: NSRange(location: min(sel.location, text.length), length: 0))
            if l.length > 0 { text.setAttributes(look(next), range: l) }
            RichText.fitFormulas(text, light: light)
        }
        typing = look(next)
    }

    /// A picture before or after a line. Returns where words were put in, and how many letters.
    @discardableResult
    mutating func setPicture(_ t: TextPictures.Tag, line n: Int, after: Bool, align: String?) -> NSRange {
        let all = RichText.lines(ns)
        let line = ns.paragraphRange(for: NSRange(location: all[min(max(0, n), all.count - 1)].location, length: 0))
        let body = content(line)
        let s: NSMutableAttributedString, at: Int
        if isList(line) {
            let here = Self.plain(attributes(line))
            s = NSMutableAttributedString(attributedString: picture(t, here))
            let br = NSAttributedString(string: "\u{2028}", attributes: look(here))
            if after { s.insert(br, at: 0) } else { s.append(br) }
            at = after ? NSMaxRange(body) : body.location + RichText.markerLength(text, line: line)
        } else {
            let own = pictureLine(line, align: align)
            s = NSMutableAttributedString(attributedString: picture(t, own))
            if body.length > 0 {
                if after { s.insert(NSAttributedString(string: "\n", attributes: look(Self.plain(attributes(line)))), at: 0) }
                else { s.append(NSAttributedString(string: "\n", attributes: look(own))) }
            }
            at = after ? NSMaxRange(body) : body.location
        }
        sel = NSRange(location: at, length: 0)
        put(s)
        return NSRange(location: at, length: s.length)
    }

    /// Take the picture at `i` out; a line it had to itself goes with it.
    mutating func takePicture(at i: Int) {
        guard i < text.length else { return }
        text.replaceCharacters(in: NSRange(location: i, length: 1), with: "")
        let line = ns.paragraphRange(for: NSRange(location: min(i, text.length), length: 0))
        let body = content(line), start = body.location + RichText.markerLength(text, line: line)
        func breaks(_ k: Int) -> Bool { k >= start && k < NSMaxRange(body) && ns.character(at: k) == 0x2028 }
        var cursor = i
        if body.length == 0, !isList(line) || line.length == 0 {
            // its own break, or at the end of the text the one before it
            let br = line.length > 0 ? line : NSRange(location: line.location - 1, length: 1)
            if br.location >= 0 { text.replaceCharacters(in: br, with: "") }
            cursor = max(0, line.location - 1)
        } else if breaks(i - 1), i == NSMaxRange(body) || breaks(i) {
            text.replaceCharacters(in: NSRange(location: i - 1, length: 1), with: "")
            cursor = i - 1
        } else if i == start, breaks(i) {
            text.replaceCharacters(in: NSRange(location: i, length: 1), with: "")
        }
        sel = NSRange(location: min(cursor, text.length), length: 0)
        put(NSAttributedString())
    }

    /// The picture at `i` before or after another line of this text; false: it stands there already.
    mutating func movePicture(at i: Int, line n: Int, after: Bool) -> Bool {
        guard let t = tag(at: i) else { return false }
        let all = RichText.lines(ns)
        guard let k = all.firstIndex(where: { i >= $0.location && i < NSMaxRange($0) }) else { return false }
        let alone = all[k].length == 1
        if alone, n == k || (after ? n + 1 == k : n - 1 == k) { return false }
        let align = alone ? text.attribute(.snAlign, at: i, effectiveRange: nil) as? String : nil
        let made = setPicture(t, line: n, after: after, align: align)
        takePicture(at: made.location <= i ? i + made.length : i)
        return true
    }

    func tag(at i: Int) -> TextPictures.Tag? {
        guard i >= 0, i < text.length, let id = text.attribute(.snPic, at: i, effectiveRange: nil) as? String,
              let w = text.attribute(.snPicW, at: i, effectiveRange: nil) as? Double, let h = text.attribute(.snPicH, at: i, effectiveRange: nil) as? Double else { return nil }
        return .init(id: id, w: w, h: h)
    }

    /// Text that says how the line should look: "- ", "1. ", "[] ", "# ". True when it was taken as such (the space is not typed).
    mutating func autoFormat() -> Bool {
        guard sel.length == 0 else { return false }
        let line = ns.paragraphRange(for: NSRange(location: min(sel.location, text.length), length: 0))
        let before = ns.substring(with: NSRange(location: line.location, length: sel.location - line.location))
        guard !before.isEmpty, before.utf16.count <= 3, RichText.markerLength(text, line: line) == 0 else { return false }
        let para = attributes(line)[.snPara] as? String ?? "div"
        guard para != "pre", para != "ul", para != "ol" else { return false }
        let kinds: [String: TextCommand] = ["-": .bullets, "*": .bullets, "1.": .numbers, "1)": .numbers, "[]": .todo, "[ ]": .todo,
                                            "#": .paragraph("h1"), "##": .paragraph("h2"), "###": .paragraph("h3")]
        guard let k = kinds[before] else { return false }
        text.replaceCharacters(in: NSRange(location: line.location, length: sel.location - line.location), with: "")
        sel = NSRange(location: line.location, length: 0)
        apply(k)
        return true
    }

    /// A web address just finished becomes a link.
    mutating func linkBehind() {
        let line = ns.paragraphRange(for: NSRange(location: min(sel.location, text.length), length: 0))
        let before = ns.substring(with: NSRange(location: line.location, length: sel.location - line.location))
        guard let r = before.range(of: #"(?<=^|\s)https?://[^\s<>"]+[^\s<>".,;:!?)\]']$"#, options: .regularExpression) else { return }
        let u = String(before[r])
        let at = NSRange(location: sel.location - (u as NSString).length, length: (u as NSString).length)
        guard text.attribute(.snLink, at: at.location, effectiveRange: nil) == nil else { return }
        text.enumerateAttributes(in: at, options: []) { a, sub, _ in
            var m = a
            m[.snLink] = PasteHTML.link(u)
            text.setAttributes(look(m), range: sub)
        }
    }

    /// LaTeX typed by hand, `\( … \)`, `\[ … \]` or `$ … $`, turns into the formula when it is closed.
    mutating func formulaBehind() -> Bool {
        guard sel.length == 0, sel.location > 1, [41, 93, 36].contains(ns.character(at: sel.location - 1)) else { return false }
        let line = ns.paragraphRange(for: NSRange(location: sel.location - 1, length: 0))
        let last = text.attributes(at: sel.location - 1, effectiveRange: nil)
        guard last[.snPara] as? String != "pre", last[.snCode] == nil else { return false }
        let before = ns.substring(with: NSRange(location: line.location, length: sel.location - line.location))
        let nb = before as NSString
        guard let m = Self.typed.firstMatch(in: before, range: NSRange(location: 0, length: nb.length)) else { return false }
        func g(_ i: Int) -> String { m.range(at: i).location == NSNotFound ? "" : nb.substring(with: m.range(at: i)) }
        let tex = (g(1) + g(2) + g(3)).trimmingCharacters(in: .whitespaces)
        guard !tex.isEmpty, !tex.contains("\u{fffc}") else { return false }
        typing = look(Self.plain(last))
        sel = NSRange(location: line.location + m.range.location, length: m.range.length)
        var a = Self.plain(last)
        a[.snMath] = tex
        if !g(2).isEmpty { a[.snMathDisplay] = true }
        put(NSAttributedString(string: "\u{fffc}", attributes: look(a)))
        return true
    }
    private static let typed = try! NSRegularExpression(pattern: #"(?:\\{1,2}\(((?:(?!\\\().)+?)\\{1,2}\)|\\{1,2}\[((?:(?!\\\[).)+?)\\{1,2}\]|\$([^$]*[\\^_][^$]*)\$)$"#)
}
