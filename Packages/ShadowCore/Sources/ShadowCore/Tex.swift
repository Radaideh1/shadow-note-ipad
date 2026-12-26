#if canImport(CoreGraphics) && canImport(CoreText)
import Foundation
import CoreGraphics
import CoreText

/// Formulas: LaTeX maths (what ChatGPT and other assistants write) laid out as shapes that stay sharp at any size.
/// The same way the PC version does it (its src/canvas/tex.cpp), so a formula looks alike on both.
public enum Tex {
    public struct Formula {
        /// its shapes; the baseline is y = 0, y grows downwards
        public let paths: [CGPath]
        public let width: CGFloat, ascent: CGFloat, descent: CGFloat
        public var height: CGFloat { ascent + descent }

        /// Draws it with its baseline starting at `at` (y down).
        public func draw(in ctx: CGContext, at: CGPoint, scale: CGFloat = 1, color: CGColor) {
            ctx.saveGState()
            ctx.translateBy(x: at.x, y: at.y)
            ctx.scaleBy(x: scale, y: scale)
            ctx.setFillColor(color)
            for p in paths { ctx.addPath(p); ctx.fillPath() }
            ctx.restoreGState()
        }
    }

    private static let twice = Re(#"(?<!\\)\\\\(?=(?:frac|dfrac|tfrac|sqrt|cos|sin|tan|ln|log|exp|begin|end|left|right|cdot|times|text|boxed|int|sum|prod|lim|infty|partial|pi|alpha|beta|theta|lambda|omega|quad|mathbf|mathrm|big|Big|hat|vec|bar)(?![a-z]))"#)

    /// Undo the extra backslashes that copying through Markdown leaves behind.
    static func tidy(_ tex: String) -> String { twice.replace(tex.trimmed, with: #"\\"#) }

    private static var cache: [String: Formula] = [:]
    fileprivate static let lock = NSRecursiveLock()

    /// The formula at a letter size. `display`: on a line of its own, with full-size fractions and limits.
    public static func layout(_ tex: String, size: CGFloat, display: Bool) -> Formula {
        lock.lock()
        defer { lock.unlock() }
        let key = String(format: "%.1f", Double(size)) + (display ? "d" : "t") + tex
        if let f = cache[key] { return f }
        let reader = Reader(Array(tidy(String(tex.prefix(20000))).unicodeScalars), 0)
        let b = reader.all(Style(base: size, level: display ? 0 : 1))
        let f = Formula(paths: b.shapes.map(\.flat), width: max(b.w, size * 0.3), ascent: max(b.a, size * 0.4), descent: max(0, b.d))
        if cache.count > 400 { cache.removeAll() }
        cache[key] = f
        return f
    }

    /// The font its letters come from (for the tests).
    public static var fontName: String { CTFontCopyPostScriptName(Fonts.math) as String }
}

// MARK: - boxes

private struct Shape {
    var path: CGPath
    var move: CGAffineTransform = .identity
    var flat: CGPath { var t = move; return path.copy(using: &t) ?? path }
    var box: CGRect { path.boundingBoxOfPath.applying(move) }
}

private struct Box {
    var shapes: [Shape] = []
    var w: CGFloat = 0, a: CGFloat = 0, d: CGFloat = 0 // width, above the baseline, below it

    mutating func put(_ b: Box, _ x: CGFloat, _ y: CGFloat) {
        let t = CGAffineTransform(translationX: x, y: y)
        for s in b.shapes { shapes.append(Shape(path: s.path, move: s.move.concatenating(t))) }
    }
    mutating func add(_ p: CGPath) { shapes.append(Shape(path: p)) }
    mutating func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { add(CGPath(rect: CGRect(x: x, y: y, width: max(0, w), height: max(0, h)), transform: nil)) }
    mutating func shift(_ x: CGFloat, _ y: CGFloat) {
        let t = CGAffineTransform(translationX: x, y: y)
        for i in shapes.indices { shapes[i].move = shapes[i].move.concatenating(t) }
    }
    var bounds: CGRect {
        var r = CGRect.null
        for s in shapes { let b = s.box; if !b.isNull { r = r.union(b) } }
        return r.isNull ? .zero : r
    }
}

private enum Cls { case ord, op, bin, rel, open, close, punct, inner, space }

private struct Atom {
    var box = Box()
    var cls = Cls.ord
    var limits = false      // scripts go above and below
    var letter = false      // a single character
    var lean: CGFloat = 0   // how far it leans out of its width
}

private struct Style {
    var base: CGFloat = 18
    var level = 0 // 0 display, 1 text, 2 script, 3 script of a script
    var face = "" // "", rm, bf, bb, cal, frak, sf
    var size: CGFloat { base * (level < 2 ? 1 : level == 2 ? 0.72 : 0.56) }
    var script: Style { var s = self; s.level = max(2, min(3, level + 1)); return s }
    var part: Style { var s = self; s.level = min(3, level + 1); return s }
    func at(_ l: Int) -> Style { var s = self; s.level = l; return s }
    func faced(_ f: String) -> Style { var s = self; s.face = f; return s }
}

// MARK: - letters

private enum Fonts {
    static let em: CGFloat = 100 // shapes are kept at this size and scaled

    static func font(_ names: [String]) -> CTFont? {
        for n in names {
            let f = CTFontCreateWithName(n as CFString, em, nil)
            if (CTFontCopyPostScriptName(f) as String) == n || (CTFontCopyFamilyName(f) as String) == n { return f }
        }
        return nil
    }
    static let math = font(["STIXTwoMath-Regular", "STIXTwoMath", "STIX Two Math", "LatinModernMath-Regular"]) ?? text
    static let text = font(["TimesNewRomanPSMT", "Times-Roman", "Georgia"]) ?? CTFontCreateWithName("Helvetica" as CFString, em, nil)
    static let italic = font(["TimesNewRomanPS-ItalicMT", "Times-Italic"]) ?? text
    static let bold = font(["TimesNewRomanPS-BoldMT", "Times-Bold"]) ?? text

    private static var known: [UInt32: Bool] = [:]
    static func inMath(_ u: Unicode.Scalar) -> Bool {
        if let k = known[u.value] { return k }
        let c = Array(String(Character(u)).utf16)
        var g = [CGGlyph](repeating: 0, count: c.count)
        let has = CTFontGetGlyphsForCharacters(math, c, &g, c.count) && g[0] != 0
        known[u.value] = has
        return has
    }

    private struct Kept { let path: CGPath; let advance: CGFloat; let box: CGRect }
    private static var cache: [String: Kept] = [:]

    /// Text as a shape. `kind`: m = maths symbols, r = upright, i = italic, b = bold.
    static func glyphs(_ s: String, _ size: CGFloat, _ kind: Character) -> Box {
        let key = String(kind) + s
        let k: Kept
        if let c = cache[key] { k = c } else {
            let f = kind == "m" ? math : kind == "i" ? italic : kind == "b" ? bold : text
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): f]))
            let path = CGMutablePath()
            for run in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
                let n = CTRunGetGlyphCount(run)
                guard n > 0 else { continue }
                var g = [CGGlyph](repeating: 0, count: n), at = [CGPoint](repeating: .zero, count: n)
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &g)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &at)
                let attrs = CTRunGetAttributes(run) as NSDictionary
                let own = attrs[kCTFontAttributeName as String].map { $0 as! CTFont } ?? f
                for j in 0..<n {
                    // y down
                    let t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: at[j].x, ty: -at[j].y)
                    if let p = CTFontCreatePathForGlyph(own, g[j], nil) { path.addPath(p, transform: t) }
                }
            }
            let r = path.isEmpty ? CGRect.zero : path.boundingBoxOfPath
            k = Kept(path: path.copy() ?? path, advance: CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)), box: r)
            if cache.count > 1500 { cache.removeAll() }
            cache[key] = k
        }
        let z = size / em
        var b = Box()
        if !k.path.isEmpty { b.shapes = [Shape(path: k.path, move: CGAffineTransform(scaleX: z, y: z))] }
        b.w = k.advance * z
        b.a = max(0, -k.box.minY * z)
        b.d = max(0, k.box.maxY * z)
        return b
    }

    /// The height of the minus sign, on which everything is centred.
    private static let axisAt: CGFloat = -glyphs("\u{2212}", em, "m").bounds.midY / em
    static func axis(_ size: CGFloat) -> CGFloat { axisAt * size }
}

