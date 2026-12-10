#if canImport(PDFKit) && canImport(CoreGraphics)
import XCTest
import CoreGraphics
import PDFKit
@testable import ShadowCore

/// Makes PDFs to test with: each page has a black square in its top-left corner.
enum TestPDF {
    static func make(pages: [CGSize], rotate: [Int: Int] = [:], heavy: Bool = false) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: pages.first ?? CGSize(width: 612, height: 792))
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        for (i, size) in pages.enumerated() {
            var b = CGRect(origin: .zero, size: size)
            let info = [kCGPDFContextMediaBox as String: Data(bytes: &b, count: MemoryLayout<CGRect>.size)] as CFDictionary
            ctx.beginPDFPage(info)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: size.height - 100, width: 100, height: 100)) // top-left (PDF counts y from the bottom)
            if heavy {
                // lots of small shapes, like a busy lecture slide
                for k in 0..<1500 {
                    ctx.setFillColor(CGColor(red: CGFloat(k % 7) / 7, green: 0.3, blue: CGFloat(i % 5) / 5, alpha: 1))
                    ctx.fillEllipse(in: CGRect(x: CGFloat((k * 37) % Int(size.width)), y: CGFloat((k * 53) % Int(size.height)), width: 9, height: 9))
                }
            }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        guard !rotate.isEmpty, let doc = PDFDocument(data: data as Data) else { return data as Data }
        for (i, r) in rotate { doc.page(at: i)?.rotation = r }
        return doc.dataRepresentation() ?? data as Data
    }

    /// Brightness (0 dark … 1 white) of the pixel at a fraction of the image.
    static func brightness(_ img: CGImage, _ fx: CGFloat, _ fy: CGFloat) -> CGFloat {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        // the buffer's first row is the top of the picture
        let x = min(w - 1, Int(fx * CGFloat(w))), y = min(h - 1, Int(fy * CGFloat(h)))
        let i = (y * w + x) * 4
        return (CGFloat(px[i]) + CGFloat(px[i + 1]) + CGFloat(px[i + 2])) / (3 * 255)
    }
}

final class PDFTests: XCTestCase {
    private var dir: URL!

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("pdftest-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testPageSizesLikeTheWebApp() throws {
        let data = TestPDF.make(pages: [CGSize(width: 612, height: 792), CGSize(width: 842, height: 595), CGSize(width: 595.3, height: 841.9)],
                                rotate: [2: 90])
        let info = try PDFInfo.read(data)
        XCTAssertEqual(info.pages, [[612, 792], [842, 595], [841.9, 595.3]])
        XCTAssertThrowsError(try PDFInfo.read(Data("not a pdf".utf8)))
    }

    func testDrawingIsTheRightWayRound() throws {
        let data = TestPDF.make(pages: [CGSize(width: 600, height: 800), CGSize(width: 600, height: 800)], rotate: [1: 90])
        let doc = CGPDFDocument(CGDataProvider(data: data as CFData)!)!
        let a = try XCTUnwrap(PDFRaster.render(doc, index: 0, width: 300))
        XCTAssertEqual(a.width, 300); XCTAssertEqual(a.height, 400)
        XCTAssertLessThan(TestPDF.brightness(a, 0.05, 0.05), 0.2, "square at the top left")
        XCTAssertGreaterThan(TestPDF.brightness(a, 0.95, 0.95), 0.9, "white elsewhere")
        XCTAssertGreaterThan(TestPDF.brightness(a, 0.95, 0.05), 0.9)
        // turned a quarter clockwise: the square is now at the top right, and the page is wide
        let b = try XCTUnwrap(PDFRaster.render(doc, index: 1, width: 400))
        XCTAssertEqual(b.width, 400); XCTAssertEqual(b.height, 300)
        XCTAssertLessThan(TestPDF.brightness(b, 0.96, 0.05), 0.2, "square at the top right")
        XCTAssertGreaterThan(TestPDF.brightness(b, 0.04, 0.05), 0.9)
        // only a part, very sharp: the top-left 200×200 of a 1200-wide page is mostly the square
        let c = try XCTUnwrap(PDFRaster.render(doc, index: 0, width: 1200, crop: CGRect(x: 0, y: 0, width: 200, height: 200)))
        XCTAssertEqual(c.width, 200); XCTAssertEqual(c.height, 200)
        XCTAssertLessThan(TestPDF.brightness(c, 0.5, 0.5), 0.2)
    }

    func testWidthSteps() {
        XCTAssertEqual(PDFRaster.width(forShownWidth: 794, zoom: 1, scale: 2, aspect: 1.41), 1792)
        XCTAssertEqual(PDFRaster.width(forShownWidth: 794, zoom: 0.1, scale: 2, aspect: 1.41), 256)
        // very zoomed in: capped at about 9 megapixels
        let w = PDFRaster.width(forShownWidth: 794, zoom: 4, scale: 2, aspect: 1.41)
        XCTAssertLessThanOrEqual(Double(w * w) * 1.41, 9e6)
        XCTAssertGreaterThan(w, 2000)
    }

    private func cache(_ url: URL, _ queue: DispatchQueue) -> PDFPageCache {
        let c = PDFPageCache(directory: dir.appendingPathComponent("cache"), memoryLimit: 400_000_000) { _ in url }
        c.deliver = queue
        return c
    }

