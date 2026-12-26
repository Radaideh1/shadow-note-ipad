import Foundation

/// Paper settings and page geometry, the same numbers the web app uses.
public enum Paper {
    /// One A4 page in page units (1 unit = 1 CSS pixel), portrait.
    public static let a4Width = 794.0
    public static let a4Height = 1123.0
    /// Normal pages are a fixed board of 6 × 3 A4 pages.
    public static let boardColumns = 6
    public static let boardRows = 3
    public static let pdfGap = 22.0
    public static let pdfHeader = 36.0

    public enum RuleKind: Sendable { case none, lines, grid, dots }

    public struct Rule: Equatable, Sendable {
        public let spacing: Double
        public let kind: RuleKind
    }

    public static let rules: [String: Rule] = [
        "none": Rule(spacing: 28, kind: .none),
        "lines-narrow": Rule(spacing: 24, kind: .lines),
        "lines-college": Rule(spacing: 28, kind: .lines),
        "lines-standard": Rule(spacing: 32, kind: .lines),
        "lines-wide": Rule(spacing: 40, kind: .lines),
        "grid-small": Rule(spacing: 16, kind: .grid),
        "grid-medium": Rule(spacing: 24, kind: .grid),
        "grid-large": Rule(spacing: 32, kind: .grid),
        "dots": Rule(spacing: 24, kind: .dots),
    ]

    public static func rule(_ name: String?) -> Rule { rules[name ?? ""] ?? rules["lines-college"]! }

    /// red, green, blue, alpha (0…1)
    public static let ruleColors: [String: (Double, Double, Double, Double)] = [
        "blue": (86 / 255, 146 / 255, 240 / 255, 0.42),
        "gray": (150 / 255, 150 / 255, 165 / 255, 0.36),
        "green": (70 / 255, 190 / 255, 120 / 255, 0.40),
        "red": (235 / 255, 90 / 255, 90 / 255, 0.38),
        "purple": (160 / 255, 110 / 255, 240 / 255, 0.42),
    ]

    public static func ruleColor(_ name: String?) -> (Double, Double, Double, Double) { ruleColors[name ?? ""] ?? ruleColors["blue"]! }

    /// The distance between the rules: the one a page from OneNote came with (`gap`), or that of its kind of paper.
    public static func spacing(_ paper: [String: JSON]) -> Double {
        if let own = paper["gap"]?.double, own >= 8, own <= 400 { return own }
        return rule(paper["rule"]?.string).spacing
    }

    /// The exact rule colour a page came with (`line`), as long as it is calm on this page colour; else nil.
    public static func ownLine(_ paper: [String: JSON], page: (Double, Double, Double)) -> (Double, Double, Double)? {
        guard let c = paper["line"]?.string.flatMap(rgb) else { return nil }
        func light(_ c: (Double, Double, Double)) -> Double { 0.299 * c.0 + 0.587 * c.1 + 0.114 * c.2 }
        return abs(light(c) - light(page)) < 0.5 ? c : nil
    }

    /// `#rrggbb` → 0…1 components.
    public static func rgb(_ hex: String) -> (Double, Double, Double)? {
        guard hex.count == 7, hex.hasPrefix("#"), let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return (Double(v >> 16 & 0xff) / 255, Double(v >> 8 & 0xff) / 255, Double(v & 0xff) / 255)
    }

    /// Relative lightness 0…1 (used to pick light or dark ink for a page colour).
    public static func lightness(_ hex: String) -> Double {
        guard let (r, g, b) = rgb(hex) else { return 0 }
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}

/// Where everything sits on one page.
public struct PageGeometry: Equatable, Sendable {
    public struct PDFPageRect: Equatable, Sendable {
        public var file: String
        public var index: Int
        public var x: Double, y: Double, w: Double, h: Double
    }