private func rule(_ size: CGFloat) -> CGFloat { max(0.6, size * 0.055) }

private func stroke(_ p: CGPath, _ width: CGFloat, _ join: CGLineJoin = .miter) -> CGPath {
    p.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: join, miterLimit: 6)
}

private func mirrored(_ p: CGPath, _ w: CGFloat) -> CGPath {
    var t = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)
    return p.copy(using: &t) ?? p
}

private func scalar(_ v: UInt32) -> Unicode.Scalar { Unicode.Scalar(v) ?? " " }

/// A letter in one of the mathematical alphabets.
private func styled(_ u: Unicode.Scalar, _ face: String) -> Unicode.Scalar {
    let c = u.value
    let up = (65...90).contains(c), low = (97...122).contains(c), digit = (48...57).contains(c), greek = (0x3B1...0x3C9).contains(c)
    func at(_ upper: UInt32?, _ lower: UInt32?, _ d: UInt32?) -> Unicode.Scalar {
        if up, let upper { return scalar(upper + c - 65) }
        if low, let lower { return scalar(lower + c - 97) }
        if digit, let d { return scalar(d + c - 48) }
        return u
    }
    switch face {
    case "bf": return greek ? scalar(0x1D6C2 + c - 0x3B1) : at(0x1D400, 0x1D41A, 0x1D7CE)
    case "bb":
        let other: [Unicode.Scalar: UInt32] = ["C": 0x2102, "H": 0x210D, "N": 0x2115, "P": 0x2119, "Q": 0x211A, "R": 0x211D, "Z": 0x2124]
        return other[u].map(scalar) ?? at(0x1D538, 0x1D552, 0x1D7D8)
    case "cal":
        let other: [Unicode.Scalar: UInt32] = ["B": 0x212C, "E": 0x2130, "F": 0x2131, "H": 0x210B, "I": 0x2110, "L": 0x2112, "M": 0x2133, "R": 0x211B]
        return other[u].map(scalar) ?? at(0x1D49C, nil, nil)
    case "frak":
        let other: [Unicode.Scalar: UInt32] = ["C": 0x212D, "H": 0x210C, "I": 0x2111, "R": 0x211C, "Z": 0x2128]
        return other[u].map(scalar) ?? at(0x1D504, 0x1D51E, nil)
    case "sf": return at(0x1D5A0, 0x1D5BA, 0x1D7E2)
    case "rm": return u
    default:
        if u == "h" { return "\u{210E}" }
        if greek { return scalar(0x1D6FC + c - 0x3B1) }
        if c == 0x3D5 { return scalar(0x1D719) }
        if c == 0x3F5 { return scalar(0x1D716) }
        if c == 0x3D1 { return scalar(0x1D717) }
        return at(0x1D434, 0x1D44E, nil)
    }
}

private func letter(_ c: Unicode.Scalar, _ st: Style, _ cls: Cls = .ord) -> Atom {
    let s = styled(c, st.face)
    let has = Fonts.inMath(s)
    var a = Atom()
    a.box = Fonts.glyphs(String(Character(has ? s : c)), st.size, s != c && !has ? (st.face == "bf" ? "b" : st.face.isEmpty ? "i" : "m") : "m")
    a.lean = max(0, a.box.bounds.maxX - a.box.w)
    a.box.w += a.lean
    a.cls = cls
    a.letter = true
    return a
}

// MARK: - brackets

/// A bracket `height` tall, centred on the axis.
private func bracket(_ c: String, _ height: CGFloat, _ size: CGFloat) -> Box {
    var b = Box()
    guard let k = c.first, c != "." else { b.w = size * 0.12; return b }
    let mid = -Fonts.axis(size)
    let plain = Fonts.glyphs(c, size, "m")
    let r = plain.bounds
    if height <= r.height * 1.12 {
        b = plain
        let shift = mid - r.midY
        b.shift(0, shift)
        b.a = max(0, plain.a - shift)
        b.d = max(0, plain.d + shift)
        return b
    }
    let t = rule(size) * 1.15, y0 = mid - height / 2, y1 = mid + height / 2, pad = size * 0.07
    b.a = -y0
    b.d = y1
    let p = CGMutablePath()
    func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    func finish(_ s: CGPath, _ w: CGFloat, left: Bool) {
        b.add(left ? s : mirrored(s, w))
        b.shift(pad, 0)
        b.w = w + 2 * pad
    }
    switch k {
    case "(", ")":
        let w = min(size * 0.55, size * 0.26 + height * 0.055), thick = t * 1.9
        p.move(to: P(w, y0))
        p.addCurve(to: P(w, y1), control1: P(-w * 0.28, y0 + height * 0.3), control2: P(-w * 0.28, y1 - height * 0.3))
        p.addCurve(to: P(w, y0), control1: P(-w * 0.28 + thick, y1 - height * 0.3), control2: P(-w * 0.28 + thick, y0 + height * 0.3))
        p.closeSubpath()
        finish(p, w, left: k == "(")
    case "{", "}":
        let w = size * 0.42, q = min(size * 0.45, height / 4), m = w / 2
        p.move(to: P(w, y0 + t / 2))
        p.addCurve(to: P(m, y0 + q), control1: P(m, y0 + t / 2), control2: P(m, y0 + q * 0.5))
        p.addLine(to: P(m, mid - q))
        p.addCurve(to: P(0, mid), control1: P(m, mid - q * 0.4), control2: P(m * 0.6, mid))
        p.addCurve(to: P(m, mid + q), control1: P(m * 0.6, mid), control2: P(m, mid + q * 0.4))
        p.addLine(to: P(m, y1 - q))
        p.addCurve(to: P(w, y1 - t / 2), control1: P(m, y1 - q * 0.5), control2: P(m, y1 - t / 2))
        finish(stroke(p, t * 1.15, .round), w, left: k == "{")
    case "[", "]", "⌊", "⌋", "⌈", "⌉":
        let w = size * 0.26, top = "[]⌈⌉".contains(k), bottom = "[]⌊⌋".contains(k)
        p.move(to: P(top ? w : t / 2, y0 + t / 2))
        p.addLine(to: P(t / 2, y0 + t / 2))
        p.addLine(to: P(t / 2, y1 - t / 2))
        p.addLine(to: P(bottom ? w : t / 2, y1 - t / 2))
        finish(stroke(p, t), w, left: "[⌊⌈".contains(k))
    case "\u{27E8}", "\u{27E9}":
        let w = min(size * 0.5, size * 0.25 + height * 0.05)
        p.move(to: P(w, y0))
        p.addLine(to: P(t / 2, mid))
        p.addLine(to: P(w, y1))
        finish(stroke(p, t), w, left: k == "\u{27E8}")
    case "|", "\u{2016}", "\u{2223}":
        b.bar(pad, y0, t, height)
        b.w = 2 * pad + t
        if k == "\u{2016}" { b.bar(pad + t * 3.2, y0, t, height); b.w += t * 3.2 }
    default: // arrows and slashes: the letter made larger
        let z = height / max(1, r.height), x = min(z, 1.6)
        b.shapes = plain.shapes.map { Shape(path: $0.path, move: $0.move.concatenating(CGAffineTransform(scaleX: x, y: z))) }
        b.shift(0, mid - b.bounds.midY)
        b.w = plain.w * x
    }
    return b
}

