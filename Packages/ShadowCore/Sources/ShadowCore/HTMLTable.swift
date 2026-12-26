import Foundation

/// A table in a text box. Its cells are kept in their real order: the first column is the first one read, at the
/// right when `rtl`. What the web version would drop when it saves (joined rows, widths, alignment) is written a
/// second time in `data-id` (see docs/FORMAT.md).
public struct HTMLTable: Equatable {
    public struct Cell: Equatable {
        public var row: Int, col: Int
        public var rows = 1, cols = 1
        public var head = false
        /// a CSS colour, as it is written
        public var shade: String?
        /// its lines: `<div dir="auto">…</div>`, lists…
        public var html = Cell.empty
        /// `data-id` of a cell that is a line's id, and parts of an `x-…` one this version does not know
        var id: String?
        var unknown: [String] = []
        /// other style properties, kept as they are
        var css: [String] = []

        public static let empty = "<div dir=\"auto\"><br></div>"

        public init(row: Int, col: Int) { self.row = row; self.col = col }

        public var isEmpty: Bool {
            let n = HTML.parse(html)
            return n.allText.trimmed.isEmpty && !html.contains("todo") && n.find("hr") == nil && n.find("img") == nil
        }
        func covers(_ r: Int, _ c: Int) -> Bool { r >= row && r < row + rows && c >= col && c < col + cols }
    }

    /// Some cells next to each other.
    public struct Range: Equatable {
        public var row: Int, col: Int, rows: Int, cols: Int
        public init(row: Int, col: Int, rows: Int = 1, cols: Int = 1) { self.row = row; self.col = col; self.rows = rows; self.cols = cols }
        public func contains(_ c: Cell) -> Bool { c.row >= row && c.row < row + rows && c.col >= col && c.col < col + cols }
    }

    public enum Command: Equatable {
        case rowAbove, rowBelow
        /// as they are seen, also in a table that runs from the right
        case columnLeft, columnRight
        case deleteRows, deleteColumns
        case merge, split, borders, head, even, fit, turn
        /// a CSS colour; nil: none
        case shade(String?)
    }

    public static let maxColumns = 60, maxRows = 2000

    public var rtl = false
    /// its borders are hidden
    public var plain = false
    public private(set) var rows: Int
    public private(set) var cols: Int
    /// the columns' widths in percent; empty: as wide as their words need
    public private(set) var shares: [Double] = []
    /// by row, then column
    public private(set) var cells: [Cell]
    private var id: String?

    public init(rows: Int, cols: Int, rtl: Bool) {
        self.rows = min(max(rows, 1), Self.maxRows)
        self.cols = min(max(cols, 1), Self.maxColumns)
        self.rtl = rtl
        cells = []
        for r in 0..<self.rows { for c in 0..<self.cols { cells.append(Cell(row: r, col: c)) } }
    }

    // MARK: - reading

    init?(_ n: HTMLNode) { self.init(n, pasting: false, around: "auto") { $0.inner } }

