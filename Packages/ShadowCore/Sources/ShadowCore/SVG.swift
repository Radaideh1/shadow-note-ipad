#if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO)
import Foundation
import CoreGraphics
import CoreText
import ImageIO

/// Draws the SVG pictures the web app makes for templates (and "My templates"): rect, circle, ellipse, line,
/// polyline, polygon, path (all commands, arcs included), text, image and groups with transforms and opacity.
/// Vector all the way, so templates stay sharp at any zoom and in exported PDFs.
public final class SVGImage {
    final class Node {
        let name: String
        let attrs: [String: String]
        var children: [Node] = []
        var text = ""
        init(name: String, attrs: [String: String]) { self.name = name; self.attrs = attrs }
    }

    /// size in points (the svg's width and height)
    public let width: CGFloat
    public let height: CGFloat
    let viewBox: CGRect
    let root: Node
    /// Light pages: colours are turned like the web app's `invert(1) hue-rotate(180deg)` — dark lines on a light page,
    /// the colours keep their hue.
    public var invert = false

    public init?(data: Data) {
        let b = TreeBuilder()
        let parser = XMLParser(data: data)
        parser.delegate = b
        parser.shouldProcessNamespaces = false
        guard parser.parse(), let r = b.root, r.name == "svg" else { return nil }
        root = r
        let vb = (r.attrs["viewBox"] ?? "").split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
        let w = SVGImage.length(r.attrs["width"]) ?? (vb.count == 4 ? vb[2] : 100)
        let h = SVGImage.length(r.attrs["height"]) ?? (vb.count == 4 ? vb[3] : 100)
        width = CGFloat(w); height = CGFloat(h)
        viewBox = vb.count == 4 ? CGRect(x: vb[0], y: vb[1], width: vb[2], height: vb[3]) : CGRect(x: 0, y: 0, width: w, height: h)
    }

    public convenience init?(string: String) { self.init(data: Data(string.utf8)) }

    /// `data:image/svg+xml;base64,…` (or `;utf8,` / plain) as the web app stores templates.
    public convenience init?(dataURL: String) {
        guard let comma = dataURL.firstIndex(of: ",") else { return nil }
        let head = dataURL[..<comma], body = String(dataURL[dataURL.index(after: comma)...])
        if head.contains(";base64") {
            guard let d = Data(base64Encoded: body, options: .ignoreUnknownCharacters) else { return nil }
            self.init(data: d)
        } else {
            self.init(string: body.removingPercentEncoding ?? body)
        }
    }

    public static func isSVGDataURL(_ s: String) -> Bool { s.hasPrefix("data:image/svg+xml") }

    public static func dataURL(svg: String) -> String { "data:image/svg+xml;base64," + Data(svg.utf8).base64EncodedString() }

    // MARK: drawing

    /// Draw into a context whose y goes down (UIKit-style), filling (0, 0, size).
    public func draw(in ctx: CGContext, size: CGSize) {
        guard viewBox.width > 0, viewBox.height > 0 else { return }
        ctx.saveGState()
        ctx.scaleBy(x: size.width / viewBox.width, y: size.height / viewBox.height)
        ctx.translateBy(x: -viewBox.minX, y: -viewBox.minY)
        var style = Style()
        style.apply(root.attrs)
        for c in root.children { draw(c, ctx, style) }
        ctx.restoreGState()
    }

    /// one drawing at a time (`invert` is set for each one)
    private let drawLock = NSLock()

    /// `image(scale:)` with the colours turned or not. Safe from any thread: the app draws templates in the
    /// background while the same template may be drawn elsewhere.
    public func image(scale: CGFloat, invert inv: Bool) -> CGImage? {
        drawLock.lock(); defer { drawLock.unlock() }
        invert = inv
        return image(scale: scale)
    }

    /// `draw(in:size:)` with the colours turned or not, safe from any thread.
    public func draw(in ctx: CGContext, size: CGSize, invert inv: Bool) {
        drawLock.lock(); defer { drawLock.unlock() }
        invert = inv
        draw(in: ctx, size: size)
    }

