import SwiftUI
import UIKit
import PencilKit
import ShadowCore

/// Makes a PDF of a page, like the web app's export: PDF pages and rule lines stay vector (sharp at any size),
/// ink is drawn at print sharpness. Works page by page and lets the screen breathe in between, so nothing freezes.
@MainActor
enum PageExporter {
    struct Options: Equatable {
        var white = true
        var rules = true
    }

    static func pdf(doc: Doc, geometry g: PageGeometry, drawing: PKDrawing, store: FileStore, title: String,
                    options: Options, progress: (Int, Int) -> Void) async -> Data? {
        let cells = g.exportCells(doc: doc)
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

            // 1 paper and rule lines
            under.layer.render(in: ctx)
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
            for v in over.subviews { v.isHidden = !v.frame.intersects(cell) }
            over.layer.render(in: ctx)
            // 4 ink, at print sharpness
            let inkHere = drawing.strokes.filter { $0.renderBounds.intersects(cell) }
            if !inkHere.isEmpty {
                var img: UIImage?
                UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                    img = PKDrawing(strokes: inkHere).image(from: cell, scale: 3)
                }
                img?.draw(in: cell)
            }

            UIGraphicsPopContext()
            ctx.restoreGState()
            ctx.endPDFPage()
            // let the screen update between sheets
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        ctx.closePDF()
        return data as Data
    }

    /// The ink as it should look on paper: light ink turns dark on white paper.
    static func printInk(_ d: PKDrawing, white: Bool) -> PKDrawing {
        guard white else { return d }
        return PKDrawing(strokes: d.strokes.map { s in
            var t = s
            t.ink = PKInk(s.ink.inkType, color: PaperView.printColor(s.ink.color))
            return t
        })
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