    /// `pasting`: from another program: its colours and widths are left out, and `content` cleans each cell.
    init?(_ n: HTMLNode, pasting: Bool, around: String, content: (HTMLNode) -> String) {
        var lines: [HTMLNode] = []
        func find(_ x: HTMLNode) {
            for k in x.kids {
                if k.tag == "tr" { lines.append(k) } else if ["thead", "tbody", "tfoot"].contains(k.tag) { find(k) }
            }
        }
        find(n)
        let count = min(lines.count, Self.maxRows)
        var taken = Set<Int>()
        var made: [Cell] = []
        var widths: [Int: Double] = [:]
        var columns = 0
        for r in 0..<count {
            var at = 0
            for kid in lines[r].kids where kid.tag == "td" || kid.tag == "th" {
                while taken.contains(r * 1000 + at) { at += 1 }
                var c = Cell(row: r, col: at)
                c.head = kid.tag == "th"
                c.cols = min(max(Int(kid.attrs["colspan"] ?? "") ?? 1, 1), Self.maxColumns)
                c.rows = Int(kid.attrs["rowspan"] ?? "") ?? 1
                let css = kid.css
                var width = 0.0
                var align = css["text-align"]?.lowercased() ?? kid.attrs["align"]?.lowercased() ?? ""
                if let w = css["width"], w.hasSuffix("%"), !pasting { width = Double(w.dropLast()) ?? 0 }
                if let code = kid.attrs["data-id"], !code.isEmpty, !pasting {
                    if code.hasPrefix("x-") {
                        for part in code.split(separator: "-").dropFirst().map(String.init) {
                            let rest = String(part.dropFirst())
                            if part == "al" || part == "ac" || part == "ar" {
                                if align.isEmpty { align = part == "ac" ? "center" : part == "ar" ? "right" : "left" }
                            } else if part.first == "r", let v = Int(rest) { c.rows = max(c.rows, v) }
                            else if part.first == "w", let v = Double(rest) { if width == 0 { width = v } }
                            else { c.unknown.append(part) }
                        }
                    } else { c.id = code }
                }
                c.rows = min(max(c.rows, 1), count - r)
                if at + c.cols > Self.maxColumns { break }
                if !pasting {
                    c.shade = css["background-color"] ?? css["background"]
                    for (k, v) in css.sorted(by: { $0.key < $1.key }) where !["text-align", "background-color", "background", "width"].contains(k) { c.css.append("\(k):\(v)") }
                }
                let inside = content(kid)
                if pasting { c.html = inside.isEmpty ? Cell.empty : inside } else {
                    if kid.kids.contains(where: { HTML.blocks.contains($0.tag) }) { c.html = inside } else {
                        let dir = ["rtl", "ltr"].contains(kid.attrs["dir"]?.lowercased() ?? "") ? kid.attrs["dir"]!.lowercased() : "auto"
                        let style = ["left", "center", "right"].contains(align) ? " style=\"text-align:\(align)\"" : ""
                        c.html = "<div dir=\"\(dir)\"\(style)>" + (inside.trimmed.isEmpty ? "<br>" : inside.trimmed) + "</div>"
                    }
                }
                for y in 0..<c.rows { for x in 0..<c.cols { taken.insert((r + y) * 1000 + at + x) } }
                if r == 0, width > 0 { for x in 0..<c.cols { widths[at + x] = width / Double(c.cols) } }
                at += c.cols
                columns = max(columns, at)
                made.append(c)
            }
        }
        guard !made.isEmpty, columns > 0 else { return nil }
        rows = count
        cols = columns
        cells = made
        fillHoles()
        let d = n.attrs["dir"]?.lowercased() ?? ""
        if pasting && d != "rtl" && d != "ltr" { rtl = around == "rtl" || (around != "ltr" && HTML.mostlyArabic(n.allText)) } else { rtl = d == "rtl" }
        if !pasting, let i = n.attrs["data-id"] { if i == "x-nb" { plain = true } else if !i.isEmpty { id = i } }
        if widths.count == cols { setShares((0..<cols).map { widths[$0] ?? 1 }) }
    }

    /// Rows with too few cells get empty ones.
    private mutating func fillHoles() {
        let g = grid()
        var added = false
        for r in 0..<rows { for c in 0..<cols where g[r * cols + c] < 0 { cells.append(Cell(row: r, col: c)); added = true } }
        if added { sort() }
    }

    private mutating func sort() { cells.sort { ($0.row, $0.col) < ($1.row, $1.col) } }

    // MARK: - writing