    /// A bitmap of the picture, `scale` pixels per point, transparent around it.
    public func image(scale: CGFloat) -> CGImage? {
        let w = max(1, Int((width * scale).rounded(.up))), h = max(1, Int((height * scale).rounded(.up)))
        guard w * h < 40_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        draw(in: ctx, size: CGSize(width: CGFloat(w), height: CGFloat(h)))
        return ctx.makeImage()
    }

    struct Style {
        var fill: CGColor? = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        var stroke: CGColor?
        var strokeWidth: CGFloat = 1
        var cap: CGLineCap = .butt
        var join: CGLineJoin = .miter
        var dash: [CGFloat] = []
        var fontSize: CGFloat = 16
        var anchor = "start"
        var weight = 400
        var rtl = false
        var fillOpacity: CGFloat = 1
        var strokeOpacity: CGFloat = 1

        mutating func apply(_ a: [String: String]) {
            if let v = a["fill"] { fill = SVGImage.color(v) }
            if let v = a["stroke"] { stroke = SVGImage.color(v) }
            if let v = a["stroke-width"], let n = SVGImage.length(v) { strokeWidth = CGFloat(n) }
            if let v = a["stroke-linecap"] { cap = v == "round" ? .round : v == "square" ? .square : .butt }
            if let v = a["stroke-linejoin"] { join = v == "round" ? .round : v == "bevel" ? .bevel : .miter }
            if let v = a["stroke-dasharray"] {
                dash = v == "none" ? [] : v.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0).map { CGFloat($0) } }
            }
            if let v = a["font-size"], let n = SVGImage.length(v) { fontSize = CGFloat(n) }
            if let v = a["text-anchor"] { anchor = v }
            if let v = a["font-weight"] { weight = v == "bold" ? 700 : v == "normal" ? 400 : Int(v) ?? 400 }
            if let v = a["direction"] { rtl = v == "rtl" }
            if let v = a["fill-opacity"], let n = Double(v) { fillOpacity = CGFloat(n) }
            if let v = a["stroke-opacity"], let n = Double(v) { strokeOpacity = CGFloat(n) }
        }
    }

    private func draw(_ n: Node, _ ctx: CGContext, _ parent: Style) {
        var st = parent
        st.apply(n.attrs)
        let opacity = n.attrs["opacity"].flatMap(Double.init).map { CGFloat($0) } ?? 1
        guard opacity > 0 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if let t = n.attrs["transform"] { ctx.concatenate(SVGImage.transform(t)) }
        let group = n.name == "g" || n.name == "svg"
        if opacity < 1 {
            ctx.setAlpha(opacity)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        defer { if opacity < 1 { ctx.endTransparencyLayer() } }
        func num(_ k: String) -> CGFloat { CGFloat(SVGImage.length(n.attrs[k]) ?? 0) }

        switch n.name {
        case _ where group:
            for c in n.children { draw(c, ctx, st) }
        case "rect":
            let r = CGRect(x: num("x"), y: num("y"), width: num("width"), height: num("height"))
            guard r.width > 0, r.height > 0 else { return }
            var rx = n.attrs["rx"] != nil ? num("rx") : num("ry"), ry = n.attrs["ry"] != nil ? num("ry") : rx
            rx = min(rx, r.width / 2); ry = min(ry, r.height / 2)
            paint(rx > 0 || ry > 0 ? CGPath(roundedRect: r, cornerWidth: rx, cornerHeight: ry, transform: nil) : CGPath(rect: r, transform: nil), ctx, st)
        case "circle":
            let r = num("r")
            guard r > 0 else { return }
            paint(CGPath(ellipseIn: CGRect(x: num("cx") - r, y: num("cy") - r, width: 2 * r, height: 2 * r), transform: nil), ctx, st)
        case "ellipse":
            let rx = num("rx"), ry = num("ry")
            guard rx > 0, ry > 0 else { return }
            paint(CGPath(ellipseIn: CGRect(x: num("cx") - rx, y: num("cy") - ry, width: 2 * rx, height: 2 * ry), transform: nil), ctx, st)
        case "line":
            let p = CGMutablePath()
            p.move(to: CGPoint(x: num("x1"), y: num("y1")))
            p.addLine(to: CGPoint(x: num("x2"), y: num("y2")))
            var s = st; s.fill = nil
            paint(p, ctx, s)
        case "polyline", "polygon":
            let v = SVGImage.numbers(n.attrs["points"] ?? "")
            guard v.count >= 4 else { return }
            let p = CGMutablePath()
            p.move(to: CGPoint(x: v[0], y: v[1]))
            var i = 2
            while i + 1 < v.count { p.addLine(to: CGPoint(x: v[i], y: v[i + 1])); i += 2 }
            if n.name == "polygon" { p.closeSubpath() }
            paint(p, ctx, st)
        case "path":
            paint(SVGImage.path(n.attrs["d"] ?? ""), ctx, st)
        case "text":
            drawText(n, ctx, st)
        case "image":
            drawImage(n, ctx)
        default:
            break
        }
    }

    /// The web app's inverted colour (invert, then turn the hue half way round), for light pages.
    public static func inverted(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let r = 1 - r, g = 1 - g, b = 1 - b
        func c(_ v: Double) -> Double { min(1, max(0, v)) }
        return (c(-0.574 * r + 1.43 * g + 0.144 * b), c(0.426 * r + 0.43 * g + 0.144 * b), c(0.426 * r + 1.43 * g - 0.856 * b))
    }

    private func ink(_ c: CGColor, _ opacity: CGFloat) -> CGColor {
        var out = c
        if invert, let comps = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components, comps.count >= 3 {
            let v = Self.inverted(Double(comps[0]), Double(comps[1]), Double(comps[2]))
            out = CGColor(red: v.0, green: v.1, blue: v.2, alpha: comps.count > 3 ? comps[3] : 1)
        }
        return opacity < 1 ? out.copy(alpha: out.alpha * opacity) ?? out : out
    }

    private func paint(_ path: CGPath, _ ctx: CGContext, _ st: Style) {
        if let f = st.fill {
            ctx.addPath(path)
            ctx.setFillColor(ink(f, st.fillOpacity))
            ctx.fillPath()
        }
        if let s = st.stroke, st.strokeWidth > 0 {
            ctx.addPath(path)
            ctx.setStrokeColor(ink(s, st.strokeOpacity))
            ctx.setLineWidth(st.strokeWidth)
            ctx.setLineCap(st.cap)
            ctx.setLineJoin(st.join)
            ctx.setLineDash(phase: 0, lengths: st.dash.contains { $0 > 0 } ? st.dash : [])
            ctx.strokePath()
        }
    }

    private func drawText(_ n: Node, _ ctx: CGContext, _ st: Style) {
        let text = (n.text + n.children.map(\.text).joined()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let fill = st.fill else { return }
        let name = st.weight >= 650 ? "HelveticaNeue-Bold" : st.weight >= 500 ? "HelveticaNeue-Medium" : "HelveticaNeue"
        let font = CTFontCreateWithName(name as CFString, st.fontSize, nil)
        let attrs: [String: Any] = [kCTFontAttributeName as String: font, kCTForegroundColorAttributeName as String: ink(fill, st.fillOpacity)]
        guard let s = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary) else { return }
        let line = CTLineCreateWithAttributedString(s)
        let w = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        var x = CGFloat(SVGImage.length(n.attrs["x"]) ?? 0)
        let y = CGFloat(SVGImage.length(n.attrs["y"]) ?? 0)
        switch st.anchor {
        case "middle": x -= w / 2
        case "end": if !st.rtl { x -= w }
        default: if st.rtl { x -= w }
        }
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private func drawImage(_ n: Node, _ ctx: CGContext) {
        // a template inside a template ("My templates" made around a placed one): drawn as lines too
        if let href = n.attrs["href"] ?? n.attrs["xlink:href"], SVGImage.isSVGDataURL(href), let inner = SVGImage(dataURL: href) {
            let r = CGRect(x: CGFloat(SVGImage.length(n.attrs["x"]) ?? 0), y: CGFloat(SVGImage.length(n.attrs["y"]) ?? 0),
                           width: CGFloat(SVGImage.length(n.attrs["width"]) ?? Double(inner.width)),
                           height: CGFloat(SVGImage.length(n.attrs["height"]) ?? Double(inner.height)))
            inner.invert = invert
            ctx.saveGState()
            ctx.translateBy(x: r.minX, y: r.minY)
            inner.draw(in: ctx, size: r.size)
            ctx.restoreGState()
            return
        }
        guard let href = n.attrs["href"] ?? n.attrs["xlink:href"], let comma = href.firstIndex(of: ","), href.hasPrefix("data:"),
              let data = Data(base64Encoded: String(href[href.index(after: comma)...]), options: .ignoreUnknownCharacters),
              let src = CGImageSourceCreateWithData(data as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        let r = CGRect(x: CGFloat(SVGImage.length(n.attrs["x"]) ?? 0), y: CGFloat(SVGImage.length(n.attrs["y"]) ?? 0),
                       width: CGFloat(SVGImage.length(n.attrs["width"]) ?? Double(img.width)),
                       height: CGFloat(SVGImage.length(n.attrs["height"]) ?? Double(img.height)))
        ctx.saveGState()
        // images are drawn upright in a y-up space: flip locally
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(img, in: CGRect(origin: .zero, size: r.size))
        ctx.restoreGState()
    }

    // MARK: parsing helpers

    static func length(_ s: String?) -> Double? {
        guard var t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        if t.hasSuffix("px") { t.removeLast(2) }
        return Double(t)
    }

    private static let named: [String: (Double, Double, Double)] = [
        "black": (0, 0, 0), "white": (1, 1, 1), "red": (1, 0, 0), "green": (0, 0.5, 0), "blue": (0, 0, 1),
        "gray": (0.5, 0.5, 0.5), "grey": (0.5, 0.5, 0.5), "yellow": (1, 1, 0), "orange": (1, 0.65, 0),
    ]

    static func color(_ raw: String) -> CGColor? {
        let s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if s == "none" || s == "transparent" || s.isEmpty { return nil }
        if s.hasPrefix("#") {
            var hex = String(s.dropFirst())
            if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
            guard hex.count == 6 || hex.count == 8, let v = UInt64(hex, radix: 16) else { return nil }
            let has = hex.count == 8
            let r = Double((v >> (has ? 24 : 16)) & 0xff) / 255, g = Double((v >> (has ? 16 : 8)) & 0xff) / 255
            let b = Double((v >> (has ? 8 : 0)) & 0xff) / 255, a = has ? Double(v & 0xff) / 255 : 1
            return CGColor(red: r, green: g, blue: b, alpha: a)
        }
        if s.hasPrefix("rgb") {
            let nums = s.drop(while: { $0 != "(" }).dropFirst().prefix(while: { $0 != ")" })
                .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard nums.count >= 3 else { return nil }
            func ch(_ t: String) -> Double { t.hasSuffix("%") ? (Double(t.dropLast()) ?? 0) / 100 : (Double(t) ?? 0) / 255 }
            let a = nums.count > 3 ? Double(nums[3]) ?? 1 : 1
            return CGColor(red: ch(nums[0]), green: ch(nums[1]), blue: ch(nums[2]), alpha: a)
        }
        if let n = named[s] { return CGColor(red: n.0, green: n.1, blue: n.2, alpha: 1) }
        if s == "currentcolor" { return CGColor(red: 0, green: 0, blue: 0, alpha: 1) }
        return nil
    }

    static func numbers(_ s: String) -> [CGFloat] {
        var out: [CGFloat] = []
        var sc = Scanner(s)
        while let v = sc.number() { out.append(v) }
        return out
    }

    static func transform(_ s: String) -> CGAffineTransform {
        var t = CGAffineTransform.identity
        var rest = Substring(s)
        while let open = rest.firstIndex(of: "("), let close = rest[open...].firstIndex(of: ")") {
            let name = rest[..<open].trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
            let v = numbers(String(rest[rest.index(after: open)..<close]))
            switch name {
            case "translate": t = t.translatedBy(x: v.first ?? 0, y: v.count > 1 ? v[1] : 0)
            case "scale": t = t.scaledBy(x: v.first ?? 1, y: v.count > 1 ? v[1] : (v.first ?? 1))
            case "rotate":
                let a = (v.first ?? 0) * .pi / 180
                if v.count >= 3 { t = t.translatedBy(x: v[1], y: v[2]).rotated(by: a).translatedBy(x: -v[1], y: -v[2]) } else { t = t.rotated(by: a) }
            case "matrix" where v.count == 6:
                t = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(t)
            default: break
            }
            rest = rest[rest.index(after: close)...]
        }
        return t
    }

    /// An SVG path's `d`, all commands (absolute and relative), arcs included.
    static func path(_ d: String) -> CGPath {
        let p = CGMutablePath()
        var sc = Scanner(d)
        var cur = CGPoint.zero, start = CGPoint.zero
        var lastC: CGPoint?, lastQ: CGPoint?
        var cmd: UInt8 = 0
        while true {
            if let c = sc.command() { cmd = c } else if cmd == 0 || sc.atEnd { break }
            let rel = cmd >= 97
            func pt() -> CGPoint? {
                guard let x = sc.number(), let y = sc.number() else { return nil }
                return rel ? CGPoint(x: cur.x + x, y: cur.y + y) : CGPoint(x: x, y: y)
            }
            switch cmd | 0x20 {
            case UInt8(ascii: "m"):
                guard let q = pt() else { return p }
                p.move(to: q); cur = q; start = q
                cmd = rel ? UInt8(ascii: "l") : UInt8(ascii: "L")
                lastC = nil; lastQ = nil
            case UInt8(ascii: "l"):
                guard let q = pt() else { return p }
                if p.isEmpty { p.move(to: cur) }
                p.addLine(to: q); cur = q; lastC = nil; lastQ = nil
            case UInt8(ascii: "h"):
                guard let x = sc.number() else { return p }
                if p.isEmpty { p.move(to: cur) }
                cur = CGPoint(x: rel ? cur.x + x : x, y: cur.y); p.addLine(to: cur); lastC = nil; lastQ = nil
            case UInt8(ascii: "v"):
                guard let y = sc.number() else { return p }
                if p.isEmpty { p.move(to: cur) }
                cur = CGPoint(x: cur.x, y: rel ? cur.y + y : y); p.addLine(to: cur); lastC = nil; lastQ = nil
            case UInt8(ascii: "c"):
                guard let c1 = pt(), let c2 = pt(), let q = pt() else { return p }
                if p.isEmpty { p.move(to: cur) }
                p.addCurve(to: q, control1: c1, control2: c2); cur = q; lastC = c2; lastQ = nil
            case UInt8(ascii: "s"):
                guard let c2 = pt(), let q = pt() else { return p }
                if p.isEmpty { p.move(to: cur) }
                let c1 = lastC.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                p.addCurve(to: q, control1: c1, control2: c2); cur = q; lastC = c2; lastQ = nil
            case UInt8(ascii: "q"):
                guard let c = pt(), let q = pt() else { return p }
                if p.isEmpty { p.move(to: cur) }
                p.addQuadCurve(to: q, control: c); cur = q; lastQ = c; lastC = nil
            case UInt8(ascii: "t"):
                guard let q = pt() else { return p }
                if p.isEmpty { p.move(to: cur) }
                let c = lastQ.map { CGPoint(x: 2 * cur.x - $0.x, y: 2 * cur.y - $0.y) } ?? cur
                p.addQuadCurve(to: q, control: c); cur = q; lastQ = c; lastC = nil
            case UInt8(ascii: "a"):
                guard let rx = sc.number(), let ry = sc.number(), let rot = sc.number(),
                      let large = sc.flag(), let sweep = sc.flag(), let q = pt() else { return p }
                if p.isEmpty { p.move(to: cur) }
                arc(p, from: cur, to: q, rx: abs(rx), ry: abs(ry), angle: rot, large: large, sweep: sweep)
                cur = q; lastC = nil; lastQ = nil
            case UInt8(ascii: "z"):
                p.closeSubpath(); cur = start; lastC = nil; lastQ = nil
                cmd = 0
                if sc.peekCommand() == nil && !sc.atEnd {
                    // numbers after Z continue as a line from the start (rare)
                    cmd = rel ? UInt8(ascii: "l") : UInt8(ascii: "L")
                }
            default:
                return p
            }
        }
        return p
    }

    /// The SVG elliptical arc as part of a CGPath (endpoint to centre form, SVG 1.1 appendix F.6).
    static func arc(_ p: CGMutablePath, from a: CGPoint, to b: CGPoint, rx rx0: CGFloat, ry ry0: CGFloat,
                    angle: CGFloat, large: Bool, sweep: Bool) {
        guard a != b else { return }
        guard rx0 > 0, ry0 > 0 else { p.addLine(to: b); return }
        var rx = rx0, ry = ry0
        let phi = angle * .pi / 180, cp = cos(phi), sp = sin(phi)
        let dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2
        let x1 = cp * dx + sp * dy, y1 = -sp * dx + cp * dy
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 { rx *= sqrt(lambda); ry *= sqrt(lambda) }
        let num = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let den = rx * rx * y1 * y1 + ry * ry * x1 * x1
        let coef = (large == sweep ? -1 : 1) * sqrt(max(0, num / max(den, 1e-12)))
        let cx1 = coef * rx * y1 / ry, cy1 = -coef * ry * x1 / rx
        let cx = cp * cx1 - sp * cy1 + (a.x + b.x) / 2, cy = sp * cx1 + cp * cy1 + (a.y + b.y) / 2
        func ang(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat { atan2(ux * vy - uy * vx, ux * vx + uy * vy) }
        let ux = (x1 - cx1) / rx, uy = (y1 - cy1) / ry, vx = (-x1 - cx1) / rx, vy = (-y1 - cy1) / ry
        let t1 = ang(1, 0, ux, uy)
        var dt = ang(ux, uy, vx, vy)
        if !sweep && dt > 0 { dt -= 2 * .pi } else if sweep && dt < 0 { dt += 2 * .pi }
        let t = CGAffineTransform(translationX: cx, y: cy).rotated(by: phi).scaledBy(x: rx, y: ry)
        p.addRelativeArc(center: .zero, radius: 1, startAngle: t1, delta: dt, transform: t)
    }

    /// Reads numbers, flags and commands out of path data and point lists.
    struct Scanner {
        let b: [UInt8]
        var i = 0
        init(_ s: String) { b = Array(s.utf8) }
        var atEnd: Bool { mutating get { skip(); return i >= b.count } }
        mutating func skip() { while i < b.count, b[i] == 32 || b[i] == 44 || b[i] == 9 || b[i] == 10 || b[i] == 13 { i += 1 } }
        mutating func peekCommand() -> UInt8? {
            skip()
            guard i < b.count else { return nil }
            let c = b[i]
            return (c >= 65 && c <= 90 || c >= 97 && c <= 122) && c != 101 && c != 69 ? c : nil
        }
        mutating func command() -> UInt8? {
            guard let c = peekCommand() else { return nil }
            i += 1
            return c
        }
        mutating func flag() -> Bool? {
            skip()
            guard i < b.count, b[i] == 48 || b[i] == 49 else { return nil }
            defer { i += 1 }
            return b[i] == 49
        }
        mutating func number() -> CGFloat? {
            skip()
            let s = i
            if i < b.count, b[i] == 43 || b[i] == 45 { i += 1 }
            var digits = false, dot = false
            while i < b.count {
                let c = b[i]
                if c >= 48 && c <= 57 { digits = true; i += 1 }
                else if c == 46 && !dot { dot = true; i += 1 }
                else { break }
            }
            if digits, i < b.count, b[i] == 101 || b[i] == 69 {
                var j = i + 1
                if j < b.count, b[j] == 43 || b[j] == 45 { j += 1 }
                if j < b.count, b[j] >= 48 && b[j] <= 57 {
                    i = j
                    while i < b.count, b[i] >= 48 && b[i] <= 57 { i += 1 }
                }
            }
            guard digits, let str = String(bytes: b[s..<i], encoding: .ascii), let v = Double(str) else { i = s; return nil }
            return CGFloat(v)
        }
    }

    /// Builds the element tree while XMLParser reads.
    final class TreeBuilder: NSObject, XMLParserDelegate {
        var root: Node?
        private var stack: [Node] = []
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            let n = Node(name: name, attrs: attributes)
            if let top = stack.last { top.children.append(n) } else { root = n }
            stack.append(n)
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { _ = stack.popLast() }
        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if let top = stack.last, top.name == "text" || top.name == "tspan" { top.text += string }
        }
    }
}
#endif