// MARK: - names

private enum Names {
    static let symbols: [String: (c: Unicode.Scalar, cls: Cls)] = {
        var m: [String: (c: Unicode.Scalar, cls: Cls)] = [:]
        func add(_ cls: Cls, _ list: String) {
            let p = list.split(separator: " ")
            var i = 0
            while i + 1 < p.count { m[String(p[i])] = (p[i + 1].unicodeScalars.first!, cls); i += 2 }
        }
        add(.ord, "alpha α beta β gamma γ delta δ epsilon ϵ varepsilon ε zeta ζ eta η theta θ vartheta ϑ iota ι kappa κ lambda λ mu μ nu ν "
            + "xi ξ omicron ο pi π varpi ϖ rho ρ varrho ϱ sigma σ varsigma ς tau τ upsilon υ phi ϕ varphi φ chi χ psi ψ omega ω "
            + "Gamma Γ Delta Δ Theta Θ Lambda Λ Xi Ξ Pi Π Sigma Σ Upsilon Υ Phi Φ Psi Ψ Omega Ω "
            + "infty ∞ partial ∂ nabla ∇ hbar ℏ ell ℓ Re ℜ Im ℑ aleph ℵ emptyset ∅ varnothing ∅ forall ∀ exists ∃ nexists ∄ neg ¬ lnot ¬ ")
        add(.ord, "prime ′ angle ∠ measuredangle ∡ triangle △ square □ Box □ blacksquare ■ diamond ⋄ dagger † ddagger ‡ checkmark ✓ degree ° "
            + "top ⊤ bot ⊥ flat ♭ sharp ♯ natural ♮ clubsuit ♣ diamondsuit ♢ heartsuit ♡ spadesuit ♠ imath ı jmath ȷ wp ℘ mho ℧ "
            + "ldots … dots … dotsc … dotso … cdots ⋯ dotsb ⋯ dotsm ⋯ vdots ⋮ ddots ⋱ pounds £ S § P ¶ copyright © star ⋆ "
            + "lbrack [ rbrack ] backslash \\ vert | Vert ‖ | ‖ % % $ $ # # & & _ _ euro €")
        add(.bin, "pm ± mp ∓ times × div ÷ cdot ⋅ ast ∗ circ ∘ bullet • cap ∩ cup ∪ setminus ∖ smallsetminus ∖ land ∧ wedge ∧ lor ∨ vee ∨ "
            + "oplus ⊕ ominus ⊖ otimes ⊗ oslash ⊘ odot ⊙ uplus ⊎ sqcap ⊓ sqcup ⊔ amalg ⨿ wr ≀ ltimes ⋉ rtimes ⋊ bmod ∣")
        add(.rel, "leq ≤ le ≤ leqslant ⩽ geq ≥ ge ≥ geqslant ⩾ neq ≠ ne ≠ approx ≈ approxeq ≊ sim ∼ simeq ≃ cong ≅ equiv ≡ propto ∝ ll ≪ gg ≫ "
            + "lt < gt > in ∈ notin ∉ ni ∋ subset ⊂ supset ⊃ subseteq ⊆ supseteq ⊇ subsetneq ⊊ nsubseteq ⊈ sqsubseteq ⊑ perp ⟂ parallel ∥ "
            + "nparallel ∦ mid ∣ nmid ∤ models ⊨ vdash ⊢ dashv ⊣ prec ≺ succ ≻ preceq ⪯ succeq ⪰ asymp ≍ doteq ≐ triangleq ≜ coloneqq ≔ ")
        add(.rel, "to → rightarrow → gets ← leftarrow ← leftrightarrow ↔ Rightarrow ⇒ implies ⟹ impliedby ⟸ Leftarrow ⇐ Leftrightarrow ⇔ iff ⟺ "
            + "longrightarrow ⟶ longleftarrow ⟵ longleftrightarrow ⟷ Longrightarrow ⟹ Longleftarrow ⟸ Longleftrightarrow ⟺ mapsto ↦ "
            + "longmapsto ⟼ hookrightarrow ↪ hookleftarrow ↩ uparrow ↑ downarrow ↓ updownarrow ↕ Uparrow ⇑ Downarrow ⇓ nearrow ↗ searrow ↘ "
            + "swarrow ↙ nwarrow ↖ rightharpoonup ⇀ leftharpoonup ↼ rightleftharpoons ⇌ leftrightharpoons ⇋ therefore ∴ because ∵ "
            + "leadsto ⇝ rightsquigarrow ⇝ nrightarrow ↛ nleftarrow ↚ lesssim ≲ gtrsim ≳ vartriangle △ colon :")
        add(.open, "langle ⟨ lfloor ⌊ lceil ⌈ lbrace { { { lvert | lVert ‖ lparen (")
        add(.close, "rangle ⟩ rfloor ⌋ rceil ⌉ rbrace } } } rvert | rVert ‖ rparen )")
        add(.op, "sum ∑ prod ∏ coprod ∐ int ∫ iint ∬ iiint ∭ oint ∮ oiint ∯ bigcup ⋃ bigcap ⋂ bigoplus ⨁ bigotimes ⨂ bigodot ⨀ bigvee ⋁ "
            + "bigwedge ⋀ biguplus ⨄ bigsqcup ⨆ smallint ∫")
        return m
    }()

