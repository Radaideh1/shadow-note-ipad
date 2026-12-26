import SwiftUI
import UIKit
import ShadowCore

/// where the export draws PDF pages and ink
private let exportQueue = DispatchQueue(label: "shadow-note.export", qos: .userInitiated)

/// Makes a PDF of a page, like the web app's export: PDF pages and rule lines stay vector (sharp at any size),
/// ink is drawn at print sharpness. The PDF pages and the ink — most of the work — are drawn on a background
/// queue; only the parts made of views (rule lines, pictures, text) are drawn on the main thread, sheet by sheet,
/// so the screen keeps going.
@MainActor
enum PageExporter {
    struct Options: Equatable {
        var white = true
        var rules = true
    }

    /// Lets the PDF being made go back and forth between the main thread and the export queue (never both at once).
    private final class Shared: @unchecked Sendable {
        let ctx: CGContext
        var docs: [String: CGPDFDocument] = [:]
        init(_ ctx: CGContext) { self.ctx = ctx }
    }

    /// Run `body` on the export queue and wait for it (the main thread is free meanwhile).
    private static func offMain(_ body: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            exportQueue.async { body(); done.resume() }
        }
    }

    static func pdf(doc: Doc, geometry g: PageGeometry, auto: UIColor, store: FileStore, title: String,
                    options: Options, progress: (Int, Int) -> Void) async -> Data? {
        let started = CACurrentMediaTime()
        let cells = g.exportCells(doc: doc)
        NSLog("SNExport: start, %d sheets", cells.count)
        guard !cells.isEmpty else { return nil }
        let under = PaperView(), over = PaperView()
        Perf.measure("export: paper views") {
            under.build(doc: doc, geometry: g, store: store, print: .init(part: .under, white: options.white, rules: options.rules))
            over.build(doc: doc, geometry: g, store: store, print: .init(part: .over, white: options.white, rules: options.rules))
        }

        let data = NSMutableData()
        var first = CGRect(x: 0, y: 0, width: cells[0].pointWidth, height: cells[0].pointHeight)
        let meta = [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "Shadow Note"] as CFDictionary
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &first, meta) else { return nil }
        let shared = Shared(ctx)
        // the ink, sorted once for all sheets (each sheet only looks at the strokes that reach it)
        let ink = InkPrint(strokes: doc.strokes, white: options.white, auto: auto)
        let pdfPages = g.pdfPages
        let paperColor = (under.backgroundColor ?? .white).cgColor
        let rules = !g.isPDF && options.rules && under.layer.sublayers?.isEmpty == false ? (under.layer.sublayers ?? []) : []
        var lastReport = 0.0
        var lastBreath = CACurrentMediaTime()

        for (n, c) in cells.enumerated() {
            // the sheet count on screen changes a few times a second, not for every sheet
            let now = CACurrentMediaTime()
            if n == 0 || n == cells.count - 1 || now - lastReport > 0.15 { progress(n + 1, cells.count); lastReport = now }
            let sheetStart = now
            var box = CGRect(x: 0, y: 0, width: c.pointWidth, height: c.pointHeight)
            let info = [kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary
            let cell = CGRect(x: c.x, y: c.y, width: c.w, height: c.h)
            let s = CGFloat(c.pointWidth) / cell.width
            ctx.beginPDFPage(info)
            ctx.saveGState()
            // y down, in page units, this sheet's part of the board
            ctx.translateBy(x: 0, y: box.height)
            ctx.scaleBy(x: s, y: -s)
            ctx.translateBy(x: -cell.minX, y: -cell.minY)
            ctx.clip(to: cell)

            // 1 paper (just this sheet) and, on ordinary pages, rule lines (layers: main thread)
            ctx.setFillColor(paperColor)
            ctx.fill(cell)
            if !rules.isEmpty {
                Perf.measure("export: rule lines on one sheet") {
                    UIGraphicsPushContext(ctx)
                    for l in rules { l.render(in: ctx) }
                    UIGraphicsPopContext()
                }
            }
            // 2 PDF pages, vector (background)
            if pdfPages.contains(where: { CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h).intersects(cell) }) {
                await offMain { drawPDFPages(pdfPages, in: shared, cell: cell, store: store) }
            }
            // 3 pictures and text, only what is on this sheet (views: main thread)
            let views = over.printViews.filter { $0.frame.intersects(cell) }
            if !views.isEmpty {
                let viewsStart = CACurrentMediaTime()
                defer { Perf.note("export: pictures and text on one sheet", ms: (CACurrentMediaTime() - viewsStart) * 1000) }
                UIGraphicsPushContext(ctx)
                for v in views {
                    ctx.saveGState()
                    // place it like the screen does: around its centre, turned if it is turned
                    ctx.translateBy(x: v.center.x, y: v.center.y)
                    ctx.concatenate(v.transform)
                    ctx.translateBy(x: -v.bounds.width / 2, y: -v.bounds.height / 2)
                    if let t = v as? TemplateView { t.drawVector(in: ctx) } else if let t = v as? BoxContentView { t.drawVector(in: ctx) } else { v.layer.render(in: ctx) }
                    ctx.restoreGState()
                }
                UIGraphicsPopContext()
            }
            // 4 ink, as vector lines (background)
            if ink.reaches(cell) {
                await offMain { ink.draw(in: shared.ctx, cell: cell) }
            }

            ctx.restoreGState()
            ctx.endPDFPage()
            Perf.note("export: one sheet", ms: (CACurrentMediaTime() - sheetStart) * 1000)
            // the screen gets a moment to update at least every 50 ms
            if CACurrentMediaTime() - lastBreath > 0.05 {
                try? await Task.sleep(nanoseconds: 1_000_000)
                lastBreath = CACurrentMediaTime()
            }
        }
        await offMain { shared.ctx.closePDF() }
        Perf.note("export: all", ms: (CACurrentMediaTime() - started) * 1000)
        NSLog("SNExport: done, %d bytes", data.length)
        return data as Data
    }

    /// The PDF pages that reach this sheet, as vector (each PDF is opened once for the whole export).
    nonisolated private static func drawPDFPages(_ pages: [PageGeometry.PDFPageRect], in shared: Shared, cell: CGRect, store: FileStore) {
        let ctx = shared.ctx
        for r in pages {
            let rect = CGRect(x: r.x, y: r.y, width: r.w, height: r.h)
            guard rect.intersects(cell) else { continue }
            if shared.docs[r.file] == nil, let u = store.fileURL(id: r.file), let d = CGPDFDocument(u as CFURL) { shared.docs[r.file] = d }
            guard let page = shared.docs[r.file]?.page(at: r.index + 1) else { continue }
            ctx.saveGState()
            ctx.translateBy(x: rect.minX, y: rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
            PDFRaster.draw(page, in: ctx, width: rect.width)
            ctx.restoreGState()
        }
    }

    /// A file name with only letters, digits, spaces and . _ -
    static func fileName(_ title: String) -> String {
        let kept = title.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || " ._-".unicodeScalars.contains($0) ? Character($0) : " " }
        let name = String(kept).split(separator: " ").joined(separator: " ")
        return (name.isEmpty ? "Shadow Note" : String(name.prefix(80))) + ".pdf"
    }
}

