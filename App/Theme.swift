import SwiftUI
import UIKit

// MARK: - themes

/// The looks you can choose (View › Theme, or Settings). Sepia to Night blue are soft and easy on the eyes;
/// the ones from Space station on also dress the panes and the page (Skin.swift).
enum ThemeMode: String, CaseIterable, Identifiable {
    case light, dark, black, sepia, mist, forest, night
    case space, cockpit, observatory, circuit, reactor, autumn, wood, blackhole, coder, rain, shuttle, shuttleDark, japan, japanNight
    var id: String { rawValue }
    /// the looks without and with pictures
    static let plain = allCases.filter { Skin.all[$0] == nil }
    static let pictured = allCases.filter { Skin.all[$0] != nil }
    var label: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .black: return "Black & grey"
        case .sepia: return "Sepia"
        case .mist: return "Mist"
        case .forest: return "Forest"
        case .night: return "Night blue"
        case .space: return "Space station"
        case .cockpit: return "Cockpit"
        case .observatory: return "Observatory"
        case .circuit: return "Circuit jungle"
        case .reactor: return "Control room"
        case .autumn: return "Autumn"
        case .wood: return "Old wood"
        case .blackhole: return "Black hole"
        case .coder: return "Night coder"
        case .rain: return "Rainy night"
        case .shuttle: return "Shuttle"
        case .shuttleDark: return "Shuttle dark"
        case .japan: return "Japan"
        case .japanNight: return "Japan night"
        }
    }
}

/// All the colours of one look.
struct Palette {
    let bg: UInt32, pane: UInt32, pane2: UInt32, rib: UInt32, line: UInt32
    let ink: UInt32, mute: UInt32, hov: UInt32, selb: UInt32
    let chipWhite: Bool, chipOpacity: Double
    /// the page when it has no colour of its own, and around the pages
    let paper: UInt32, desk: UInt32
    let scheme: ColorScheme