    static let classes: [Unicode.Scalar: Cls] = {
        var m: [Unicode.Scalar: Cls] = [:]
        for s in symbols.values where s.cls != .ord { m[s.c] = s.cls }
        func add(_ cls: Cls, _ s: String) { for u in s.unicodeScalars { m[u] = cls } }
        add(.bin, "+-*")
        add(.rel, "=<>:∣")
        add(.open, "([")
        add(.close, ")]")
        add(.punct, ",;،؛")
        for u in "|‖/\\".unicodeScalars { m[u] = .ord }
        return m
    }()

    static let functions: Set<String> = ["sin", "cos", "tan", "cot", "sec", "csc", "arcsin", "arccos", "arctan", "arccot", "sinh", "cosh", "tanh",
                                         "coth", "sech", "csch", "ln", "log", "lg", "exp", "arg", "deg", "dim", "hom", "ker"]
    static let over: Set<String> = ["lim", "max", "min", "sup", "inf", "det", "gcd", "Pr", "limsup", "liminf", "argmax", "argmin"]
    static let faces: [String: String] = ["mathrm": "rm", "rm": "rm", "mathbf": "bf", "bf": "bf", "mathit": "", "mathbb": "bb", "Bbb": "bb",
                                          "mathcal": "cal", "mathscr": "cal", "mathfrak": "frak", "mathsf": "sf", "boldsymbol": "bf", "bm": "bf",
                                          "mathtt": "rm", "mathnormal": ""]
    static let marks: Set<String> = ["hat", "widehat", "bar", "overline", "underline", "vec", "dot", "ddot", "dddot", "tilde", "widetilde", "check",
                                     "overrightarrow", "overleftarrow", "overleftrightarrow", "overbrace", "underbrace", "underrightarrow"]
    static let bigs: [String: CGFloat] = ["big": 1.25, "Big": 1.75, "bigg": 2.35, "Bigg": 2.95]
    static let silent: Set<String> = ["nonumber", "notag", "limits", "nolimits", "hline", "centering", "normalsize", "large", "Large", "small", ""]
}

// MARK: - reading and laying out, in one pass

private final class Reader {
    private let t: [Unicode.Scalar]
    private var i = 0
    private var depth: Int

    init(_ s: [Unicode.Scalar], _ depth: Int) { t = s; self.depth = depth }

    func all(_ st: Style) -> Box { table("", st, whole: true) }

    private var end: Bool { i >= t.count }
    private func blanks() { while i < t.count, t[i].properties.isWhitespace { i += 1 } }
    private static func isASCIILetter(_ u: Unicode.Scalar) -> Bool { (65...90).contains(u.value) || (97...122).contains(u.value) }

    /// The name after a backslash at the cursor, and where it ends; nothing is read yet.
    private func name() -> (name: String, after: Int)? {
        guard !end, t[i] == "\\" else { return nil }
        var k = i + 1
        guard k < t.count else { return ("", k) }
        if Self.isASCIILetter(t[k]) { while k < t.count, Self.isASCIILetter(t[k]) { k += 1 } } else { k += 1 }
        return (string(i + 1, k), k)
    }
    private func string(_ a: Int, _ b: Int) -> String {
        var s = String.UnicodeScalarView()
        if a < b { s.append(contentsOf: t[a..<min(b, t.count)]) }
        return String(s)
    }
    private func take(_ command: String) -> Bool {
        blanks()
        guard let n = name(), n.name == command else { return false }
        i = n.after
        return true
    }
    private func star() -> Bool { if !end, t[i] == "*" { i += 1; return true }; return false }

    /// The text of a {group}, as it is.
    private func raw() -> String {
        blanks()
        if end { return "" }
        if t[i] != "{" {
            if let n = name() { i = n.after; return "\\" + n.name }
            i += 1
            return string(i - 1, i)
        }
        var open = 0
        i += 1
        let from = i
        while i < t.count {
            if t[i] == "\\" { i += 2; continue }
            if t[i] == "{" { open += 1 } else if t[i] == "}" { if open == 0 { break }; open -= 1 }
            i += 1
        }
        let s = string(from, min(i, t.count))
        i = min(i + 1, t.count)
        return s
    }
    private func option() -> String { // [ … ]
        blanks()
        guard !end, t[i] == "[", let close = t[i...].firstIndex(of: "]") else { return "" }
        let s = string(i + 1, close)
        i = close + 1
        return s
    }
    private func sub(_ s: String, _ st: Style) -> Box {
        if depth > 60 { return Box() }
        return Reader(Array(s.unicodeScalars), depth + 1).all(st)
    }

    /// One argument: a group or a single token.
    private func arg(_ st: Style) -> Box {
        blanks()
        if end || depth > 60 { i = end ? i : t.count; return Box() }
        if t[i] == "{" { return group(st) }
        if stops() { return Box() }
        var one: [Atom] = [], s = st
        depth += 1
        token(&one, &s)
        depth -= 1
        return join(one, st)
    }
    private func group(_ st: Style) -> Box {
        i += 1 // {
        let b = join(list(st), st)
        if !end, t[i] == "}" { i += 1 }
        return b
    }
    private func bracketName() -> String {
        blanks()
        if end { return "." }
        if let n = name() {
            i = n.after
            guard let s = Names.symbols[n.name] else { return "." }
            return s.c == "∣" ? "|" : String(Character(s.c))
        }
        let c = t[i]
        i += 1
        return c == "<" ? "\u{27E8}" : c == ">" ? "\u{27E9}" : String(Character(c))
    }

    /// True where a list ends: the end of a group, cell, row or bracket pair.
    private func stops() -> Bool {
        if end || t[i] == "}" || t[i] == "&" { return true }
        guard let n = name()?.name else { return false }
        return ["\\", "end", "right", "middle", "cr", "newline"].contains(n)
    }

    private func list(_ style: Style) -> [Atom] {
        var out: [Atom] = [], st = style
        depth += 1
        defer { depth -= 1 }
        if depth > 60 { i = t.count; return out }
        blanks()
        while !stops() {
            token(&out, &st)
            if !out.isEmpty { scripts(&out, st) }
            blanks()
        }
        return out
    }