/// The page's ink, ready to print sheet by sheet: colours worked out and each stroke's box measured once
/// (not again for every sheet). Works on values only, so it can draw on any thread.
struct InkPrint: @unchecked Sendable {
    private struct Line {
        let stroke: Stroke
        let box: CGRect
        let color: CGColor
    }
    private let highlights: [Line]
    private let pens: [Line]

    init(strokes: [Stroke], white: Bool, auto: UIColor) {
        let dark = UIColor(red: 29 / 255, green: 29 / 255, blue: 31 / 255, alpha: 1)
        func line(_ s: Stroke) -> Line? {
            guard s.points.count >= 3 else { return nil }
            let b = s.bounds
            guard b.minX.isFinite else { return nil }
            var col: UIColor = s.color == "auto" ? (white ? dark : auto) : (InkConvert.color(hex: s.color) ?? auto)
            if white && s.color != "auto" { col = InkPrint.printColor(col) }
            let box = CGRect(x: b.minX, y: b.minY, width: b.maxX - b.minX, height: b.maxY - b.minY).insetBy(dx: -s.width, dy: -s.width)
            return Line(stroke: s, box: box, color: col.cgColor)
        }
        highlights = strokes.filter { $0.tool == .hl }.compactMap(line)
        pens = strokes.filter { $0.tool == .pen }.compactMap(line)
    }

