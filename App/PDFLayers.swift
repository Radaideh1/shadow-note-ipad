import UIKit
import SwiftUI
import ShadowCore

/// The one cache of rendered PDF pages for the whole app (all pages, all screens).
enum PDFCache {
    private(set) static var shared: PDFPageCache?

    static func configure(store: FileStore, uiTest: Bool) {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = uiTest ? store.root.appendingPathComponent("pdf-cache") : caches.appendingPathComponent("pdf-pages")
        let mem = Int(min(max(Double(ProcessInfo.processInfo.physicalMemory) / 8, 160e6), 640e6))
        let s = store
        shared = PDFPageCache(directory: dir, memoryLimit: mem) { id in s.fileURL(id: id) }
    }
}

/// A PDF page of the open page, as seen by the screen.
struct PDFPageRef: Hashable, Identifiable {
    let file: String
    let index: Int
    /// height / width
    let aspect: Double
    let number: Int
    var id: String { "\(file)|\(index)" }
}

/// The PDF pages of one page view: light layers that get their pictures from the cache as you scroll.
/// Only pages near the screen hold a picture; the rest are empty white sheets, so a 500-page PDF costs no more
/// than a 5-page one. A page you saw a moment ago comes back from memory with no waiting.
final class PDFPageLayers {
    final class Page {
        let rect: CGRect
        let file: String
        let index: Int
        let layer = CALayer()
        var shown = 0
        var pending = 0
        var source = ""
        var detail: CALayer?
        var missing = false
        init(rect: CGRect, file: String, index: Int) { self.rect = rect; self.file = file; self.index = index }
    }

    private(set) var pages: [Page] = []
    private var ticket = PDFTicket()
    private var detailTicket = PDFTicket()
    private var lastVisible: CGRect = .null
    private var lastZoom: CGFloat = 1
    private var lastScale: CGFloat = 2
    private var visibleKey = [Int]()
    private var generation = 0
    /// a page got a new picture (the host updates the page number status)
    var onChange: (() -> Void)?