    /// Everything hung on the last atom: primes, powers, indices.
    private func scripts(_ out: inout [Atom], _ st: Style) {
        var sup: Box?, low: Box?
        func beside(_ was: Box?, _ b: Box, _ y: CGFloat = 0) -> Box {
            var r = was ?? Box()
            r.put(b, r.w, y)
            r.w += b.w
            r.a = max(r.a, b.a - y)
            r.d = max(r.d, b.d + y)
            return r
        }
        let last = out.count - 1
        while true {
            blanks()
            if end { break }
            if take("limits") { out[last].limits = true; continue }
            if take("nolimits") { out[last].limits = false; continue }
            if end { break }
            let c = t[i]
            if c == "'" || c == "\u{2019}" || c == "\u{2032}" {
                i += 1
                sup = beside(sup, Fonts.glyphs("\u{2032}", st.script.size, "m"), st.size * 0.26) // the sign is drawn high already
            } else if c == "^" { i += 1; sup = beside(sup, arg(st.script)) }
            else if c == "_" { i += 1; low = beside(low, arg(st.script)) }
            else { break }
        }
        if sup == nil && low == nil { return }
        var n = out[last]
        let size = st.size, t0 = rule(size)
        let hi = sup ?? Box(), lo = low ?? Box()
        var b = Box()
        if n.limits && st.level == 0 {
            let w = max(n.box.w, hi.w, lo.w), gap = size * 0.14
            b.w = w
            b.a = n.box.a
            b.d = n.box.d
            b.put(n.box, (w - n.box.w) / 2, 0)
            if sup != nil {
                let y = -(n.box.a + gap + hi.d)
                b.put(hi, (w - hi.w) / 2 + n.lean / 2, y)
                b.a = -y + hi.a
            }
            if low != nil {
                let y = n.box.d + gap + lo.a
                b.put(lo, (w - lo.w) / 2 - n.lean / 2, y)
                b.d = y + lo.d
            }
        } else {
            let x = size * 0.45 // height of an x
            let up = max(size * (st.level == 0 ? 0.42 : 0.37), n.letter ? 0 : n.box.a - size * 0.3, hi.d + x * 0.28)
            var down = max(size * (sup != nil ? 0.24 : 0.16), n.letter ? 0 : n.box.d + size * 0.05, lo.a - x * 0.8)
            if sup != nil && low != nil {
                let gap = (up - hi.d) - (lo.a - down)
                if gap < 3 * t0 { down += 3 * t0 - gap }
            }
            b = n.box
            let subX = n.box.w - n.lean
            if sup != nil { b.put(hi, n.box.w + size * 0.03, -up); b.a = max(b.a, up + hi.a) }
            if low != nil { b.put(lo, subX + size * 0.02, down); b.d = max(b.d, down + lo.d) }
            b.w = max(sup != nil ? n.box.w + hi.w : 0, low != nil ? subX + lo.w : 0) + size * 0.05
        }
        n.box = b
        n.letter = false
        n.lean = 0
        out[last] = n
    }

    /// Atoms side by side with the spaces TeX puts between them.
    private func join(_ atoms: [Atom], _ st: Style, after: Bool = false) -> Box {
        var b = Box()
        let mu = st.size / 18, small = st.level >= 2
        var prev: Cls = after ? .ord : .space
        for (k, a) in atoms.enumerated() {
            var c = a.cls
            if c == .space { b.w = max(0, b.w + a.box.w); continue }
            if c == .bin {
                let lone = [.space, .bin, .op, .rel, .open, .punct].contains(prev)
                let next = atoms[(k + 1)...].first { $0.cls != .space }?.cls
                if lone || next == .rel || next == .close || next == .punct { c = .ord }
            }
            var gap: CGFloat = 0
            if prev != .space {
                if prev == .rel || c == .rel { gap = prev == c || c == .close || c == .punct || prev == .open || small ? 0 : 5 }
                else if prev == .bin || c == .bin { gap = small ? 0 : 4 }
                else if prev == .op { gap = c == .open || c == .close || c == .punct ? 0 : 3 }
                else if c == .op { gap = prev == .open ? 0 : 3 }
                else if prev == .punct { gap = small ? 0 : 3 }
                else if prev == .inner { gap = small || c == .close ? 0 : 3 }
                else if c == .inner { gap = small || prev == .open ? 0 : 3 }
            }
            b.w += gap * mu
            b.put(a.box, b.w, 0)
            b.w += a.box.w
            b.a = max(b.a, a.box.a)
            b.d = max(b.d, a.box.d)
            prev = c
        }
        return b
    }

    private func made(_ b: Box, _ cls: Cls = .ord) -> Atom { var a = Atom(); a.box = b; a.cls = cls; return a }
    private func space(_ w: CGFloat) -> Atom { var a = Atom(); a.box.w = w; a.cls = .space; return a }
    private func words(_ s: String, _ st: Style, _ kind: Character = "r", _ cls: Cls = .ord) -> Atom { made(Fonts.glyphs(s, st.size, kind), cls) }

    private func fraction(_ n: Box, _ d: Box, _ st: Style, line: Bool = true) -> Box {
        let size = st.size, t0 = line ? rule(size) : 0, ax = Fonts.axis(size), gap = size * (st.level == 0 ? 0.17 : 0.09)
        let up = max(ax + t0 / 2 + gap + n.d, size * (st.level == 0 ? 0.62 : 0.36))
        let down = max(gap + t0 / 2 + d.a - ax, size * (st.level == 0 ? 0.62 : 0.3))
        let w = max(n.w, d.w) + size * 0.16, side = size * 0.06
        var b = Box()
        b.w = w + 2 * side
        b.put(n, side + (w - n.w) / 2, -up)
        b.put(d, side + (w - d.w) / 2, down)
        if line { b.bar(side, -ax - t0 / 2, w, t0) }
        b.a = up + n.a
        b.d = down + d.d
        return b
    }

    private func path(_ points: [(CGFloat, CGFloat)]) -> CGMutablePath {
        let p = CGMutablePath()
        for (k, q) in points.enumerated() { if k == 0 { p.move(to: CGPoint(x: q.0, y: q.1)) } else { p.addLine(to: CGPoint(x: q.0, y: q.1)) } }
        return p
    }

    private func root(_ inside: Box, _ index: Box, _ st: Style) -> Box {
        let size = st.size, t0 = rule(size), gap = size * (st.level == 0 ? 0.14 : 0.1)
        let top = -(max(inside.a, size * 0.5) + gap + t0 / 2), bottom = max(inside.d, size * 0.05) + size * 0.04, h = bottom - top
        let sign = size * 0.62, x0 = max(0, index.w - size * 0.22), hook = bottom - min(h * 0.55, size * 0.62)
        var b = Box()
        b.add(stroke(path([(x0, hook + size * 0.07), (x0 + size * 0.14, hook)]), t0))
        b.add(stroke(path([(x0 + size * 0.13, hook), (x0 + size * 0.33, bottom)]), t0 * 1.9))
        b.add(stroke(path([(x0 + size * 0.32, bottom), (x0 + sign, top), (x0 + sign + inside.w + size * 0.1, top)]), t0, .bevel))
        b.put(inside, x0 + sign + size * 0.04, 0)
        b.a = -top + t0 / 2
        b.d = bottom
        if index.w > 0 {
            let y = hook - size * 0.1 - index.d
            b.put(index, 0, y)
            b.a = max(b.a, -y + index.a)
        }
        b.w = x0 + sign + inside.w + size * 0.14
        return b
    }