    static func of(_ m: ThemeMode) -> Palette {
        switch m {
        case .dark:   // the web app's night theme
            return Palette(bg: 0x050506, pane: 0x0e0e10, pane2: 0x121214, rib: 0x0b0b0d, line: 0x232326,
                           ink: 0xe9e9eb, mute: 0x8e8e94, hov: 0x1c1c1f, selb: 0x262629,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x101012, desk: 0x050506, scheme: .dark)
        case .black:  // like OneNote's dark mode: black pages, grey around them
            return Palette(bg: 0x000000, pane: 0x1f1f21, pane2: 0x262628, rib: 0x2c2c2e, line: 0x3a3a3c,
                           ink: 0xf2f2f2, mute: 0x9d9da3, hov: 0x38383b, selb: 0x414145,
                           chipWhite: true, chipOpacity: 0.10, paper: 0x000000, desk: 0x0c0c0d, scheme: .dark)
        case .light:
            return Palette(bg: 0xffffff, pane: 0xececef, pane2: 0xf5f5f7, rib: 0xf6f6f8, line: 0xd6d6db,
                           ink: 0x1d1d1f, mute: 0x6e6e73, hov: 0xe4e4e8, selb: 0xd9d9df,
                           chipWhite: false, chipOpacity: 0.05, paper: 0xffffff, desk: 0xe2e2e6, scheme: .light)
        case .sepia:  // warm paper, brown ink: like reading on a book page
            return Palette(bg: 0xf3ebd9, pane: 0xe8dec6, pane2: 0xeee5cf, rib: 0xf0e7d3, line: 0xd6c8a8,
                           ink: 0x3b3227, mute: 0x7c6f5f, hov: 0xe2d6bb, selb: 0xd9cbab,
                           chipWhite: false, chipOpacity: 0.06, paper: 0xf7f0df, desk: 0xe3d7bb, scheme: .light)
        case .mist:   // soft grey-blue, not as bright as white
            return Palette(bg: 0xedf0f3, pane: 0xe0e5ea, pane2: 0xe6eaee, rib: 0xe9edf1, line: 0xcdd4dc,
                           ink: 0x27313b, mute: 0x6a7581, hov: 0xd8dee5, selb: 0xcfd7df,
                           chipWhite: false, chipOpacity: 0.05, paper: 0xf2f4f6, desk: 0xdbe1e7, scheme: .light)
        case .forest: // dark green-grey
            return Palette(bg: 0x121815, pane: 0x19211d, pane2: 0x1d2621, rib: 0x161d19, line: 0x2b3631,
                           ink: 0xdde5df, mute: 0x8a9991, hov: 0x242e29, selb: 0x2d3933,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x17201b, desk: 0x0f1411, scheme: .dark)
        case .night:  // deep blue, softer than black
            return Palette(bg: 0x10151f, pane: 0x161e2d, pane2: 0x1a2334, rib: 0x141b28, line: 0x29344a,
                           ink: 0xdce3ee, mute: 0x8590a6, hov: 0x212b3f, selb: 0x29354d,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x141b28, desk: 0x0c111a, scheme: .dark)
        case .space:  // dark green screens in brown metal, cream letters
            return Palette(bg: 0x0a0e0c, pane: 0x0d120f, pane2: 0x141914, rib: 0x0b100d, line: 0x4a3626,
                           ink: 0xf4e6cf, mute: 0xa89a86, hov: 0x1f2019, selb: 0x33260f,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x071512, desk: 0x040d0b, scheme: .dark)
        case .cockpit:
            return Palette(bg: 0x120d0a, pane: 0x0d1512, pane2: 0x141c18, rib: 0x0d1512, line: 0x5a4236,
                           ink: 0xf4e2c8, mute: 0xab9a84, hov: 0x1f2722, selb: 0x3a240f,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x061712, desk: 0x040f0c, scheme: .dark)
        case .observatory:
            return Palette(bg: 0x0d0906, pane: 0x120d0a, pane2: 0x1a130e, rib: 0x100c0a, line: 0x4a3322,
                           ink: 0xf7ead2, mute: 0xab9b86, hov: 0x241a12, selb: 0x3a2412,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x0d0d0c, desk: 0x070605, scheme: .dark)
        case .circuit:
            return Palette(bg: 0x0b0e09, pane: 0x0d120d, pane2: 0x161b13, rib: 0x0d120d, line: 0x443f2c,
                           ink: 0xf2ead2, mute: 0xa39d86, hov: 0x20261a, selb: 0x3a3410,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x0b100f, desk: 0x060908, scheme: .dark)
        case .reactor:
            return Palette(bg: 0x10130f, pane: 0x121512, pane2: 0x1c201b, rib: 0x121512, line: 0x44483c,
                           ink: 0xeeece0, mute: 0xa3a494, hov: 0x262a22, selb: 0x38330f,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x0c110f, desk: 0x070a09, scheme: .dark)
        case .autumn:
            return Palette(bg: 0x100b0a, pane: 0x120d0c, pane2: 0x1d1410, rib: 0x120d0c, line: 0x4d3020,
                           ink: 0xf9e9d6, mute: 0xb09a86, hov: 0x261a13, selb: 0x40240f,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x0d0b0d, desk: 0x080607, scheme: .dark)
        case .wood:
            return Palette(bg: 0x120b06, pane: 0x1a1109, pane2: 0x20150b, rib: 0x130d08, line: 0x4a321a,
                           ink: 0xf8eed8, mute: 0xb5a184, hov: 0x2a1c0f, selb: 0x40290c,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x0b0a0a, desk: 0x070504, scheme: .dark)
        case .blackhole:
            return Palette(bg: 0x050509, pane: 0x08080f, pane2: 0x101019, rib: 0x08080f, line: 0x2c2c3a,
                           ink: 0xf0f0f6, mute: 0x9c9cae, hov: 0x1b1b27, selb: 0x20202e,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x06070f, desk: 0x040409, scheme: .dark)
        case .coder:
            return Palette(bg: 0x090c11, pane: 0x0b0e14, pane2: 0x141822, rib: 0x0b0e14, line: 0x2c313c,
                           ink: 0xf2efea, mute: 0x9da0aa, hov: 0x1c212c, selb: 0x37200f,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x0b0d13, desk: 0x07080c, scheme: .dark)
        case .rain:
            return Palette(bg: 0x080e0c, pane: 0x0a110f, pane2: 0x131b17, rib: 0x0a110f, line: 0x26352c,
                           ink: 0xecf1e6, mute: 0x97a598, hov: 0x1a2520, selb: 0x24331a,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x07100f, desk: 0x040a09, scheme: .dark)
        case .shuttle:
            return Palette(bg: 0x121315, pane: 0x141517, pane2: 0x1f2023, rib: 0x141517, line: 0x3a3b3f,
                           ink: 0xf6f6f7, mute: 0x9c9da2, hov: 0x26272b, selb: 0x2b2c30,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x0e0f11, desk: 0x08090a, scheme: .dark)
        case .shuttleDark:
            return Palette(bg: 0x060607, pane: 0x050506, pane2: 0x111113, rib: 0x050506, line: 0x2e2e31,
                           ink: 0xf6f6f7, mute: 0x98989d, hov: 0x1a1a1d, selb: 0x232326,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x060607, desk: 0x030303, scheme: .dark)
        case .japan:
            return Palette(bg: 0xecd5b1, pane: 0xeed9b8, pane2: 0xf2e2c6, rib: 0xf0dec0, line: 0xc9ab80,
                           ink: 0x2a1712, mute: 0x75593f, hov: 0xe4c9a0, selb: 0xe5b49a,
                           chipWhite: false, chipOpacity: 0.07, paper: 0x10222e, desk: 0xb99c74, scheme: .light)
        case .japanNight:
            return Palette(bg: 0x0c151c, pane: 0x101b24, pane2: 0x172530, rib: 0x101b24, line: 0x33434e,
                           ink: 0xf2e2c8, mute: 0x9fa3a0, hov: 0x1c2c38, selb: 0x3a1d20,
                           chipWhite: true, chipOpacity: 0.07, paper: 0x0d1a23, desk: 0x081118, scheme: .dark)
        }
    }
}