    public var width: Double
    public var height: Double
    /// size of one A4 cell (landscape swaps them)
    public var cellWidth: Double
    public var cellHeight: Double
    public var isPDF: Bool
    public var pdfPages: [PDFPageRect]

    public var columns: Int { max(1, Int((width / cellWidth).rounded(.up))) }
    public var rows: Int { max(1, Int((height / cellHeight).rounded(.up))) }

    public init(doc: Doc, isPDFPage: Bool) {
        let landscape = doc.paper["orient"]?.string == "l"
        cellWidth = landscape ? Paper.a4Height : Paper.a4Width
        cellHeight = landscape ? Paper.a4Width : Paper.a4Height

        var mx = 0.0, my = 0.0
        for b in doc.blocks {
            let x = b["x"]?.double ?? 0, y = b["y"]?.double ?? 0, w = b["w"]?.double ?? 0
            mx = max(mx, x + w); my = max(my, y + 60)
        }
        for o in doc.images {
            mx = max(mx, (o["x"]?.double ?? 0) + (o["w"]?.double ?? 0))
            my = max(my, (o["y"]?.double ?? 0) + (o["h"]?.double ?? 0))
        }
        var rects: [PDFPageRect] = []
        var firstPDFHeight = 0.0
        for (k, o) in doc.pdfs.enumerated() {
            guard let file = o["file"]?.string else { continue }
            let ox = o["x"]?.double ?? 0, oy = o["y"]?.double ?? 0, ow = max(100, o["w"]?.double ?? 794)
            var y = oy + (isPDFPage ? 0 : Paper.pdfHeader)
            var total = 0.0
            for (i, p) in (o["pages"]?.array ?? []).enumerated() {
                let pw = max(1, p.array?.first?.double ?? 595), ph = max(1, p.array?.dropFirst().first?.double ?? 842)
                let h = ph * ow / pw
                rects.append(PDFPageRect(file: file, index: i, x: ox, y: y, w: ow, h: h))
                y += h + Paper.pdfGap
                total += h + Paper.pdfGap
            }
            if k == 0 { firstPDFHeight = total }
            mx = max(mx, ox + ow); my = max(my, oy + total)
        }
        for s in doc.strokes {
            let b = s.bounds
            if b.maxX.isFinite { mx = max(mx, b.maxX + s.width / 2); my = max(my, b.maxY + s.width / 2) }
        }
        pdfPages = rects

        if isPDFPage, let o = doc.pdfs.first {
            isPDF = true
            let ox = o["x"]?.double ?? 0, oy = o["y"]?.double ?? 0, ow = max(100, o["w"]?.double ?? 794)
            width = max(ox * 2 + ow, mx + 24).rounded(.up)
            height = max(oy + firstPDFHeight + 24, my + 40).rounded(.up)
        } else {
            isPDF = false
            width = max(Double(Paper.boardColumns) * cellWidth, ((mx - 1) / cellWidth).rounded(.up) * cellWidth)
            height = max(Double(Paper.boardRows) * cellHeight, ((my - 1) / cellHeight).rounded(.up) * cellHeight)
        }
    }