    /// A mark over (or under) something: hat, bar, arrow, brace.
    private func marked(_ inside: Box, _ lean: CGFloat, _ what: String, _ st: Style) -> Box {
        let size = st.size, t0 = rule(size), gap = size * 0.09
        var b = inside
        let below = what.hasPrefix("under")
        let wide = what.hasPrefix("wide") || what.hasPrefix("over") || below
        let span = wide ? max(inside.w, size * 0.4) : size * 0.42
        let mid = inside.w / 2 + (wide ? 0 : lean / 2)
        let x0 = mid - span / 2, x1 = mid + span / 2
        let y = below ? inside.d + gap : -(max(inside.a, wide ? 0 : size * 0.4) + gap)
        var h = t0
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        switch what {
        case "bar", "overline", "underline": b.bar(x0, below ? y : y - t0, span, t0)
        case "hat", "widehat":
            h = size * 0.16
            b.add(stroke(path([(x0, y), (mid, y - h), (x1, y)]), t0))
        case "check":
            h = size * 0.16
            b.add(stroke(path([(x0, y - h), (mid, y), (x1, y - h)]), t0))
        case "tilde", "widetilde":
            h = size * 0.14
            let p = CGMutablePath()
            p.move(to: P(x0, y))
            p.addCurve(to: P(x1, y - h), control1: P(x0 + span * 0.3, y - h * 1.8), control2: P(x1 - span * 0.3, y + h * 0.8))
            b.add(stroke(p, t0))
        case "dot", "ddot", "dddot":
            h = size * 0.12
            let n = what == "dot" ? 1 : what == "ddot" ? 2 : 3
            for k in 0..<n {
                let off: CGFloat = CGFloat(2 * k - n + 1) * size * 0.1
                b.add(CGPath(ellipseIn: CGRect(x: mid + off - h / 2, y: y - h, width: h, height: h), transform: nil))
            }
        case "overbrace", "underbrace":
            h = size * 0.3
            let s: CGFloat = below ? 1 : -1, e = min(size * 0.3, span / 4), y1 = y + s * h / 2
            let p = CGMutablePath()
            p.move(to: P(x0, y))
            p.addCurve(to: P(x0 + e, y1), control1: P(x0, y1), control2: P(x0 + e * 0.4, y1))
            p.addLine(to: P(mid - e, y1))
            p.addCurve(to: P(mid, y + s * h), control1: P(mid - e * 0.4, y1), control2: P(mid, y1))
            p.addCurve(to: P(mid + e, y1), control1: P(mid, y1), control2: P(mid + e * 0.4, y1))
            p.addLine(to: P(x1 - e, y1))
            p.addCurve(to: P(x1, y), control1: P(x1 - e * 0.4, y1), control2: P(x1, y1))
            b.add(stroke(p, t0 * 1.2, .round))
        default: // vec and the arrows
            h = size * 0.17
            let m = below ? y + h / 2 : y - h / 2
            b.add(stroke(path([(x0, m), (x1, m)]), t0))
            let left = what.contains("left")
            if !left || what.contains("leftright") { b.add(stroke(path([(x1 - h * 0.8, m - h / 2), (x1, m), (x1 - h * 0.8, m + h / 2)]), t0)) }
            if left { b.add(stroke(path([(x0 + h * 0.8, m - h / 2), (x0, m), (x0 + h * 0.8, m + h / 2)]), t0)) }
        }
        if below { b.d = inside.d + gap + h } else { b.a = -y + h }
        b.w = max(inside.w, wide ? x1 : inside.w)
        return b
    }

    private func framed(_ inside: Box, _ st: Style) -> Box {
        let pad = st.size * 0.32, t0 = rule(st.size)
        var b = Box()
        b.w = inside.w + 2 * (pad + t0)
        b.a = inside.a + pad + t0
        b.d = inside.d + pad + t0
        b.put(inside, pad + t0, 0)
        let h = b.a + b.d
        b.bar(0, -b.a, b.w, t0)
        b.bar(0, b.d - t0, b.w, t0)
        b.bar(0, -b.a + t0, t0, h - 2 * t0)
        b.bar(b.w - t0, -b.a + t0, t0, h - 2 * t0)
        return b
    }

    private func stacked(_ base: Box, _ over: Box, _ under: Box, _ st: Style) -> Box {
        let gap = st.size * 0.12, w = max(base.w, over.w, under.w)
        var b = Box()
        b.w = w
        b.a = base.a
        b.d = base.d
        b.put(base, (w - base.w) / 2, 0)
        if over.w > 0 { b.put(over, (w - over.w) / 2, -(base.a + gap + over.d)); b.a = base.a + gap + over.d + over.a }
        if under.w > 0 { b.put(under, (w - under.w) / 2, base.d + gap + under.a); b.d = base.d + gap + under.a + under.d }
        return b
    }

