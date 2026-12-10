#if canImport(CoreGraphics) && canImport(ImageIO)
import Foundation
import CoreGraphics
import ImageIO

// MARK: - reading a PDF

public enum PDFInfo {
    public struct Result: Equatable, Sendable {
        /// page sizes in points as the web app stores them: `[w, h]`, turned pages swapped, one decimal
        public var pages: [[Double]]
    }

    public enum Problem: Error, Equatable { case notAPDF, locked, empty }

    /// Page sizes of a PDF (crop box, rotation applied), like pdf.js at scale 1.
    public static func read(_ data: Data) throws -> Result {
        guard let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider) else { throw Problem.notAPDF }
        return try read(doc)
    }

    public static func read(url: URL) throws -> Result {
        guard let doc = CGPDFDocument(url as CFURL) else { throw Problem.notAPDF }
        return try read(doc)
    }

    static func read(_ doc: CGPDFDocument) throws -> Result {
        if doc.isEncrypted && !doc.isUnlocked && !doc.unlockWithPassword("") { throw Problem.locked }
        let n = doc.numberOfPages
        guard n > 0 else { throw Problem.empty }
        var pages: [[Double]] = []
        pages.reserveCapacity(n)
        for i in 1...n {
            guard let p = doc.page(at: i) else { pages.append([595, 842]); continue }
            let s = displaySize(p)
            pages.append([(Double(s.width) * 10).rounded() / 10, (Double(s.height) * 10).rounded() / 10])
        }
        return Result(pages: pages)
    }

    /// The page's size as shown: crop box, swapped when the page is turned a quarter.
    public static func displaySize(_ p: CGPDFPage) -> CGSize {
        let box = p.getBoxRect(.cropBox)
        let rot = ((Int(p.rotationAngle) % 360) + 360) % 360
        return rot == 90 || rot == 270 ? CGSize(width: box.height, height: box.width) : box.size
    }
}

// MARK: - drawing a page

public enum PDFRaster {
    /// The pixel width to draw a page at: steps of 256 px, never more than `maxPixels`.
    public static func width(forShownWidth pts: Double, zoom: Double, scale: Double, aspect: Double, maxPixels: Double = 9e6) -> Int {
        let cap = max(256, Int((sqrt(maxPixels / max(aspect, 0.05)) / 256).rounded(.down)) * 256)
        let want = Int((pts * zoom * scale / 256).rounded(.up)) * 256
        return min(cap, max(256, want))
    }

    /// Draws page `index` (0-based) `width` pixels wide on white. With `crop` (pixels, top-left origin, in the
    /// whole page at that width) only that part is drawn: used for sharp detail when zoomed in a lot.
    public static func render(_ doc: CGPDFDocument, index: Int, width: Int, crop: CGRect? = nil) -> CGImage? {
        guard let page = doc.page(at: index + 1) else { return nil }
        let shown = PDFInfo.displaySize(page)
        guard shown.width > 0, shown.height > 0, width > 0 else { return nil }
        let s = CGFloat(width) / shown.width
        let fullH = (shown.height * s).rounded()
        let area = crop.map { $0.integral.intersection(CGRect(x: 0, y: 0, width: CGFloat(width), height: fullH)) }
            ?? CGRect(x: 0, y: 0, width: CGFloat(width), height: fullH)
        guard area.width >= 1, area.height >= 1, area.width * area.height < 40e6 else { return nil }
        guard let ctx = CGContext(data: nil, width: Int(area.width), height: Int(area.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: area.width, height: area.height))
        ctx.interpolationQuality = .high
        ctx.setRenderingIntent(.defaultIntent)
        // move so the wanted part of the whole page lands in this context (CG counts y from the bottom)
        ctx.translateBy(x: -area.minX, y: -(fullH - area.maxY))
        draw(page, in: ctx, width: CGFloat(width))
        return ctx.makeImage()
    }