    private static let oneLine = Re(#"^<div dir="(auto|rtl|ltr)"(?: style="text-align:(left|center|right)")?>((?:(?!<div|<ul|<ol|<h[1-3r]|<pre|<blockquote|<p[ >]).)*)</div>$"#, .dotMatchesLineSeparators)

    public var html: String {
        var out = "<table" + (rtl ? " dir=\"rtl\"" : "")
        if plain { out += " data-id=\"x-nb\"" } else if let id { out += " data-id=\"\(HTML.escape(id))\"" }
        out += "><tbody>"
        var i = 0
        for r in 0..<rows {
            out += "<tr>"
            while i < cells.count, cells[i].row == r { out += write(cells[i]); i += 1 }
            out += "</tr>"
        }
        return out + "</tbody></table>"
    }

    private func write(_ c: Cell) -> String {
        var at = "", css: [String] = [], code: [String] = []
        var inner: String
        if let m = Self.oneLine.first(c.html) {
            if m[1] != "auto" { at += " dir=\"\(m[1])\"" }
            if let a = m[2].first { css.append("text-align:\(m[2])"); code.append("a\(a)") }
            inner = m[3] == "<br>" ? "" : m[3]
        } else { inner = HTML.stamped(c.html) }
        if c.cols > 1 { at += " colspan=\"\(c.cols)\"" }
        if c.rows > 1 { at += " rowspan=\"\(c.rows)\""; code.append("r\(c.rows)") }
        if let s = c.shade { css.append("background-color:\(s)") }
        if c.row == 0, shares.count == cols {
            let w = max(1, Int(shares[c.col..<(c.col + c.cols)].reduce(0, +).rounded()))
            css.append("width:\(w)%")
            code.append("w\(w)")
        }
        css += c.css
        code += c.unknown
        if !css.isEmpty { at += " style=\"\(HTML.escape(css.joined(separator: ";")))\"" }
        if !code.isEmpty { at += " data-id=\"x-\(code.joined(separator: "-"))\"" } else if let id = c.id { at += " data-id=\"\(HTML.escape(id))\"" }
        let tag = c.head ? "th" : "td"
        return "<\(tag)\(at)>\(inner)</\(tag)>"
    }

    // MARK: - finding cells

    /// For every place, the cell that covers it (its index in `cells`).
    public func grid() -> [Int] {
        var g = [Int](repeating: -1, count: rows * cols)
        for (i, c) in cells.enumerated() {
            for r in c.row..<min(rows, c.row + c.rows) { for k in c.col..<min(cols, c.col + c.cols) { g[r * cols + k] = i } }
        }
        return g
    }

    public func index(_ r: Int, _ c: Int) -> Int? { cells.firstIndex { $0.covers(r, c) } }

    public mutating func setHTML(_ html: String, at i: Int) { if cells.indices.contains(i) { cells[i].html = html.isEmpty ? Cell.empty : html } }

    /// The range, grown until no joined cell sticks out of it.
    public func whole(_ r: Range) -> Range {
        var a = max(0, r.row), b = max(0, r.col), z = min(rows, r.row + r.rows), y = min(cols, r.col + r.cols)
        var again = true
        while again {
            again = false
            for c in cells where c.row < z && c.row + c.rows > a && c.col < y && c.col + c.cols > b {
                if c.row < a { a = c.row; again = true }
                if c.col < b { b = c.col; again = true }
                if c.row + c.rows > z { z = c.row + c.rows; again = true }
                if c.col + c.cols > y { y = c.col + c.cols; again = true }
            }
        }
        return Range(row: a, col: b, rows: max(1, z - a), cols: max(1, y - b))
    }

    /// The cell seen beside this one.
    public func neighbour(of i: Int, right: Bool) -> Int? {
        let c = cells[i]
        let k = right != rtl ? c.col + c.cols : c.col - 1
        return k < 0 || k >= cols ? nil : index(c.row, k)
    }

    // MARK: - changing

    public mutating func setShares(_ w: [Double]) {
        let sum = w.reduce(0, +)
        shares = w.count == cols && sum > 0 ? w.map { $0 * 100 / sum } : []
    }

    /// An empty line that runs like the first line of `c`.
    private func blank(like c: Cell) -> String {
        let a = HTML.parse(c.html).kids.first
        let dir = ["rtl", "ltr"].contains(a?.attrs["dir"] ?? "") ? a!.attrs["dir"]! : "auto"
        let align = a?.css["text-align"].map { " style=\"text-align:\($0)\"" } ?? ""
        return "<div dir=\"\(dir)\"\(align)><br></div>"
    }

    /// Does a command. The cells to choose afterwards; nil: it makes no sense here (nothing changed).
    /// When all rows or columns were deleted the table has none left (`rows` or `cols` is 0).
    public mutating func apply(_ command: Command, to range: Range) -> Range? {
        let s = whole(range)
        switch command {
        case .rowAbove, .rowBelow:
            guard rows + s.rows <= Self.maxRows else { return nil }
            let at = command == .rowBelow ? s.row + s.rows : s.row
            insertRows(at, s.rows, like: command == .rowBelow ? at - 1 : at)
            return Range(row: at, col: s.col)
        case .columnLeft, .columnRight:
            guard cols + s.cols <= Self.maxColumns else { return nil }
            let after = (command == .columnRight) != rtl
            let at = after ? s.col + s.cols : s.col
            insertColumns(at, s.cols, like: after ? at - 1 : at)
            return Range(row: s.row, col: at)
        case .deleteRows:
            remove(from: s.row, count: s.rows, start: \.row, span: \.rows)
            rows -= s.rows
            return Range(row: min(s.row, max(0, rows - 1)), col: s.col)
        case .deleteColumns:
            remove(from: s.col, count: s.cols, start: \.col, span: \.cols)
            if !shares.isEmpty { shares.removeSubrange(s.col..<(s.col + s.cols)) }
            cols -= s.cols
            setShares(shares)
            return Range(row: s.row, col: min(s.col, max(0, cols - 1)))
        case .merge:
            let inside = cells.indices.filter { s.contains(cells[$0]) }
            guard inside.count > 1 else { return nil }
            var one = cells[inside[0]]
            let words = inside.filter { !cells[$0].isEmpty }.map { cells[$0].html }
            if !words.isEmpty { one.html = words.joined() }
            one.rows = s.rows
            one.cols = s.cols
            cells = cells.enumerated().filter { !inside.contains($0.offset) }.map(\.element) + [one]
            sort()
            return s
        case .split:
            guard let i = index(s.row, s.col) else { return nil }
            let c = cells[i]
            if c.rows > 1 || c.cols > 1 {
                cells[i].rows = 1
                cells[i].cols = 1
                for r in c.row..<(c.row + c.rows) {
                    for k in c.col..<(c.col + c.cols) where r != c.row || k != c.col {
                        var n = Cell(row: r, col: k)
                        n.html = blank(like: c)
                        n.head = c.head && r == c.row
                        cells.append(n)
                    }
                }
                sort()
                return Range(row: c.row, col: c.col)
            }
            // one cell in two: a new column, joined to its neighbour in the other rows
            guard cols < Self.maxColumns else { return nil }
            let k = c.col
            for j in cells.indices {
                if cells[j].col > k { cells[j].col += 1 } else if cells[j].col + cells[j].cols > k, j != i { cells[j].cols += 1 }
            }
            var n = Cell(row: c.row, col: k + 1)
            n.html = blank(like: c)
            n.head = c.head
            cells.append(n)
            cols += 1
            if !shares.isEmpty { shares[k] /= 2; shares.insert(shares[k], at: k) }
            sort()
            return Range(row: c.row, col: k)
        case .borders:
            plain.toggle()
        case .shade(let colour):
            for i in cells.indices where s.contains(cells[i]) { cells[i].shade = colour }
        case .head:
            let on = !(cells.first?.head ?? false)
            for i in cells.indices where cells[i].row == 0 { cells[i].head = on }
        case .even: setShares([Double](repeating: 1, count: cols))
        case .fit: shares = []
        case .turn: rtl.toggle()
        }
        return s
    }

    private mutating func insertRows(_ at: Int, _ n: Int, like: Int) {
        let g = grid()
        var crossed = Set<Int>()
        for i in cells.indices {
            if cells[i].row >= at { continue }
            if cells[i].row + cells[i].rows > at { crossed.insert(i) }
        }
        var made: [Cell] = []
        for k in 0..<cols where !(at > 0 && at < rows && crossed.contains(g[at * cols + k])) {
            let html = blank(like: cells[g[like * cols + k]])
            for r in at..<(at + n) {
                var c = Cell(row: r, col: k)
                c.html = html
                made.append(c)
            }
        }
        for i in cells.indices { if cells[i].row >= at { cells[i].row += n } else if crossed.contains(i) { cells[i].rows += n } }
        cells += made
        rows += n
        sort()
    }

    private mutating func insertColumns(_ at: Int, _ n: Int, like: Int) {
        let g = grid()
        let crossed = Set(cells.indices.filter { cells[$0].col < at && cells[$0].col + cells[$0].cols > at })
        var made: [Cell] = []
        for r in 0..<rows where !(at > 0 && at < cols && crossed.contains(g[r * cols + at])) {
            let near = cells[g[r * cols + like]]
            for k in at..<(at + n) {
                var c = Cell(row: r, col: k)
                c.html = blank(like: near)
                c.head = near.head
                made.append(c)
            }
        }
        for i in cells.indices { if cells[i].col >= at { cells[i].col += n } else if crossed.contains(i) { cells[i].cols += n } }
        cells += made
        if !shares.isEmpty {
            let each = shares.reduce(0, +) / Double(shares.count)
            shares.insert(contentsOf: [Double](repeating: each, count: n), at: at)
        }
        cols += n
        setShares(shares)
        sort()
    }

    private mutating func remove(from a: Int, count n: Int, start: WritableKeyPath<Cell, Int>, span: WritableKeyPath<Cell, Int>) {
        cells = cells.compactMap { c in
            var c = c
            let from = c[keyPath: start], to = from + c[keyPath: span]
            let gone = max(0, min(to, a + n) - max(from, a))
            if gone == to - from { return nil }
            c[keyPath: span] -= gone
            c[keyPath: start] = from >= a + n ? from - n : min(from, a)
            return c
        }
        sort()
    }

    /// Its words, for other programs: cells parted by tabs. Only the cells in `range`, when there is one.
    public func plainText(_ range: Range? = nil) -> String {
        var lines: [String] = []
        var row = -1
        for c in cells where range?.contains(c) ?? true {
            let t = HTML.parse(c.html).kids.map { $0.allText.trimmingCharacters(in: .newlines) }.joined(separator: " ").replacingOccurrences(of: "\u{00a0}", with: " ")
            if c.row == row { lines[lines.count - 1] += "\t" + t } else { lines.append(t); row = c.row }
        }
        return lines.joined(separator: "\n")
    }

    /// Only these cells, as a table of their own.
    public func part(_ range: Range) -> HTMLTable {
        let s = whole(range)
        var t = self
        if s.row + s.rows < t.rows { t.remove(from: s.row + s.rows, count: t.rows - s.row - s.rows, start: \.row, span: \.rows) }
        if s.row > 0 { t.remove(from: 0, count: s.row, start: \.row, span: \.rows) }
        if s.col + s.cols < t.cols { t.remove(from: s.col + s.cols, count: t.cols - s.col - s.cols, start: \.col, span: \.cols) }
        if s.col > 0 { t.remove(from: 0, count: s.col, start: \.col, span: \.cols) }
        let w = shares.isEmpty ? [] : Array(shares[s.col..<(s.col + s.cols)])
        t.rows = s.rows
        t.cols = s.cols
        t.setShares(w)
        return t
    }
}