    private static let length = Re(#"^\[\s*(-?[\d.]+)\s*(pt|em|ex|mm|cm|px)\s*\]"#)

    /// Rows and columns up to \end{env}; with `whole`, everything there is.
    private func table(_ env: String, _ st: Style, whole: Bool = false) -> Box {
        let kind = env.replacingOccurrences(of: "*", with: "")
        var spec = ""
        if kind == "array" || kind == "tabular" { _ = option(); spec = raw() }
        else if kind.hasPrefix("alignat") || kind == "alignedat" { _ = raw() }
        else if kind == "aligned" || kind == "gathered", !end, t[i] == "[" { _ = option() }
        let aligned = whole || kind.hasPrefix("align") || kind == "split" || kind == "eqnarray" || kind == "flalign"
        let gathered = kind.hasPrefix("gather") || ["multline", "equation", "math", "displaymath"].contains(kind)
        let matrix = kind.hasSuffix("matrix") || kind == "array" || kind == "tabular"
        var own = st
        if kind == "smallmatrix" { own.level = 2 } else if matrix || kind == "cases" { own.level = max(1, st.level) }
        else if !whole && own.level == 1 { own.level = 0 }

        var rows: [[Box]] = [[]], extra: [CGFloat] = [0], lines: [Int] = [] // lines: rows with a line above them
        let size = own.size
        reading: while true {
            blanks()
            while take("hline") || take("midrule") || take("toprule") || take("bottomrule") { lines.append(rows.count - 1); blanks() }
            let from = i
            let cell = list(own)
            rows[rows.count - 1].append(join(cell, own, after: aligned && rows[rows.count - 1].count % 2 == 1))
            if end { break }
            if t[i] == "&" { i += 1; continue }
            let n = name()
            if let n, n.name == "\\" || n.name == "cr" || n.name == "newline" {
                i = n.after
                _ = star()
                var more: CGFloat = 0
                if !end, t[i] == "[", let m = Self.length.first(string(i, i + 24)) { // a height, unless it is a bracket of the formula
                    let v = CGFloat(Double(m[1]) ?? 0)
                    switch m[2] {
                    case "em": more = v * size
                    case "ex": more = v * size * 0.45
                    case "mm": more = v * 3.8
                    case "cm": more = v * 38
                    default: more = v * 1.33
                    }
                    i += m.range.length
                }
                extra[extra.count - 1] = more
                rows.append([])
                extra.append(0)
                if rows.count > 500 { i = t.count }
                continue
            }
            if let n, n.name == "end" {
                i = n.after
                _ = raw()
                if !whole { break reading }
            } else if whole { // something without its partner: passed over
                i = n?.after ?? i + 1
            } else if i == from || n != nil || t[i] == "}" { break } // closed by what is around it
        }
        // an empty last row is only the end of the one before
        if rows.count > 1, let last = rows.last, last.count == 1, last[0].w == 0 { rows.removeLast() }
        if rows.count == 1, rows[0].count == 1, whole || gathered { return rows[0][0] }

        let cols = rows.map(\.count).max() ?? 0
        var width = [CGFloat](repeating: 0, count: cols)
        for r in rows { for (c, b) in r.enumerated() { width[c] = max(width[c], b.w) } }
        var place: [Character] = [], bars: [Int] = [] // l, c or r for each column; lines before these columns
        for c in spec { if c == "l" || c == "c" || c == "r" { place.append(c) } else if c == "|" { bars.append(place.count) } }
        while place.count < cols { place.append(aligned ? (place.count % 2 == 1 ? "l" : "r") : kind == "cases" ? "l" : "c") }
        // several lines without a sign to line up on: from the left
        if whole && cols == 1 { place = ["l"] }
        func before(_ c: Int) -> CGFloat { // the room before a column
            if c == 0 { return 0 }
            if aligned { return c % 2 == 1 ? 0 : size * 1.6 }
            return kind == "cases" ? size : kind == "smallmatrix" ? size * 0.4 : size * 0.9
        }
        let side = bars.isEmpty ? 0 : size * 0.4
        var x: [CGFloat] = [], w = side
        for c in 0..<cols { w += before(c); x.append(w); w += width[c] }
        w += side
        let gap = matrix ? size * 0.12 : kind == "cases" ? size * 0.16 : size * 0.38
        var base: [CGFloat] = [], top: [CGFloat] = [], y: CGFloat = 0
        for (r, row) in rows.enumerated() {
            let a = row.reduce(size * 0.72) { max($0, $1.a) }, d = row.reduce(size * 0.24) { max($0, $1.d) }
            top.append(y)
            y += a
            base.append(y)
            y += d + (r + 1 < rows.count ? gap + extra[r] : 0)
        }
        top.append(y + gap)
        let lift = y / 2 + Fonts.axis(st.size) // centred on the axis
        var b = Box()
        b.w = w
        b.a = lift
        b.d = y - lift
        for (r, row) in rows.enumerated() {
            for (c, cell) in row.enumerated() {
                let free = width[c] - cell.w
                b.put(cell, x[c] + (place[c] == "l" ? 0 : place[c] == "r" ? free : free / 2), base[r] - lift)
            }
        }
        let t0 = rule(size)
        for c in bars { b.bar(c == 0 ? 0 : c >= cols ? w - t0 : x[c] - before(c) / 2, -lift - gap / 2, t0, y + gap) }
        for r in lines { b.bar(0, min(y, top[min(r, rows.count)] - gap / 2) - lift, w, t0) }
        let shut: [String: (String, String)] = ["pmatrix": ("(", ")"), "bmatrix": ("[", "]"), "Bmatrix": ("{", "}"), "vmatrix": ("|", "|"),
                                                "Vmatrix": ("‖", "‖"), "cases": ("{", ".")]
        return shut[kind].map { inside(b, $0.0, $0.1, st) } ?? b
    }

    private func inside(_ b: Box, _ left: String, _ right: String, _ st: Style) -> Box {
        let size = st.size, ax = Fonts.axis(size), reach = max(b.a - ax, b.d + ax)
        let h = max(reach * 2 * 0.95, reach * 2 - size * 0.35)
        let l = bracket(left, h, size), r = bracket(right, h, size)
        var out = Box()
        out.put(l, 0, 0)
        out.put(b, l.w, 0)
        out.put(r, l.w + b.w, 0)
        out.w = l.w + b.w + r.w
        out.a = max(b.a, l.a, r.a)
        out.d = max(b.d, l.d, r.d)
        return out
    }

    private func token(_ out: inout [Atom], _ st: inout Style) {
        let c = t[i]
        switch c {
        case "{": out.append(made(group(st))); return
        case "^", "_", "'": out.append(made(Box())); return // the scripts of nothing
        case "~": i += 1; out.append(space(st.size * 0.28)); return
        case "$": i += 1; return
        case "\\":
            let n = name()!
            i = n.after
            command(n.name, &out, &st)
            return
        default: break
        }
        // words written straight into the formula, in Arabic for example, keep their letters joined
        if HTML.isArabic(c), HTML.isLetter(c) {
            var k = i
            while k < t.count, HTML.isArabic(t[k]) || t[k] == " " { k += 1 }
            out.append(words(string(i, k).trimmed, st))
            i = k
            return
        }
        i += 1
        let cls = Names.classes[c] ?? .ord
        if cls == .op { out.append(big(c, st)); return }
        out.append(letter(c == "-" ? "\u{2212}" : c == "*" ? "\u{2217}" : c, st, cls))
    }

    private func big(_ u: Unicode.Scalar, _ st: Style) -> Atom {
        let integral = (0x222B...0x2230).contains(u.value)
        let z: CGFloat = st.level == 0 ? (integral ? 1.75 : 1.45) : integral ? 1.2 : 1.05
        var a = Atom()
        a.box = Fonts.glyphs(String(Character(u)), st.size * z, "m")
        let r = a.box.bounds
        let shift = -Fonts.axis(st.size) - r.midY
        a.box.shift(0, shift)
        a.box.a = max(0, -(r.minY + shift))
        a.box.d = max(0, r.maxY + shift)
        a.lean = integral ? max(0, r.width * 0.3) : 0
        a.box.w = max(a.box.w, r.maxX)
        a.cls = .op
        a.limits = !integral
        return a
    }

    private func command(_ n: String, _ out: inout [Atom], _ st: inout Style) {
        let size = st.size
        func push(_ b: Box, _ cls: Cls = .ord) { out.append(made(b, cls)) }
        switch n {
        case "frac", "dfrac", "tfrac", "cfrac":
            var s = st
            if n == "dfrac" || n == "cfrac" { s.level = 0 }
            if n == "tfrac" { s.level = max(1, s.level) }
            let p = n == "cfrac" ? s : s.part
            let a = arg(p), b = arg(p)
            push(fraction(a, b, s), .inner)
        case "over", "choose", "atop": // everything before it, over everything after it
            let a = join(out, st), b = join(list(st), st)
            out.removeAll()
            let f = fraction(a, b, st, line: n == "over")
            push(n == "choose" ? inside(f, "(", ")", st) : f, .inner)
        case "binom", "dbinom", "tbinom":
            let a = arg(st.part), b = arg(st.part)
            push(inside(fraction(a, b, st, line: false), "(", ")", st))
        case "sqrt":
            let index = option()
            let b = arg(st)
            push(root(b, index.isEmpty ? Box() : sub(index, st.at(3)), st))
        case "boxed", "fbox": push(framed(arg(st), st))
        case "left":
            let l = bracketName()
            var parts = [join(list(st), st)], mids: [String] = []
            while take("middle") { mids.append(bracketName()); parts.append(join(list(st), st)) }
            let r = take("right") ? bracketName() : "."
            var all = parts[0]
            if !mids.isEmpty {
                let a = parts.map(\.a).max()!, d = parts.map(\.d).max()!, ax = Fonts.axis(size), h = max(a - ax, d + ax) * 2
                for k in 1..<parts.count {
                    let m = bracket(mids[k - 1], h, size)
                    all.put(m, all.w + size * 0.12, 0)
                    all.w += m.w + size * 0.24
                    all.put(parts[k], all.w, 0)
                    all.w += parts[k].w
                }
                all.a = a
                all.d = d
            }
            push(inside(all, l, r, st), .inner)
        case "right", "middle": _ = bracketName()
        case "begin":
            let env = raw()
            push(table(env, st), .inner)
        case "text", "textrm", "mbox", "textnormal", "textup", "textsf", "texttt", "hbox":
            out.append(words(raw().replacingOccurrences(of: "$", with: "").replacingOccurrences(of: "\\ ", with: " "), st))
        case "textbf": out.append(words(raw().replacingOccurrences(of: "$", with: ""), st, "b"))
        case "textit", "emph": out.append(words(raw().replacingOccurrences(of: "$", with: ""), st, "i"))
        case "operatorname", "operatornamewithlimits":
            let s = star()
            var a = words(raw().replacingOccurrences(of: "\\,", with: "").replacingOccurrences(of: "\\", with: ""), st, "r", .op)
            a.limits = s || n != "operatorname"
            out.append(a)
        case "rm", "bf": st.face = n // from here on
        case "displaystyle": st.level = 0
        case "textstyle": st.level = 1
        case "scriptstyle": st.level = 2
        case "scriptscriptstyle": st.level = 3
        case "overset", "stackrel":
            let o = arg(st.script), b = arg(st)
            push(stacked(b, o, Box(), st), .rel)
        case "underset":
            let u = arg(st.script), b = arg(st)
            push(stacked(b, Box(), u, st), .rel)
        case "xrightarrow", "xleftarrow", "xRightarrow":
            let below = option()
            let o = arg(st.script), u = below.isEmpty ? Box() : sub(below, st.script)
            let w = max(o.w, u.w, size) + size * 0.6, h = size * 0.2, y = -Fonts.axis(size)
            let e = n == "xleftarrow" ? 0 : w, s: CGFloat = n == "xleftarrow" ? 1 : -1
            var line = Box()
            line.add(stroke(path([(0, y), (w, y)]), rule(size)))
            line.add(stroke(path([(e + s * h, y - h / 1.6), (e, y), (e + s * h, y + h / 1.6)]), rule(size)))
            line.w = w
            line.a = -y + h / 2
            line.d = max(0, y + h / 2)
            push(stacked(line, o, u, st), .rel)
        case "cancel", "bcancel", "xcancel", "not":
            var b = arg(st)
            let t0 = rule(size)
            if n == "not" { b.add(stroke(path([(b.w * 0.25, b.d + size * 0.1), (b.w * 0.75, -b.a - size * 0.1)]), t0)) }
            if n == "cancel" || n == "xcancel" { b.add(stroke(path([(0, b.d), (b.w, -b.a)]), t0)) }
            if n == "bcancel" || n == "xcancel" { b.add(stroke(path([(0, -b.a), (b.w, b.d)]), t0)) }
            push(b, n == "not" ? .rel : .ord)
        case "phantom", "hphantom", "vphantom":
            var b = arg(st)
            b.shapes = []
            if n == "hphantom" { b.a = 0; b.d = 0 }
            if n == "vphantom" { b.w = 0 }
            push(b)
        case "substack": push(sub("\\begin{gathered}" + raw() + "\\end{gathered}", st.at(max(2, st.level))))
        case "color": _ = raw()
        case "textcolor", "colorbox": _ = raw(); push(arg(st))
        case "tag":
            let s = star(), what = raw()
            out.append(space(size * 2))
            out.append(words(s ? what : "(" + what + ")", st))
        case "label", "hspace", "vspace", "mspace": _ = star(); _ = raw()
        case "pmod":
            out.append(space(size * 0.4))
            let b = arg(st)
            out.append(words("(mod ", st, "r", .open))
            push(b)
            out.append(words(")", st, "r", .close))
        case "bmod", "mod": out.append(words("mod", st, "r", .bin))
        case "quad": out.append(space(size))
        case "qquad": out.append(space(size * 2))
        case ",": out.append(space(size * 3 / 18))
        case ":", ">": out.append(space(size * 4 / 18))
        case ";": out.append(space(size * 5 / 18))
        case "!": out.append(space(-size * 3 / 18))
        case " ", "\n", "\t": out.append(space(size * 0.28))
        default:
            if let f = Names.faces[n] { push(arg(st.faced(f))); return }
            if Names.silent.contains(n) { return }
            if Names.marks.contains(n) {
                blanks()
                let from = i
                let b = arg(st)
                let what = string(from, i).filter { $0 != "{" && $0 != "}" }.trimmed.unicodeScalars
                var lean: CGFloat = 0
                if what.count == 1, let u = what.first, HTML.isLetter(u) { lean = letter(u, st).lean + size * 0.1 }
                var a = made(marked(b, lean, n, st))
                if n.hasSuffix("brace") { a.cls = .op; a.limits = true }
                out.append(a)
                return
            }
            let bare = n.last.map { "lrm".contains($0) } == true ? String(n.dropLast()) : n
            if let z = Names.bigs[n] ?? Names.bigs[bare] {
                let side = Names.bigs[n] == nil ? n.last : nil
                let d = bracketName()
                let own = d.unicodeScalars.first.flatMap { Names.classes[$0] } ?? .ord
                push(bracket(d, size * z, size), side == "l" ? .open : side == "r" ? .close : side == "m" ? .rel : own)
                return
            }
            if Names.functions.contains(n) || Names.over.contains(n) {
                let shown = ["limsup": "lim sup", "liminf": "lim inf", "argmax": "arg max", "argmin": "arg min"][n] ?? n
                var a = words(shown, st, "r", .op)
                a.limits = Names.over.contains(n)
                out.append(a)
            } else if let s = Names.symbols[n] {
                out.append(s.cls == .op ? big(s.c, st) : letter(s.c, s.cls == .ord ? st : st.faced("rm"), s.cls))
            } else {
                out.append(words("\\" + n, st)) // not known: shown as it was written
            }
        }
    }
}
#endif