    func testGoingBackToAPageIsInstant() throws {
        let url = dir.appendingPathComponent("a.pdf")
        try TestPDF.make(pages: Array(repeating: CGSize(width: 595, height: 842), count: 12), heavy: true).write(to: url)
        let q = DispatchQueue(label: "deliver")
        let c = cache(url, q)
        let t = PDFTicket()

        func get(_ i: Int, _ w: Int = 1536) -> (CGImage?, PDFPageCache.Source, Double) {
            let done = expectation(description: "page \(i)")
            var out: (CGImage?, PDFPageCache.Source) = (nil, .render)
            let start = Date()
            c.request(file: "f1", index: i, width: w, priority: 0, ticket: t) { img, _, src in out = (img, src); done.fulfill() }
            wait(for: [done], timeout: 30)
            return (out.0, out.1, Date().timeIntervalSince(start) * 1000)
        }

        let first = get(1)
        XCTAssertNotNil(first.0); XCTAssertEqual(first.1, .render)
        XCTAssertEqual(first.0?.width, 1536)
        _ = get(9)
        // page 2 → page 10 → back to page 2: straight from memory, no drawing
        let back = get(1)
        XCTAssertEqual(back.1, .memory)
        XCTAssertNotNil(c.cached(file: "f1", index: 1, width: 1536), "available at once, without waiting")
        XCTAssertNotNil(c.cached(file: "f1", index: 1, width: 1024), "a sharper copy is fine for a smaller need")
        print("PDF timing: first draw \(Int(first.2)) ms, back from memory \(String(format: "%.2f", back.2)) ms")

        // reopening the app: a new cache finds the pictures on disk
        c.settle()
        let again = cache(url, q)
        let done = expectation(description: "from disk")
        var src: PDFPageCache.Source?
        let start = Date()
        again.request(file: "f1", index: 9, width: 1536, priority: 0, ticket: PDFTicket()) { img, _, s in
            XCTAssertNotNil(img); src = s; done.fulfill()
        }
        wait(for: [done], timeout: 30)
        XCTAssertEqual(src, .disk)
        print("PDF timing: from disk after reopening \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    }

    func testMostWantedPagesFirstAndCancelled() throws {
        let url = dir.appendingPathComponent("b.pdf")
        try TestPDF.make(pages: Array(repeating: CGSize(width: 595, height: 842), count: 20), heavy: true).write(to: url)
        let q = DispatchQueue(label: "deliver")
        let c = cache(url, q)
        var order: [Int] = []
        let lock = NSLock()
        let all = expectation(description: "all")
        all.expectedFulfillmentCount = 6
        // keep the drawing queue busy, then ask for pages with different urgency
        c.request(file: "f1", index: 0, width: 3072, priority: 0, ticket: PDFTicket()) { _, _, _ in all.fulfill() }
        let old = PDFTicket()
        for i in 10..<14 { c.request(file: "f1", index: i, width: 1024, priority: 0, ticket: old) { _, _, _ in XCTFail("cancelled \(i) was drawn") } }
        old.cancel()
        let t = PDFTicket()
        for (i, p) in [(5, 3.0), (6, 1.0), (7, 2.0), (8, 0.5)] {
            c.request(file: "f1", index: i, width: 1024, priority: p, ticket: t) { _, _, _ in
                lock.lock(); order.append(i); lock.unlock(); all.fulfill()
            }
        }
        c.request(file: "f1", index: 6, width: 1024, priority: 1, ticket: t) { _, _, _ in all.fulfill() } // the same page twice: drawn once
        wait(for: [all], timeout: 60)
        XCTAssertEqual(order, [8, 6, 7, 5])
        c.settle()
        XCTAssertEqual(c.stats.render, 5, "the first page plus 4, nothing twice, nothing cancelled")
    }

    func testAddAPDFPage() throws {
        let lib = Library(store: try FileStore(root: dir.appendingPathComponent("lib")))
        let bag = try lib.add(.bag, under: nil, title: "B"), book = try lib.add(.book, under: bag.id, title: "K")
        let sec = try lib.add(.section, under: book.id, title: "S")
        let data = TestPDF.make(pages: [CGSize(width: 612, height: 792), CGSize(width: 612, height: 792)])
        let info = try PDFInfo.read(data)
        let id = Library.newFileId()
        try lib.store.saveFile(FileMeta(id: id, name: "Lecture 3.pdf", type: "application/pdf", size: data.count), bytes: data)
        lib.addSavedFile(id)
        let page = try lib.addPDFPage(under: sec.id, name: "Lecture 3", fileId: id, pages: info.pages)
        XCTAssertTrue(page.isPDF)
        XCTAssertTrue(lib.pendingFiles.contains(id))
        let d = try XCTUnwrap(lib.doc(page.id))
        XCTAssertEqual(d.paper["rule"]?.string, "none")
        let o = try XCTUnwrap(d.pdfs.first?.object)
        XCTAssertEqual(o["file"]?.string, id)
        XCTAssertEqual(o["x"]?.double, 40); XCTAssertEqual(o["y"]?.double, 110); XCTAssertEqual(o["w"]?.double, 794)
        let g = PageGeometry(doc: d, isPDFPage: true)
        XCTAssertTrue(g.isPDF)
        XCTAssertEqual(g.pdfPages.count, 2)
        XCTAssertEqual(g.pdfPages[1].y, 110 + 792 * 794 / 612 + 22, accuracy: 0.01)
    }
}
#endif
