import SwiftUI

/// The web app's night theme.
enum Theme {
    static let bg = Color(rgb: 0x050506)
    static let pane = Color(rgb: 0x0e0e10)
    static let pane2 = Color(rgb: 0x121214)
    static let rib = Color(rgb: 0x0b0b0d)
    static let line = Color(rgb: 0x232326)
    static let ink = Color(rgb: 0xe9e9eb)
    static let mute = Color(rgb: 0x8e8e94)
    static let hov = Color(rgb: 0x1c1c1f)
    static let selb = Color(rgb: 0x262629)
    static let chip = Color.white.opacity(0.07)
    static let accent = Color(rgb: 0xd4a72c)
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
}

/// Things several screens open: rename box, move sheet, settings, recycle bin.
@Observable
@MainActor
final class AppUI {
    var renaming: ShadowItemRef?
    var moving: ShadowItemRef?
    var showSettings = false
    var showBin = false
}

/// A small wrapper so sheets can be driven by an item id.
struct ShadowItemRef: Identifiable, Equatable {
    let id: String
}