    /// The number printed on an A4 guide: down each column first (1 4 7 / 2 5 8 / 3 6 9).
    public func cellNumber(column: Int, row: Int) -> Int { column * rows + row + 1 }
}

// MARK: - export

/// One sheet of an export: a part of the board and its size on paper (points).
public struct ExportCell: Equatable, Sendable {
    public var x: Double, y: Double, w: Double, h: Double
    public var pointWidth: Double, pointHeight: Double
    /// the A4 number on the board (1 4 7 / 2 5 8 …), or the PDF page number
    public var number: Int
    public var isPDFPage: Bool
}

extension PageGeometry {
    /// What an export prints, like the web app: a PDF page document gives all its pages; an ordinary page gives
    /// only the A4 pages with something on them, in order down each column, then across.
    public func exportCells(doc: Doc) -> [ExportCell] {
        if isPDF, let o = doc.pdfs.first?.object {
            let sizes = o["pages"]?.array ?? []
            return pdfPages.filter { $0.file == o["file"]?.string }.enumerated().map { i, r in
                let s = sizes.indices.contains(i) ? sizes[i].array ?? [] : []
                return ExportCell(x: r.x, y: r.y, w: r.w, h: r.h, pointWidth: s.first?.double ?? 595.28,
                                  pointHeight: s.dropFirst().first?.double ?? 841.89, number: i + 1, isPDFPage: true)
            }
        }
        let pw = cellWidth, ph = cellHeight, cols = columns, rws = rows
        var used = Set<Int>()
        func add(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
            guard x1 > x0, y1 > y0, x0.isFinite, y0.isFinite else { return }
            let c0 = max(0, Int((x0 / pw).rounded(.down))), c1 = min(cols - 1, Int(((x1 - 0.01) / pw).rounded(.down)))
            let r0 = max(0, Int((y0 / ph).rounded(.down))), r1 = min(rws - 1, Int(((y1 - 0.01) / ph).rounded(.down)))
            guard c0 <= c1, r0 <= r1 else { return }
            for c in c0...c1 { for r in r0...r1 { used.insert(c * rws + r) } }
        }
        for s in doc.strokes {
            let b = s.bounds
            add(b.minX - s.width / 2, b.minY - s.width / 2, b.maxX + s.width / 2, b.maxY + s.width / 2)
        }
        for b in doc.blocks {
            let html = b["html"]?.string ?? ""
            if html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !html.contains("<img") && !html.contains("todo") { continue }
            let x = b["x"]?.double ?? 0, y = b["y"]?.double ?? 0, w = b["w"]?.double ?? 0
            add(x, y, x + w, y + 60)
        }
        for o in doc.images {
            let x = o["x"]?.double ?? 0, y = o["y"]?.double ?? 0, w = o["w"]?.double ?? 0, h = o["h"]?.double ?? 0
            let a = (o["r"]?.double ?? 0) * .pi / 180
            let c = abs(cos(a)), s = abs(sin(a)), cx = x + w / 2, cy = y + h / 2
            let hw = (w * c + h * s) / 2, hh = (w * s + h * c) / 2
            add(cx - hw, cy - hh, cx + hw, cy + hh)
        }
        for o in doc.pdfs {
            let x = o["x"]?.double ?? 0, y = o["y"]?.double ?? 0, w = max(100, o["w"]?.double ?? 794)
            let hgt = (o["pages"]?.array ?? []).reduce(0.0) { t, p in
                let a = p.array ?? []
                return t + (a.dropFirst().first?.double ?? 842) * w / max(1, a.first?.double ?? 595) + Paper.pdfGap
            }
            add(x, y, x + w, y + hgt + Paper.pdfHeader)
        }
        let pt = pw > ph ? (841.89, 595.28) : (595.28, 841.89)
        var out: [ExportCell] = []
        for c in 0..<cols {
            for r in 0..<rws where used.contains(c * rws + r) {
                out.append(ExportCell(x: Double(c) * pw, y: Double(r) * ph, w: pw, h: ph, pointWidth: pt.0, pointHeight: pt.1,
                                      number: c * rws + r + 1, isPDFPage: false))
            }
        }
        return out
    }
}

extension Paper {
    /// A colour for white paper, like the web export: light greys and white turn near-black, very light
    /// colours get darker, everything else stays. Components 0…1.
    public static func printColor(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let mx = max(r, g, b), mn = min(r, g, b), l = (mx + mn) / 2
        let sat = mx == mn ? 0 : (mx - mn) / (1 - abs(2 * l - 1))
        if l > 0.7 && sat < 0.35 { return (29 / 255, 29 / 255, 31 / 255) }
        if l > 0.78 { return (r * 0.55, g * 0.55, b * 0.55) }
        return (r, g, b)
    }
}
