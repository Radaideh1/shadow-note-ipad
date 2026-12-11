import SwiftUI
import UIKit
import ShadowCore

/// Makes a PDF of a page, like the web app's export: PDF pages and rule lines stay vector (sharp at any size),
/// ink is drawn at print sharpness. Works page by page and lets the screen breathe in between, so nothing freezes.
@MainActor
enum PageExporter {
    struct Options: Equatable {
        var white = true
        var rules = true
    }

    static func pdf(doc: Doc, geometry g: PageGeometry, auto: UIColor, store: FileStore, title: String,
                    options: Options, progress: (Int, Int) -> Void) async -> Data? {
        let cells = g.exportCells(doc: doc)
        NSLog("SNExport: start, %d sheets", cells.count)
        guard !cells.isEmpty else { return nil }
        let under = PaperView(), over = PaperView()
        under.build(doc: doc, geometry: g, store: store, print: .init(part: .under, white: options.white, rules: options.rules))
        over.build(doc: doc, geometry: g, store: store, print: .init(part: .over, white: options.white, rules: options.rules))
        var pdfDocs: [String: CGPDFDocument] = [:]

        let data = NSMutableData()
        var first = CGRect(x: 0, y: 0, width: cells[0].pointWidth, height: cells[0].pointHeight)
        let meta = [kCGPDFContextTitle as String: title, kCGPDFContextCreator as String: "Shadow Note"] as CFDictionary
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &first, meta) else { return nil }

        for (n, c) in cells.enumerated() {
            progress(n + 1, cells.count)
            var box = CGRect(x: 0, y: 0, width: c.pointWidth, height: c.pointHeight)
            let info = [kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary
            ctx.beginPDFPage(info)
            let cell = CGRect(x: c.x, y: c.y, width: c.w, height: c.h)
            let s = CGFloat(c.pointWidth) / cell.width
            ctx.saveGState()
            // y down, in page units, this sheet's part of the board
            ctx.translateBy(x: 0, y: box.height)
            ctx.scaleBy(x: s, y: -s)
            ctx.translateBy(x: -cell.minX, y: -cell.minY)
            ctx.clip(to: cell)
            UIGraphicsPushContext(ctx)

            NSLog("SNExport: sheet %d of %d", n + 1, cells.count)
            // 1 paper (just this sheet) and, on ordinary pages, rule lines
            ctx.setFillColor((under.backgroundColor ?? .white).cgColor)
            ctx.fill(cell)
            if !g.isPDF, options.rules, under.layer.sublayers?.isEmpty == false {
                for l in under.layer.sublayers ?? [] { l.render(in: ctx) }
            }
            // 2 PDF pages, vector
            for r in g.pdfPages {
                let rect = CGRect(x: r.x, y: r.y, width: r.w, height: r.h)
                guard rect.intersects(cell) else { continue }
                if pdfDocs[r.file] == nil, let u = store.fileURL(id: r.file), let d = CGPDFDocument(u as CFURL) { pdfDocs[r.file] = d }
                guard let page = pdfDocs[r.file]?.page(at: r.index + 1) else { continue }
                ctx.saveGState()
                ctx.translateBy(x: rect.minX, y: rect.maxY)
                ctx.scaleBy(x: 1, y: -1)
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
                PDFRaster.draw(page, in: ctx, width: rect.width)
                ctx.restoreGState()
            }
            // 3 pictures and text (only what is on this sheet)
            for v in over.printViews where v.frame.intersects(cell) {
                ctx.saveGState()
                // place it like the screen does: around its centre, turned if it is turned
                ctx.translateBy(x: v.center.x, y: v.center.y)
                ctx.concatenate(v.transform)
                ctx.translateBy(x: -v.bounds.width / 2, y: -v.bounds.height / 2)
                if let t = v as? TemplateView { t.drawVector(in: ctx) } else { v.layer.render(in: ctx) }
                ctx.restoreGState()
            }
            // 4 ink, as vector lines (sharp at any size, like the web export)
            drawInk(doc.strokes, in: ctx, cell: cell, white: options.white, auto: auto)

            UIGraphicsPopContext()
            ctx.restoreGState()
            ctx.endPDFPage()
            // let the screen update between sheets
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        ctx.closePDF()
        NSLog("SNExport: done, %d bytes", data.length)
        return data as Data
    }

    /// Ink as vector lines: highlighters first, then pens; pressure gives each piece its width.
    static func drawInk(_ strokes: [Stroke], in ctx: CGContext, cell: CGRect, white: Bool, auto: UIColor) {
        let dark = UIColor(red: 29 / 255, green: 29 / 255, blue: 31 / 255, alpha: 1)
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        // highlighters: drawn solid into one see-through layer, so overlaps do not get darker (like on screen)
        let hls = strokes.filter { $0.tool == .hl }
        if !hls.isEmpty {
            ctx.setAlpha(0.34)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            ctx.setAlpha(1)
            for s in hls { drawOne(s) }
            ctx.endTransparencyLayer()
            ctx.setAlpha(1)
        }
        for s in strokes where s.tool == .pen { drawOne(s) }
        ctx.restoreGState()

        func drawOne(_ s: Stroke) {
            let n = s.points.count / 3
            guard n >= 1 else { return }
            let b = s.bounds
            guard b.minX.isFinite, CGRect(x: b.minX, y: b.minY, width: b.maxX - b.minX, height: b.maxY - b.minY)
                .insetBy(dx: -s.width, dy: -s.width).intersects(cell) else { return }
            var col: UIColor = s.color == "auto" ? (white ? dark : auto) : (InkConvert.color(hex: s.color) ?? auto)
            if white && s.color != "auto" { col = PaperView.printColor(col) }
            func pt(_ i: Int) -> CGPoint { CGPoint(x: s.points[i * 3], y: s.points[i * 3 + 1]) }

            ctx.setStrokeColor(col.cgColor)
            ctx.setFillColor(col.cgColor)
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

    /// A file name with only letters, digits, spaces and . _ -
    static func fileName(_ title: String) -> String {
        let kept = title.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || " ._-".unicodeScalars.contains($0) ? Character($0) : " " }
        let name = String(kept).split(separator: " ").joined(separator: " ")
        return (name.isEmpty ? "Shadow Note" : String(name.prefix(80))) + ".pdf"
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
        let made = await editor.export(options: .init(white: white, rules: rules), title: title) { n, total in step = (n, total) }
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
