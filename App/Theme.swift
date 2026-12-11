import SwiftUI
import UIKit

// MARK: - themes

/// The three looks you can choose in Settings.
enum ThemeMode: String, CaseIterable, Identifiable {
    case light, dark, black
    var id: String { rawValue }
    var label: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .black: return "Black & grey"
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
        accentHex = d.string(forKey: "theme.accent") ?? "#d4a72c"
    }

    var palette: Palette { Palette.of(mode) }

    func setMode(_ m: ThemeMode) { mode = m; UserDefaults.standard.set(m.rawValue, forKey: "theme.mode") }
    func setAccent(_ hex: String) { accentHex = hex; UserDefaults.standard.set(hex, forKey: "theme.accent") }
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
    /// text on the accent colour: dark on light accents, white on dark ones
    static var onAccent: Color { Color(hex: ThemeStore.shared.accentHex).map { isLight($0) ? Color(rgb: 0x141416) : .white } ?? .black }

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
}

/// A small wrapper so sheets can be driven by an item id.
struct ShadowItemRef: Identifiable, Equatable {
    let id: String
}