    /// Draw a page into a context whose y goes up, filling `(0, 0, width, height)` (vector, for printing too).
    public static func draw(_ page: CGPDFPage, in ctx: CGContext, width: CGFloat) {
        let box = page.getBoxRect(.cropBox)
        let shown = PDFInfo.displaySize(page)
        guard shown.width > 0, shown.height > 0 else { return }
        ctx.saveGState()
        ctx.scaleBy(x: width / shown.width, y: width / shown.width)
        let pw = shown.width, ph = shown.height
        switch ((Int(page.rotationAngle) % 360) + 360) % 360 {
        case 90: ctx.translateBy(x: 0, y: ph); ctx.rotate(by: -.pi / 2)
        case 180: ctx.translateBy(x: pw, y: ph); ctx.rotate(by: .pi)
        case 270: ctx.translateBy(x: pw, y: 0); ctx.rotate(by: .pi / 2)
        default: break
        }
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.clip(to: box)
        ctx.drawPDFPage(page)
        ctx.restoreGState()
    }
}

// MARK: - cache

/// Lets a screen drop its old requests when you scroll elsewhere (each page view has its own).
public final class PDFTicket: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    public init() {}
    public var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
    public func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
}

/// Rendered PDF pages, kept in memory and as JPEG files in Caches, so going back to a page or reopening a PDF
/// shows it at once. Drawing happens on a background queue, most wanted pages first; the main thread never waits.
public final class PDFPageCache: @unchecked Sendable {
    public enum Source: String, Sendable { case memory, disk, render }

    public struct Stats: Equatable, Sendable { public var memory = 0, disk = 0, render = 0, failed = 0 }

    private final class Box { let image: CGImage; init(_ i: CGImage) { image = i } }
    private struct Key: Hashable { let file: String; let index: Int; let width: Int }
    private struct Job {
        let key: Key
        var priority: Double
        let seq: Int
    }
    private typealias Waiter = (ticket: PDFTicket, call: (CGImage?, Source) -> Void)

    private let dir: URL
    private let fileURL: @Sendable (String) -> URL?
    private let memory = NSCache<NSString, Box>()
    private let lock = NSLock()
    private var widths: [String: Set<Int>] = [:]       // "file|index" → widths on disk
    private var indexed: Set<String> = []                // files whose cache folder was read
    private var memWidths: [String: Set<Int>] = [:]      // "file|index" → widths put in memory (may be evicted)
    private var jobs: [Job] = []
    private var waiting: [Key: [Waiter]] = [:]
    private var seq = 0
    private var writes = 0
    private var docs: [String: CGPDFDocument] = [:]      // only touched on `worker`
    private var docOrder: [String] = []
    private let worker = DispatchQueue(label: "shadow.pdf.render", qos: .userInitiated)
    private let reader = DispatchQueue(label: "shadow.pdf.read", qos: .userInitiated, attributes: .concurrent)
    private let writer = DispatchQueue(label: "shadow.pdf.write", qos: .utility)
    public let diskLimit: Int
    private var _stats = Stats()
    public var stats: Stats { lock.lock(); defer { lock.unlock() }; return _stats }
    /// where results are handed back (the main queue in the app)
    public var deliver: DispatchQueue = .main