    private static let quiet: [String: CAAction] = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(),
                                                     "frame": NSNull(), "hidden": NSNull(), "sublayers": NSNull()]

    var refs: [PDFPageRef] {
        pages.enumerated().map { PDFPageRef(file: $1.file, index: $1.index, aspect: Double($1.rect.height / max($1.rect.width, 1)), number: $0 + 1) }
    }

    func build(_ g: PageGeometry, store: FileStore, in parent: CALayer) {
        ticket.cancel(); ticket = PDFTicket()
        detailTicket.cancel(); detailTicket = PDFTicket()
        for p in pages { p.layer.removeFromSuperlayer() }
        generation += 1
        visibleKey = []
        var files: [String: Bool] = [:]
        pages = g.pdfPages.map { r in
            let p = Page(rect: CGRect(x: r.x, y: r.y, width: r.w, height: r.h), file: r.file, index: r.index)
            let l = p.layer
            l.actions = Self.quiet
            l.frame = p.rect
            l.backgroundColor = UIColor.white.cgColor
            l.contentsGravity = .resize
            l.isOpaque = true
            l.shadowColor = UIColor.black.cgColor
            l.shadowOpacity = 0.35
            l.shadowRadius = 4
            l.shadowOffset = CGSize(width: 0, height: 1)
            l.shadowPath = CGPath(rect: CGRect(origin: .zero, size: p.rect.size), transform: nil)
            let have = files[r.file] ?? store.hasFile(id: r.file)
            files[r.file] = have
            if !have {
                p.missing = true
                l.backgroundColor = UIColor(white: 0.93, alpha: 1).cgColor
                if r.index == 0 || r.index % 10 == 0 {
                    let t = CATextLayer()
                    t.actions = Self.quiet
                    t.string = "This PDF is still on its way from your server."
                    t.fontSize = 22
                    t.foregroundColor = UIColor.darkGray.cgColor
                    t.alignmentMode = .center
                    t.isWrapped = true
                    t.contentsScale = 2
                    t.frame = CGRect(x: 30, y: min(120, p.rect.height / 3), width: p.rect.width - 60, height: 80)
                    l.addSublayer(t)
                }
            }
            parent.addSublayer(l)
            return p
        }
        for f in files.keys where files[f] == true { PDFCache.shared?.prepare(file: f) }
        // straight back to what was on screen, from memory
        if !lastVisible.isNull { update(visible: lastVisible, zoom: lastZoom, scale: lastScale, settled: true) }
    }

    /// Some PDF was missing and has arrived since.
    func filesArrived(_ store: FileStore) -> Bool {
        pages.contains { $0.missing && store.hasFile(id: $0.file) }
    }

    /// Index of the page under the given height (page units), or the nearest one.
    func pageIndex(atY y: CGFloat) -> Int? {
        guard !pages.isEmpty else { return nil }
        var lo = 0, hi = pages.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if pages[mid].rect.maxY + 11 < y { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    func wanted(_ p: Page, zoom: CGFloat, scale: CGFloat) -> Int {
        PDFRaster.width(forShownWidth: Double(p.rect.width), zoom: Double(zoom), scale: Double(scale),
                        aspect: Double(p.rect.height / max(p.rect.width, 1)))
    }

    func isReady(_ i: Int) -> Bool {
        guard pages.indices.contains(i) else { return false }
        let p = pages[i]
        return p.missing || Double(p.shown) >= Double(wanted(p, zoom: lastZoom, scale: lastScale)) * 0.96
    }

    /// Call whenever the visible part changes. `settled`: scrolling and zooming have stopped.
    func update(visible vis: CGRect, zoom: CGFloat, scale: CGFloat, settled: Bool) {
        lastVisible = vis; lastZoom = zoom; lastScale = scale
        guard let cache = PDFCache.shared, !pages.isEmpty, vis.height > 0 else { return }
        let H = vis.height
        let near = vis.insetBy(dx: -vis.width, dy: -1.2 * H)
        let keep = vis.insetBy(dx: -2 * vis.width, dy: -3 * H)

        guard let first = pageIndex(atY: keep.minY) else { return }
        var visibleNow: [Int] = []
        var i = first
        while i < pages.count, pages[i].rect.minY <= keep.maxY {
            if pages[i].rect.intersects(vis) { visibleNow.append(i) }
            i += 1
        }
        let lastKept = i - 1
        // the screen moved to other pages (or zoomed to another sharpness): old requests are dropped
        let bucket = pages[visibleNow.first ?? first].rect.width > 0 ? wanted(pages[visibleNow.first ?? first], zoom: zoom, scale: scale) : 0
        let key = visibleNow + [bucket]
        if key != visibleKey {
            visibleKey = key
            ticket.cancel(); ticket = PDFTicket()
            for p in pages where p.pending > 0 { p.pending = 0 }
        }

        // pictures far away are let go (they stay in the cache)
        for p in pages where p.shown > 0 && !p.rect.intersects(keep) {
            p.layer.contents = nil; p.shown = 0; p.source = ""
            p.detail?.removeFromSuperlayer(); p.detail = nil
        }

        let centre = vis.midY
        var prefetch: [Int] = []
        if let lastVis = visibleNow.last { prefetch += Array(stride(from: lastVis + 1, to: min(pages.count, lastVis + 4), by: 1)) }
        if let firstVis = visibleNow.first { prefetch += Array(stride(from: max(0, firstVis - 2), to: firstVis, by: 1)) }

        for k in stride(from: first, through: max(first, lastKept), by: 1) where k < pages.count {
            let p = pages[k]
            guard !p.missing, p.rect.intersects(near) || prefetch.contains(k) else { continue }
            let isVisible = p.rect.intersects(vis)
            let want = wanted(p, zoom: zoom, scale: scale)
            if Double(p.shown) >= Double(want) * 0.96 { continue }
            // already in memory: shown right now, no waiting
            if let c = cache.cached(file: p.file, index: p.index, width: want), c.width > p.shown {
                p.layer.contents = c.image; p.shown = c.width; p.source = "memory"
            }
            if Double(p.shown) >= Double(want) * 0.96 { continue }
            // while moving, a page that already shows something waits until you stop
            if !settled && p.shown > 0 { continue }
            if p.pending >= want { continue }
            p.pending = want
            let dist = Double(abs(p.rect.midY - centre)) / 100_000
            let priority = (isVisible ? 0 : prefetch.contains(k) && !p.rect.intersects(near) ? 2 : 1) + dist
            let b = generation
            cache.request(file: p.file, index: p.index, width: want, priority: priority, ticket: ticket) { [weak self, weak p] img, w, src in
                guard let self, let p, self.generation == b else { return }
                if p.pending == want { p.pending = 0 }
                guard let img, w > p.shown, p.rect.intersects(self.lastVisible.insetBy(dx: -2 * self.lastVisible.width, dy: -3 * self.lastVisible.height)) else { return }
                p.layer.contents = img; p.shown = w; p.source = src.rawValue
                self.onChange?()
            }
        }
        if settled { updateDetail(visibleNow, vis: vis, zoom: zoom, scale: scale, cache: cache) }
        onChange?()
    }

    /// Very zoomed in: the visible part of each visible page is drawn again exactly at screen sharpness.
    private func updateDetail(_ visible: [Int], vis: CGRect, zoom: CGFloat, scale: CGFloat, cache: PDFPageCache) {
        detailTicket.cancel(); detailTicket = PDFTicket()
        for (k, p) in pages.enumerated() where p.detail != nil && !visible.contains(k) {
            p.detail?.removeFromSuperlayer(); p.detail = nil
        }
        for k in visible {
            let p = pages[k]
            let need = p.rect.width * zoom * scale
            guard !p.missing, need > CGFloat(wanted(p, zoom: zoom, scale: scale)) * 1.1 else {
                p.detail?.removeFromSuperlayer(); p.detail = nil
                continue
            }
            let part = p.rect.intersection(vis)
            guard part.width > 1, part.height > 1 else { continue }
            let f = need / p.rect.width
            let crop = CGRect(x: (part.minX - p.rect.minX) * f, y: (part.minY - p.rect.minY) * f, width: part.width * f, height: part.height * f)
            let b = generation
            cache.region(file: p.file, index: p.index, fullWidth: Int(need.rounded()), crop: crop, ticket: detailTicket) { [weak self, weak p] img in
                guard let self, let p, let img, self.generation == b else { return }
                let l = p.detail ?? CALayer()
                l.actions = Self.quiet
                l.contentsGravity = .resize
                l.frame = CGRect(x: part.minX - p.rect.minX, y: part.minY - p.rect.minY, width: part.width, height: part.height)
                l.contents = img
                if p.detail == nil { p.layer.addSublayer(l); p.detail = l }
            }
        }
    }
}

/// What one page on screen shows besides the page itself: its PDF page number and pages panel, and the
/// title box. Each side of a split has its own.
@Observable
@MainActor
final class PageState {
    var pdfPages: [PDFPageRef] = []
    var pdfPage = 0
    var pdfStatus = ""
    var pdfReadyMs = 0
    var showPages = false

    /// The page title box while you type in it (placed over the title on the page).
    struct TitleEdit: Equatable {
        var frame: CGRect
        var fontSize: CGFloat
        var text: String
        var paper: Color
        var ink: Color
    }
    var titleEdit: TitleEdit?
    /// Ctrl+Shift while typing the title: how it runs (only shown so, not saved)
    var titleRTL: Bool?
    /// asks the open title box to close (you started writing on the page)
    var titleDoneRequest = 0

    @ObservationIgnored weak var host: PageCanvasHost?

    func goToPage(_ n: Int) { host?.goToPDFPage(n) }
    func finishTitle(_ text: String) { host?.finishTitleEdit(text) }
}
