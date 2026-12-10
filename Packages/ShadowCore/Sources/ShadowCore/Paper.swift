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