    public init(directory: URL, memoryLimit: Int, diskLimit: Int = 1_200_000_000, fileURL: @escaping @Sendable (String) -> URL?) {
        dir = directory
        self.fileURL = fileURL
        self.diskLimit = diskLimit
        memory.totalCostLimit = memoryLimit
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private static func pageKey(_ file: String, _ index: Int) -> String { "\(file)|\(index)" }
    private static func memKey(_ k: Key) -> NSString { "\(k.file)|\(k.index)|\(k.width)" as NSString }
    private func url(_ k: Key) -> URL { dir.appendingPathComponent(k.file, isDirectory: true).appendingPathComponent("\(k.index)-\(k.width).jpg") }

    // MARK: asking

    /// The best copy already in memory, right now: the smallest one sharp enough, else the largest smaller one.
    public func cached(file: String, index: Int, width: Int) -> (image: CGImage, width: Int)? {
        lock.lock()
        let have = memWidths[Self.pageKey(file, index)] ?? []
        lock.unlock()
        let up = have.filter { Double($0) >= Double(width) * 0.96 }.sorted()
        let down = have.filter { Double($0) < Double(width) * 0.96 }.sorted(by: >)
        for w in up + down {
            if let b = memory.object(forKey: Self.memKey(Key(file: file, index: index, width: w))) {
                count(\.memory)
                return (b.image, w)
            }
        }
        return nil
    }

    /// Read the cache folder of a PDF ahead of time (in the background).
    public func prepare(file: String) {
        reader.async { [self] in index(file) }
    }

    /// Get a page at least `width` px wide. `done` runs on `deliver` with the image and where it came from.
    /// Lower `priority` goes first. A cancelled ticket drops the request if it has not started.
    public func request(file: String, index: Int, width: Int, priority: Double, ticket: PDFTicket,
                        done: @escaping (CGImage?, Int, Source) -> Void) {
        let key = Key(file: file, index: index, width: width)
        if let b = memory.object(forKey: Self.memKey(key)) {
            count(\.memory)
            deliver.async { done(b.image, width, .memory) }
            return
        }
        let waiter: Waiter = (ticket, { img, src in done(img, width, src) })
        lock.lock()
        // the same page is already on its way: wait for it (and let it go sooner if this is more urgent)
        if waiting[key] != nil {
            waiting[key]!.append(waiter)
            if let j = jobs.firstIndex(where: { $0.key == key }), priority < jobs[j].priority { jobs[j].priority = priority }
            lock.unlock()
            return
        }
        waiting[key] = [waiter]
        // a big-enough copy on disk is read straight away (fast), otherwise it waits its turn to be drawn
        let onDisk = indexed.contains(file) ? (widths[Self.pageKey(file, index)] ?? []).filter { $0 >= width }.min() : nil
        if onDisk == nil {
            seq += 1
            jobs.append(Job(key: key, priority: priority, seq: seq))
        }
        lock.unlock()
        if let w = onDisk {
            reader.async { [self] in
                if let img = load(Key(file: file, index: index, width: w)) {
                    remember(img, Key(file: file, index: index, width: w))
                    count(\.disk)
                    finish(key, img, .disk)
                } else {
                    lock.lock(); seq += 1; jobs.append(Job(key: key, priority: priority, seq: seq)); lock.unlock()
                    worker.async { [self] in runNext() }
                }
            }
        } else {
            worker.async { [self] in runNext() }
        }
    }

    /// Draw part of a page very sharply (not kept). For zoom levels beyond what a whole-page picture can hold.
    public func region(file: String, index: Int, fullWidth: Int, crop: CGRect, ticket: PDFTicket, done: @escaping (CGImage?) -> Void) {
        worker.async { [self] in
            guard !ticket.cancelled, let doc = document(file) else { deliver.async { done(nil) }; return }
            let img = PDFRaster.render(doc, index: index, width: fullWidth, crop: crop)
            deliver.async { done(ticket.cancelled ? nil : img) }
        }
    }

    // MARK: working

    private func runNext() {
        lock.lock()
        // drop requests nobody wants any more
        jobs.removeAll { j in
            let ws = waiting[j.key] ?? []
            let alive = ws.filter { !$0.ticket.cancelled }
            if alive.isEmpty { waiting[j.key] = nil; return true }
            if alive.count != ws.count { waiting[j.key] = alive }
            return false
        }
        guard let best = jobs.indices.min(by: { (jobs[$0].priority, jobs[$0].seq) < (jobs[$1].priority, jobs[$1].seq) }) else { lock.unlock(); return }
        let job = jobs.remove(at: best)
        lock.unlock()

        let k = job.key
        index(k.file)
        // maybe it reached the disk meanwhile (another screen asked for it)
        lock.lock()
        let onDisk = (widths[Self.pageKey(k.file, k.index)] ?? []).filter { $0 >= k.width }.min()
        lock.unlock()
        if let w = onDisk, let img = load(Key(file: k.file, index: k.index, width: w)) {
            remember(img, Key(file: k.file, index: k.index, width: w))
            count(\.disk)
            finish(k, img, .disk)
            return
        }
        guard let doc = document(k.file), let img = PDFRaster.render(doc, index: k.index, width: k.width) else {
            count(\.failed)
            finish(k, nil, .render)
            return
        }
        remember(img, k)
        count(\.render)
        finish(k, img, .render)
        save(img, k)
    }

    private func finish(_ k: Key, _ img: CGImage?, _ src: Source) {
        lock.lock()
        let calls = waiting.removeValue(forKey: k) ?? []
        lock.unlock()
        guard !calls.isEmpty else { return }
        deliver.async { for w in calls where !w.ticket.cancelled { w.call(img, src) } }
    }

    private func remember(_ img: CGImage, _ k: Key) {
        memory.setObject(Box(img), forKey: Self.memKey(k), cost: img.bytesPerRow * img.height)
        lock.lock()
        memWidths[Self.pageKey(k.file, k.index), default: []].insert(k.width)
        lock.unlock()
    }

    private func count(_ path: WritableKeyPath<Stats, Int>) {
        lock.lock(); _stats[keyPath: path] += 1; lock.unlock()
    }

    private func document(_ file: String) -> CGPDFDocument? {
        if let d = docs[file] { return d }
        guard let u = fileURL(file), let d = CGPDFDocument(u as CFURL) else { return nil }
        if d.isEncrypted && !d.isUnlocked { _ = d.unlockWithPassword("") }
        docs[file] = d
        docOrder.append(file)
        while docOrder.count > 4 { docs[docOrder.removeFirst()] = nil }
        return d
    }

    private func index(_ file: String) {
        lock.lock()
        if indexed.contains(file) { lock.unlock(); return }
        lock.unlock()
        var found: [String: Set<Int>] = [:]
        let folder = dir.appendingPathComponent(file, isDirectory: true)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".jpg") {
            let parts = name.dropLast(4).split(separator: "-")
            if parts.count == 2, let i = Int(parts[0]), let w = Int(parts[1]) { found[Self.pageKey(file, i), default: []].insert(w) }
        }
        lock.lock()
        if !indexed.contains(file) {
            for (k, v) in found { widths[k, default: []].formUnion(v) }
            indexed.insert(file)
        }
        lock.unlock()
    }

