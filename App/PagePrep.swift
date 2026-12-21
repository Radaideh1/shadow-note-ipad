import UIKit
import PencilKit
import ShadowCore

// Work that used to happen on the main thread when a page was opened, a picture was moved or the page was
// zoomed, done ahead in the background instead. Everything here works on values and is safe on any thread.

/// A highlighter stroke as the highlight layer draws it.
struct HighlightPath {
    let path: CGPath
    let color: UIColor
    let width: CGFloat
    /// the part left after the point eraser (nil = all of it)
    let mask: CGPath?
}

/// The highlighters of a drawing: a cheap fingerprint (to tell whether they changed) and their shapes.
enum HighlightScan {
    static func markers(_ strokes: [PKStroke]) -> [PKStroke] { strokes.filter { $0.ink.inkType == .marker } }

    /// count, places, cut by the eraser: a small number instead of a long comparison
    static func signature(_ marks: [PKStroke]) -> Int {
        var h = Hasher()
        h.combine(marks.count)
        for m in marks {
            let b = m.renderBounds
            h.combine(b.minX); h.combine(b.minY); h.combine(b.width); h.combine(b.height); h.combine(m.mask == nil)
        }
        return h.finalize()
    }

    static func paths(_ marks: [PKStroke]) -> [HighlightPath] {
        marks.map { s in
            let path = CGMutablePath()
            var first = true
            for p in s.path {
                let l = p.location.applying(s.transform)
                if first { path.move(to: l); first = false } else { path.addLine(to: l) }
            }
            if s.path.count == 1, let p = s.path.first { path.addLine(to: p.location.applying(s.transform)) }
            var t = s.transform
            let mask = s.mask.flatMap { $0.cgPath.copy(using: &t) }
            return HighlightPath(path: path, color: s.ink.color, width: s.path.first?.size.width ?? 18, mask: mask)
        }
    }
}

/// A page made ready to show: its ink as a PencilKit drawing, its highlighters, its pictures decoded and its
/// templates read — so opening even a busy page leaves the main thread little to do.
struct PreparedPage {
    let loaded: InkConvert.Loaded
    let strokeCount: Int
    let highlightSignature: Int
    let highlights: [HighlightPath]

    init(_ d: Doc, auto: UIColor) {
        loaded = InkConvert.drawing(from: d.strokes, auto: auto)
        let strokes = loaded.drawing.strokes
        strokeCount = strokes.count
        let marks = HighlightScan.markers(strokes)
        highlightSignature = HighlightScan.signature(marks)
        highlights = HighlightScan.paths(marks)
        PictureCache.warm(d)
    }
}

/// A short key for a long `data:` address (a picture can be megabytes of text): its length and a fingerprint
/// of all of it (two templates that differ in one colour get different keys). Kept in memory only.
func sourceKey(_ src: String) -> String {
    var s = src
    let h = s.withUTF8 { buf -> Int in
        var hasher = Hasher()
        hasher.combine(bytes: UnsafeRawBufferPointer(buf))
        return hasher.finalize()
    }
    return "\(s.utf8.count)|\(h)"
}

private func shortKey(_ src: String) -> NSString { sourceKey(src) as NSString }

/// Pictures decoded once and kept ready to draw. Decoding a photo on the main thread took a moment every time
/// a page was opened or any picture on it was moved.
enum PictureCache {
    private static let images: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 160 * 1024 * 1024
        return c
    }()

    /// The picture of a `data:` address: from memory, or decoded now.
    static func image(_ src: String) -> UIImage? {
        let key = shortKey(src)
        if let i = images.object(forKey: key) { return i }
        guard let data = dataURL(src), let raw = UIImage(data: data) else { return nil }
        // decoded here, so drawing it costs nothing later
        let img = raw.preparingForDisplay() ?? raw
        let px = img.size.width * img.scale * img.size.height * img.scale
        images.setObject(img, forKey: key, cost: Int(px * 4))
        return img
    }

    static func dataURL(_ src: String) -> Data? {
        guard let comma = src.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(src[src.index(after: comma)...]), options: .ignoreUnknownCharacters)
    }

    /// Decode a page's pictures and read its templates ahead (while the page is read in the background).
    static func warm(_ d: Doc) {
        for o in d.images {
            guard let src = o["src"]?.string else { continue }
            if SVGImage.isSVGDataURL(src) { _ = TemplateCache.parse(src) } else { _ = image(src) }
        }
    }
}

/// Templates read once (the same template is often on many pages).
enum TemplateCache {
    private static let parsed = NSCache<NSString, SVGImage>()

    static func parse(_ src: String) -> SVGImage? {
        let key = shortKey(src)
        if let s = parsed.object(forKey: key) { return s }
        guard let s = SVGImage(dataURL: src) else { return nil }
        parsed.setObject(s, forKey: key)
        return s
    }
}

/// Templates are drawn here, in the background, one at a time; drawn pictures are kept, so building the
/// pictures again (after moving one) or reopening a page does not draw them again.
enum TemplateDrawing {
    static let queue = DispatchQueue(label: "shadow-note.templates", qos: .userInitiated)

    private final class Drawn {
        let image: CGImage
        init(_ i: CGImage) { image = i }
    }
    private static let drawn: NSCache<NSString, Drawn> = {
        let c = NSCache<NSString, Drawn>()
        c.totalCostLimit = 128 * 1024 * 1024
        return c
    }()

    static func cached(_ key: String) -> CGImage? { drawn.object(forKey: key as NSString)?.image }

    static func keep(_ img: CGImage, _ key: String) {
        drawn.setObject(Drawn(img), forKey: key as NSString, cost: img.bytesPerRow * img.height)
    }
}

/// The newest thing asked for, readable from any thread (a drawing that is no longer wanted is skipped).
final class Latest: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""
    func set(_ v: String) { lock.lock(); value = v; lock.unlock() }
    func get() -> String { lock.lock(); defer { lock.unlock() }; return value }
}

/// For the tests (`-uitest` only): the longest time each of the app's heavy steps took, in ms, and how many
/// times some things happened. The UI tests print it next to the freeze numbers, so a slow step shows by name.
enum Perf {
    static let on = ProcessInfo.processInfo.arguments.contains("-uitest")
    private static let lock = NSLock()
    private static var longest: [String: Int] = [:]
    private static var counts: [String: Int] = [:]

    @discardableResult
    static func measure<T>(_ name: String, _ body: () throws -> T) rethrows -> T {
        guard on else { return try body() }
        let start = CACurrentMediaTime()
        defer { note(name, ms: (CACurrentMediaTime() - start) * 1000) }
        return try body()
    }

    static func note(_ name: String, ms: Double) {
        guard on else { return }
        lock.lock()
        longest[name] = max(longest[name] ?? 0, Int(ms.rounded()))
        lock.unlock()
    }

    static func count(_ name: String) {
        guard on else { return }
        lock.lock(); counts[name, default: 0] += 1; lock.unlock()
    }

    static func reset() {
        lock.lock(); longest.removeAll(); counts.removeAll(); lock.unlock()
    }

    /// "save 12 · show 140 · updates ×3"
    static var summary: String {
        lock.lock(); defer { lock.unlock() }
        let a = longest.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
        let b = counts.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }
        let all = a + b
        return all.isEmpty ? "nothing" : all.joined(separator: " · ")
    }
}