/// The chosen look and accent colour (kept in Settings). Views that use `Theme` follow changes at once.
@Observable
final class ThemeStore {
    static let shared = ThemeStore()

    static let accents: [(name: String, hex: String)] = [
        ("Gold", "#d4a72c"), ("Lavender", "#a58cf0"), ("Blue", "#4f8ff7"), ("Teal", "#2fb5b5"),
        ("Green", "#3fbf7f"), ("Orange", "#f08c3a"), ("Red", "#e5534b"), ("Pink", "#e46fb4"),
    ]

    private(set) var mode: ThemeMode
    private(set) var accentHex: String

    private init() {
        let d = UserDefaults.standard
        mode = ThemeMode(rawValue: d.string(forKey: "theme.mode") ?? "") ?? .dark
        accentHex = Self.accent(for: ThemeMode(rawValue: d.string(forKey: "theme.mode") ?? "") ?? .dark)
    }

    var palette: Palette { Palette.of(mode) }

    /// Every picture look keeps an accent of its own; the plain looks share one.
    private static func accentKey(_ m: ThemeMode) -> String { Skin.all[m] == nil ? "theme.accent" : "theme.accent." + m.rawValue }
    static func accent(for m: ThemeMode) -> String {
        UserDefaults.standard.string(forKey: accentKey(m)) ?? Skin.all[m]?.accent ?? "#d4a72c"
    }

    func setMode(_ m: ThemeMode) {
        mode = m
        accentHex = Self.accent(for: m)
        UserDefaults.standard.set(m.rawValue, forKey: "theme.mode")
    }
    func setAccent(_ hex: String) { accentHex = hex; UserDefaults.standard.set(hex, forKey: Self.accentKey(mode)) }
}