    private func load(_ k: Key) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url(k) as CFURL, nil) else { return nil }
        // decoded here, in the background, so showing it costs nothing
        let opts = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        let img = CGImageSourceCreateImageAtIndex(src, 0, opts)
        if img != nil {
            // keep recently used copies from being pruned first
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url(k).path)
        }
        return img
    }

    private func save(_ img: CGImage, _ k: Key) {
        writer.async { [self] in
            let folder = dir.appendingPathComponent(k.file, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let tmp = folder.appendingPathComponent(UUID().uuidString + ".tmp")
            guard let dest = CGImageDestinationCreateWithURL(tmp as CFURL, "public.jpeg" as CFString, 1, nil) else { return }
            CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { try? FileManager.default.removeItem(at: tmp); return }
            try? FileManager.default.removeItem(at: url(k))
            do { try FileManager.default.moveItem(at: tmp, to: url(k)) } catch { try? FileManager.default.removeItem(at: tmp); return }
            lock.lock()
            widths[Self.pageKey(k.file, k.index), default: []].insert(k.width)
            writes += 1
            let prune = writes % 40 == 0
            lock.unlock()
            if prune { pruneDisk() }
        }
    }

    /// Keeps the cache folder under its size limit, oldest pictures first.
    public func pruneDisk() {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        var files: [(URL, Int, Date)] = []
        var total = 0
        for case let u as URL in e where u.pathExtension == "jpg" {
            let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = v?.fileSize ?? 0
            total += size
            files.append((u, size, v?.contentModificationDate ?? .distantPast))
        }
        guard total > diskLimit else { return }
        files.sort { $0.2 < $1.2 }
        let target = diskLimit * 3 / 4
        for f in files where total > target {
            try? fm.removeItem(at: f.0)
            total -= f.1
            let file = f.0.deletingLastPathComponent().lastPathComponent
            let parts = f.0.deletingPathExtension().lastPathComponent.split(separator: "-")
            if parts.count == 2, let i = Int(parts[0]), let w = Int(parts[1]) {
                lock.lock(); widths[Self.pageKey(file, i)]?.remove(w); lock.unlock()
            }
        }
    }

    /// Forget a PDF's pictures (it was replaced or removed).
    public func forget(file: String) {
        lock.lock()
        widths = widths.filter { !$0.key.hasPrefix(file + "|") }
        memWidths = memWidths.filter { !$0.key.hasPrefix(file + "|") }
        indexed.remove(file)
        lock.unlock()
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(file, isDirectory: true))
    }

    /// Wait for all drawing and writing to finish (tests).
    public func settle() {
        for _ in 0..<3 { worker.sync {}; reader.sync(flags: .barrier) {}; writer.sync {} }
    }
}
#endif