    /// Colours for white paper (light ones turn dark), like the web export.
    static func printColor(_ c: UIColor) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard c.getRed(&r, green: &g, blue: &b, alpha: &a) else { return c }
        let p = Paper.printColor(Double(r), Double(g), Double(b))
        return UIColor(red: CGFloat(p.0), green: CGFloat(p.1), blue: CGFloat(p.2), alpha: a)
    }

    func reaches(_ cell: CGRect) -> Bool {
        highlights.contains { $0.box.intersects(cell) } || pens.contains { $0.box.intersects(cell) }
    }

    func draw(in ctx: CGContext, cell: CGRect) {
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        // highlighters: drawn solid into one see-through layer, so overlaps do not get darker (like on screen)
        let hls = highlights.filter { $0.box.intersects(cell) }
        if !hls.isEmpty {
            ctx.setAlpha(0.34)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setAlpha(1)
            for l in hls { drawOne(l, ctx) }
            ctx.endTransparencyLayer()
            ctx.setAlpha(1)
        }
        for l in pens where l.box.intersects(cell) { drawOne(l, ctx) }
        ctx.restoreGState()
    }

    private func drawOne(_ l: Line, _ ctx: CGContext) {
        let s = l.stroke
        let n = s.points.count / 3
        guard n >= 1 else { return }
        func pt(_ i: Int) -> CGPoint { CGPoint(x: s.points[i * 3], y: s.points[i * 3 + 1]) }

        ctx.setStrokeColor(l.color)
        ctx.setFillColor(l.color)
        if n == 1 {
            let w = CGFloat(s.tool == .hl || s.noPressure ? s.width : InkConvert.pressureWidth(s.width, s.points[2]))
            ctx.fillEllipse(in: CGRect(x: pt(0).x - w / 2, y: pt(0).y - w / 2, width: w, height: w))
            return
        }
        if s.tool == .hl || s.noPressure || s.straight {
            // one even line
            ctx.setLineWidth(CGFloat(s.width))
            ctx.beginPath()
            ctx.move(to: pt(0))
            for i in 1..<n { ctx.addLine(to: pt(i)) }
            ctx.strokePath()
            return
        }
        // pressure: pieces of the same width are drawn together
        var i = 1
        while i < n {
            let w = (InkConvert.pressureWidth(s.width, (s.points[(i - 1) * 3 + 2] + s.points[i * 3 + 2]) / 2) * 4).rounded() / 4
            ctx.setLineWidth(CGFloat(w))
            ctx.beginPath()
            ctx.move(to: pt(i - 1))
            ctx.addLine(to: pt(i))
            var j = i + 1
            while j < n {
                let wj = (InkConvert.pressureWidth(s.width, (s.points[(j - 1) * 3 + 2] + s.points[j * 3 + 2]) / 2) * 4).rounded() / 4
                if wj != w { break }
                ctx.addLine(to: pt(j))
                j += 1
            }
            ctx.strokePath()
            i = j
        }
    }
}

/// Export or print the open page.
struct ExportSheet: View {
    @Environment(Editor.self) private var editor
    @Environment(\.dismiss) private var dismiss
    let title: String
    @AppStorage("export.white") private var white = true
    @AppStorage("export.rules") private var rules = true
    @State private var file: URL?
    @State private var count = 0
    @State private var numbers: [Int] = []
    @State private var isPDF = false
    @State private var step = (0, 0)
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("White paper, dark ink", isOn: $white)
                    if !isPDF { Toggle("Rule lines", isOn: $rules) }
                }
                Section {
                    if let file {
                        ShareLink(item: file) { Label("Share or save the PDF…", systemImage: "square.and.arrow.up") }
                            .accessibilityIdentifier("sharePDF")
                        Button { print(file) } label: { Label("Print…", systemImage: "printer") }
                    } else if failed {
                        Text(count == 0 ? "Nothing written on the A4 pages yet." : "Couldn't make the PDF.").foregroundStyle(Theme.mute)
                    } else {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(step.1 > 0 ? "Preparing page \(step.0) of \(step.1)…" : "Preparing…").foregroundStyle(Theme.mute)
                        }
                    }
                } footer: {
                    if count > 0 {
                        Text(isPDF ? "All \(count) pages of this PDF, with your notes."
                                   : "\(count) A4 page\(count == 1 ? "" : "s") with writing, in order down each column (A4 \(numbers.map(String.init).joined(separator: ", "))). Empty pages are left out.")
                    }
                }
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: "\(white)-\(rules)") { await make() }
        }
        .presentationDetents([.medium])
    }

    private func make() async {
        file = nil; failed = false; step = (0, 0)
        let start = CACurrentMediaTime()
        Perf.count("export: started")
        let made = await editor.export(options: .init(white: white, rules: rules), title: title) { n, total in step = (n, total) }
        Perf.note("export: tap to file", ms: (CACurrentMediaTime() - start) * 1000)
        count = made.cells.count
        numbers = made.cells.map(\.number)
        isPDF = made.cells.first?.isPDFPage ?? false
        if let u = made.url { file = u } else { failed = true }
    }

    private func print(_ url: URL) {
        let p = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = title
        info.outputType = .general
        p.printInfo = info
        p.printingItem = url
        if let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first, let v = w.rootViewController?.view {
            var top = w.rootViewController
            while let next = top?.presentedViewController { top = next }
            let host = top?.view ?? v
            p.present(from: CGRect(x: host.bounds.midX, y: host.bounds.midY, width: 1, height: 1), in: host, animated: true)
        } else {
            p.present(animated: true)
        }
    }
}