/// The colours views use; they follow the chosen look.
enum Theme {
    private static var p: Palette { ThemeStore.shared.palette }
    static var bg: Color { Color(rgb: p.bg) }
    static var pane: Color { Color(rgb: p.pane) }
    static var pane2: Color { Color(rgb: p.pane2) }
    static var rib: Color { Color(rgb: p.rib) }
    static var line: Color { Color(rgb: p.line) }
    static var ink: Color { Color(rgb: p.ink) }
    static var mute: Color { Color(rgb: p.mute) }
    static var hov: Color { Color(rgb: p.hov) }
    static var selb: Color { Color(rgb: p.selb) }
    static var chip: Color { (p.chipWhite ? Color.white : Color.black).opacity(p.chipOpacity) }
    static var accent: Color { Color(hex: ThemeStore.shared.accentHex) ?? Color(rgb: 0xd4a72c) }
    /// buttons in the headers, which can have a fill of their own
    static var headAccent: Color { Skin.now?.head.map { Color(rgb: $0.ink) } ?? accent }
    /// text on the accent colour: dark on light accents, white on dark ones
    static var onAccent: Color { Color(hex: ThemeStore.shared.accentHex).map { isLight($0) ? Color(rgb: 0x141416) : .white } ?? .black }

    /// the names of the open tab and of the others
    static var onTab: Color { Skin.now?.tab.map { Color(rgb: $0.ink) } ?? onAccent }
    static var offTab: Color { (Skin.now?.head.map { Color(rgb: $0.ink) } ?? ink).opacity(0.88) }

    static func isLight(_ c: Color) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.6
    }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat(rgb >> 16 & 0xff) / 255, green: CGFloat(rgb >> 8 & 0xff) / 255, blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
    }

    /// 0 black … 1 white
    var lightness: CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return (max(r, g, b) + min(r, g, b)) / 2
    }
}

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16 & 0xff) / 255, green: Double(rgb >> 8 & 0xff) / 255, blue: Double(rgb & 0xff) / 255)
    }

    /// `#rrggbb`
    init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(rgb: v)
    }

    /// `#rrggbb` of this colour
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        let digits = Array("0123456789abcdef")
        func two(_ v: CGFloat) -> String { let n = Int((min(max(v, 0), 1) * 255).rounded()); return String([digits[n / 16], digits[n % 16]]) }
        return "#" + two(r) + two(g) + two(b)
    }
}

// MARK: - icons

/// The white icon pictures, coloured like the web app: the colour fills the shape and the picture's shading
/// stays on top (multiply). The cover is shown as it is.
enum ShadowIcon: String {
    case bag = "IconBag", book = "IconBook", group = "IconGroup", section = "IconSection"
    case pen = "IconPen", highlighter = "IconHighlighter"
}

struct TintedIcon: View {
    let icon: ShadowIcon
    let color: Color
    var size: CGFloat = 28

    var body: some View {
        Image(icon.rawValue)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .colorMultiply(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension UIImage {
    /// The picture coloured by multiplying (for UIKit views such as the tool wheel).
    func multiplied(by color: UIColor) -> UIImage {
        let r = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = scale; return f }())
        return r.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            color.setFill()
            ctx.fill(rect)
            draw(in: rect, blendMode: .multiply, alpha: 1)
            draw(in: rect, blendMode: .destinationIn, alpha: 1)
        }
    }
}

// MARK: - shared state

/// Things several screens open: rename box, move sheet, settings, recycle bin.
@Observable
@MainActor
final class AppUI {
    var renaming: ShadowItemRef?
    var moving: ShadowItemRef?
    var showSettings = false
    var showBin = false
    /// "Open on the right": a page to show in split view
    var sideRequest: String?
    /// what is being dragged in the lists
    let drag = TreeDrag()
}

/// A small wrapper so sheets can be driven by an item id.
struct ShadowItemRef: Identifiable, Equatable {
    let id: String
}
