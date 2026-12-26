import SwiftUI

/// How a "picture" look dresses the app: the wall behind everything, the frames of its parts, and its pictures.
/// The plain looks have none: each modifier below then leaves the view as it was.
struct Skin {
    /// the accent colour this look starts with
    var accent = "#f29a35"
    /// the wall, from top to bottom, and the colour of its grains
    var wall: [UInt32]
    var grain: UInt32 = 0xc98a5c
    /// the name its pictures share: Skin<Top|Banner|Foot><art>
    var art = ""
    var top = true, banner = true, foot = true
    /// the scene stands below the + buttons (else above them)
    var footBelow = false
    /// what stays when the scene is higher than its room
    var footAnchor: Alignment = .bottom
    /// a picture for the whole side pane
    var wallImage: String?
    /// the book's name on the banner, in this colour
    var bannerInk: UInt32?
    /// frames around every part (else the parts lie on the wall with thin lines between them)
    var boxed = true
    var fill: UInt32
    var edge: [UInt32]
    var line: CGFloat = 1.6
    /// corners: cut off, or round
    var cut: CGFloat = 0, round: CGFloat = 0
    /// a thin line inside the page's frame
    var inner: UInt32?
    /// rule lines of pages without a line colour or page colour of their own
    var rule: (UInt32, Double)
    /// the headers' own fill and ink, when they differ from the lists
    var head: (fill: UInt32, ink: UInt32)?
    /// the open tab's own colours
    var tab: (fill: UInt32, ink: UInt32)?

    static var now: Skin? { all[ThemeStore.shared.mode] }
    static var on: Bool { now != nil }
    static var boxed: Bool { now?.boxed ?? false }

    /// room between the wall's edge and a part
    static var gap: CGFloat { boxed ? 5 : 0 }
    /// the wall under the page (the home bar is there)
    static let sill: CGFloat = 24

    var edgeFill: LinearGradient {
        LinearGradient(colors: edge.map { Color(rgb: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    func shape(_ scale: CGFloat = 1, lean: CGFloat = 0) -> PanelShape { PanelShape(cut: cut * scale, round: round * scale, lean: cut > 0 ? lean : 0) }

    private static let copper: [UInt32] = [0xe0a070, 0xb87446, 0x5a3822, 0xb87446]

    // (one statement each: as one big literal the compiler gives up on it)
    static let all: [ThemeMode: Skin] = {
        var d: [ThemeMode: Skin] = [:]
        d[.space] = Skin(wall: [0x3d2d22, 0x2a1f19, 0x33261d], top: false, footBelow: true,
                     fill: 0x0b100d, edge: copper, cut: 12, inner: 0x3f9a78, rule: (0x409978, 0.38))
        d[.observatory] = Skin(accent: "#f5c56b", wall: [0x1c120b, 0x120c08, 0x1d120a], grain: 0x9a6a3a, art: "Observatory",
                           fill: 0x100c0a, edge: [0xa86f3c, 0x5f3d22, 0x3a2516, 0x8a5a30], round: 12, rule: (0x8a8a80, 0.20))
        d[.circuit] = Skin(accent: "#f2c531", wall: [0x1a1f12, 0x12160d, 0x1b1d10], grain: 0x8a7a35, art: "Circuit",
                       fill: 0x0d120d, edge: [0x857a5c, 0x4c4635, 0x2f2c22, 0x6d6246], line: 2.2, cut: 8, rule: (0x7a8f78, 0.22))
        d[.reactor] = Skin(accent: "#e0b93a", wall: [0x32362f, 0x22261f, 0x2b2c24], grain: 0x8a5a35, art: "Reactor",
                       fill: 0x121512, edge: [0x8b8d7a, 0x55584b, 0x33352c, 0x6f6a52], line: 2.4, round: 10, rule: (0x7a8f78, 0.22))
        d[.autumn] = Skin(accent: "#f7a94f", wall: [0x1d120e, 0x140d0b, 0x24150c], grain: 0xb06a2c, art: "Autumn", footAnchor: .top,
                      fill: 0x120d0c, edge: [0xe08a35, 0x7a451c, 0x4a2a14, 0xc9772c], line: 1.3, round: 12, rule: (0x9a8a7a, 0.20))
        d[.wood] = Skin(accent: "#f0b437", wall: [0x2a1a0c, 0x1a1008, 0x21140a], grain: 0x8a5a24, art: "Wood", banner: false, foot: false,
                    wallImage: "SkinWallWood", boxed: false,
                    fill: 0x130d08, edge: [0x8a5c28, 0x4a3016, 0x6d4820], line: 2, round: 14, rule: (0x9a8f80, 0.20))
        d[.cockpit] = Skin(accent: "#ffa63d", wall: [0x5a4034, 0x402c24, 0x4b342a], grain: 0xc08a68, art: "Cockpit", top: false, footBelow: true,
                       fill: 0x0d1512, edge: [0xc08a68, 0x7d5642, 0x40291f, 0x9a6b52], line: 2.6, cut: 14, inner: 0x63c795, rule: (0x409978, 0.36))
        d[.blackhole] = Skin(accent: "#dcdce8", wall: [0x08080f, 0x07070d, 0x050509], grain: 0xb8b8d8, art: "BlackHole", footAnchor: .center, boxed: false,
                         fill: 0x08080f, edge: [0x9a9aae, 0x55556a, 0x9a9aae], line: 1, round: 18, rule: (0x5a6a9a, 0.26))
        d[.coder] = Skin(accent: "#ff8a2a", wall: [0x0f141c, 0x0a0d13, 0x150e0a], grain: 0x3a4a60, art: "Coder",
                     fill: 0x0b0e14, edge: [0x5a4030, 0x2a2c36, 0x23252e, 0x7a4a28], line: 1.1, cut: 10, inner: 0x8a6a50, rule: (0x7a86a0, 0.20))
        d[.rain] = Skin(accent: "#a3c25c", wall: [0x0c1412, 0x090f0d, 0x0d1310], grain: 0x4a6a5a, art: "Rain", footBelow: true,
                    fill: 0x0a110f, edge: [0x4c6a48, 0x26352a, 0x1c2820, 0x3f5a3c], line: 1.1, round: 10, inner: 0x4f7a4a, rule: (0x5a8a70, 0.24))
        d[.shuttle] = Skin(accent: "#ffffff", wall: [0x2a2b2e, 0x1b1c1e, 0x232427], grain: 0xb0b0b4, art: "Shuttle", top: false, footBelow: true, bannerInk: 0x141416,
                       fill: 0x141517, edge: [0xffffff, 0xd8d8da, 0xf4f4f4], line: 3.4, cut: 12, rule: (0x9a9aa0, 0.24),
                       head: (0xeeeeef, 0x141416), tab: (0x141416, 0xffffff))
        d[.shuttleDark] = Skin(accent: "#ffffff", wall: [0x141415, 0x0c0c0d, 0x101011], grain: 0x707074, art: "ShuttleDark", top: false, footBelow: true, bannerInk: 0xffffff,
                           fill: 0x050506, edge: [0xc8c8cc, 0x6a6a6e, 0x3a3a3d, 0x9a9a9e], line: 1.3, cut: 12, inner: 0xd8d8dc, rule: (0x9a9aa0, 0.22))
        d[.japan] = Skin(accent: "#8c2323", wall: [0xeed9b8, 0xecd5b1, 0xead2ac], grain: 0xc9a878, art: "Japan", boxed: false,
                     fill: 0xf0dec0, edge: [0xb58e62, 0x8c2323, 0xb58e62], line: 1.2, rule: (0x6f93a8, 0.30))
        d[.japanNight] = Skin(accent: "#e8604f", wall: [0x101b24, 0x0e1820, 0x0d161d], grain: 0x3c5666, art: "JapanNight", boxed: false,
                          fill: 0x101b24, edge: [0x5a4a42, 0xa8493f, 0x5a4a42], line: 1.1, rule: (0x5a7f98, 0.30))
        return d
    }()
}

/// A rectangle with its corners cut off or round; the left side can lean (the tools at the top right).
struct PanelShape: InsettableShape {
    var cut: CGFloat = 0
    var round: CGFloat = 0
    var lean: CGFloat = 0
    var inset: CGFloat = 0

    func inset(by amount: CGFloat) -> PanelShape { var s = self; s.inset += amount; return s }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        guard r.width > 0, r.height > 0 else { return Path() }
        if cut <= 0 { return Path(roundedRect: r, cornerRadius: max(0, min(round - inset, r.width / 2, r.height / 2)), style: .continuous) }
        let c = max(0, min(cut - inset * 0.4, r.width / 2, r.height / 2)), l = min(lean, r.width / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + (l > 0 ? l : c), y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + c))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY))
        if l > 0 {
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        } else {
            p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY - c))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        }
        p.closeSubpath()
        return p
    }
}

// MARK: - walls

/// The wall: a gradient with small scratches and grains, always the same ones.
struct WallSheet: View {
    let skin: Skin

    var body: some View {
        LinearGradient(colors: skin.wall.map { Color(rgb: $0) }, startPoint: .top, endPoint: .bottom)
            .overlay {
                Canvas { ctx, size in
                    var seed: UInt64 = 7
                    func next() -> CGFloat {
                        seed = seed &* 6364136223846793005 &+ 1442695040888963407
                        return CGFloat(seed >> 40) / CGFloat(1 << 24)
                    }
                    var light = Path(), dark = Path()
                    let n = min(900, Int(size.width * size.height / 260))
                    for i in 0..<max(n, 0) {
                        let r = CGRect(x: next() * size.width, y: next() * size.height, width: 0.5 + next() * 1.6, height: 0.5 + next() * 0.9)
                        if i % 3 == 0 { light.addRect(r) } else { dark.addRect(r) }
                    }
                    ctx.fill(light, with: .color(Color(rgb: skin.grain).opacity(0.35)))
                    ctx.fill(dark, with: .color(.black.opacity(0.22)))
                }
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// A picture that fills its place and never makes it bigger.
private struct FillPicture: View {
    let name: String
    var anchor: Alignment = .center

    var body: some View {
        Color.clear
            .overlay(alignment: anchor) { Image(name).resizable().interpolation(.high).scaledToFill() }
            .clipped()
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// What lies behind a pane: its colour, or the look's wall.
struct PaneBack: View {
    let color: Color
    /// the side panes can have a picture of their own
    var side = false

    var body: some View {
        if let s = Skin.now {
            if side, let w = s.wallImage {
                FillPicture(name: w).overlay(Color.black.opacity(0.3)).ignoresSafeArea()
            } else {
                WallSheet(skin: s).ignoresSafeArea()
            }
        } else {
            color.ignoresSafeArea()
        }
    }
}

/// Behind the book's name and the tabs: the look's sky, darker towards the tools.
struct TopBack: View {
    var body: some View {
        if let s = Skin.now, s.top {
            FillPicture(name: "SkinTop" + s.art, anchor: .top)
                .overlay {
                    LinearGradient(colors: [Color(rgb: s.wall[0]).opacity(0), Color(rgb: s.wall[0]).opacity(0.75)], startPoint: .center, endPoint: .bottom)
                }
                .ignoresSafeArea()
        } else {
            PaneBack(color: Theme.rib)
        }
    }
}

// MARK: - parts

enum SkinPart {
    /// a header, the lists, the ribbon, a small panel in the top bar, a picture
    case head, list, tools, chip, art
}

private struct SkinPanel: ViewModifier {
    let part: SkinPart
    let lean: CGFloat

    func body(content: Content) -> some View {
        let skin = Skin.now
        let shape = (skin ?? Skin(wall: [], fill: 0, edge: [], rule: (0, 0))).shape(part == .chip ? 0.8 : 1, lean: lean)
        let head = (part == .head || (part == .chip && lean == 0)) ? skin?.head : nil
        content
            .foregroundStyle(head.map { Color(rgb: $0.ink) } ?? Theme.ink)
            .background {
                if let skin {
                    if skin.boxed {
                        shape.fill(Color(rgb: head?.fill ?? skin.fill))
                    } else if part == .tools {
                        Color(rgb: skin.fill).opacity(0.85)
                    } else if part == .chip {
                        RoundedRectangle(cornerRadius: 12).fill(Color(rgb: skin.fill).opacity(0.55))
                    }
                }
            }
            .overlay {
                if let skin, skin.boxed {
                    ZStack {
                        shape.strokeBorder(.black.opacity(0.5), lineWidth: skin.line + 1.8)
                        shape.strokeBorder(skin.edgeFill, lineWidth: skin.line)
                    }
                    .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    /// In a picture look: this part's fill and frame.
    func skinPanel(_ part: SkinPart, lean: CGFloat = 0) -> some View { modifier(SkinPanel(part: part, lean: lean)) }

    /// In a picture look: room around it, where the wall shows.
    func skinGap(_ edges: Edge.Set = .all) -> some View { padding(edges, Skin.gap) }
}

/// The line between two parts; looks with frames need none.
struct PartLine: View {
    var body: some View { if !Skin.boxed { Divider().overlay(Theme.line) } }
}

/// The chosen row of a list: filled, and in a picture look with a glowing edge.
struct ChosenRow: View {
    let on: Bool
    let radius: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        shape.fill(on ? Theme.selb : .clear)
            .overlay {
                if on && Skin.on {
                    shape.strokeBorder(Theme.accent, lineWidth: 1.6)
                        .shadow(color: Theme.accent.opacity(0.55), radius: 5)
                }
            }
    }
}

/// Behind the name of the open tab: the accent, lit up in a picture look.
struct TabBack: View {
    let on: Bool
    var body: some View {
        if on, let s = Skin.now {
            let c = s.tab.map { Color(rgb: $0.fill) } ?? Theme.accent
            RoundedRectangle(cornerRadius: s.cut > 0 ? 10 : 18).fill(c)
                .overlay(RoundedRectangle(cornerRadius: s.cut > 0 ? 10 : 18).fill(LinearGradient(colors: [.white.opacity(0.12), .black.opacity(0.16)], startPoint: .top, endPoint: .bottom)))
                .shadow(color: c.opacity(0.55), radius: 6)
        } else {
            Capsule().fill(on ? Theme.accent : .clear)
        }
    }
}

/// Behind the row of tabs.
struct TabsBack: View {
    var body: some View {
        if let s = Skin.now {
            Capsule().fill(Color(rgb: s.head?.fill ?? s.fill).opacity(s.boxed ? 1 : 0.88))
                .overlay(Capsule().strokeBorder(s.edgeFill, lineWidth: min(s.line, 1.8)))
        } else {
            Capsule().fill(Theme.chip)
        }
    }
}

// MARK: - pictures

/// The strip under the book's name.
struct SkinBanner: View {
    let title: String

    var body: some View {
        if let s = Skin.now, s.banner {
            if s.art.isEmpty {
                PlanetBanner().skinPanel(.art)
            } else {
                let name = "SkinBanner" + s.art
                FillPicture(name: name)
                    .frame(height: min(92, SkinFoot.height(name)))
                    .overlay(alignment: .trailing) {
                        if let ink = s.bannerInk {
                            Text(title).font(.system(size: 15, weight: .heavy)).italic().foregroundStyle(Color(rgb: ink))
                                .lineLimit(1).minimumScaleFactor(0.6)
                                .frame(width: 128, alignment: .leading).padding(.trailing, 14).offset(y: -4)
                                .accessibilityHidden(true)
                        }
                    }
                    .clipShape(s.shape())
                    .skinPanel(.art)
            }
        }
    }
}

/// The scene at the foot of the pages pane.
struct SkinFoot: View {
    /// how high the whole pane is
    let room: CGFloat

    /// the picture's height when it is as wide as the pane
    static func height(_ name: String) -> CGFloat {
        guard let s = UIImage(named: name)?.size, s.width > 0 else { return 60 }
        return 268 * s.height / s.width
    }

    var body: some View {
        if let s = Skin.now, s.foot, room > 640 {
            let name = s.art.isEmpty ? "SpaceDish" : "SkinFoot" + s.art
            FillPicture(name: name, anchor: s.footAnchor)
                .frame(height: min(Self.height(name), room * 0.32))
                .overlay(alignment: .top) {
                    // no hard edge where the scene meets the list
                    if !s.boxed { LinearGradient(colors: [Color(rgb: s.wall[1]), Color(rgb: s.wall[1]).opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 36) }
                }
                .clipShape(s.shape())
                .skinPanel(.art)
        }
    }
}

private struct PlanetBanner: View {
    var body: some View {
        HStack(spacing: 2) {
            Image("SpacePlanet").resizable().interpolation(.high).scaledToFit().frame(width: 72, height: 46)
            VStack(spacing: 4) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 5) {
                        LeaningBar().fill(Color(rgb: 0x8a4f1c)).frame(width: 46)
                        LeaningBar().fill(LinearGradient(colors: [Color(rgb: 0xf09a35), Color(rgb: 0xa35a1c)], startPoint: .leading, endPoint: .trailing))
                    }
                    .frame(height: 8)
                    .padding(.leading, row == 0 ? 7 : 0)
                }
            }
        }
        .padding(.leading, 10).padding(.trailing, 12)
        .frame(height: 54)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct LeaningBar: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.addLines([CGPoint(x: r.minX + 6, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX - 6, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)])
        p.closeSubpath()
        return p
    }
}

/// The frame over the edges of the page. It is drawn on top instead of cutting the page's view: cutting it would
/// make every pen stroke go through one more drawing step.
struct PageFrame: View {
    let skin: Skin

    var body: some View {
        let shape = skin.shape(1.5)
        ZStack {
            // the wall in the four corners
            CornerFill(shape: shape).fill(Color(rgb: skin.wall[1]), style: FillStyle(eoFill: true))
            shape.strokeBorder(.black.opacity(0.55), lineWidth: skin.line + 2.2)
            shape.strokeBorder(skin.edgeFill, lineWidth: skin.line)
            if let c = skin.inner { shape.inset(by: skin.line + 3.5).stroke(Color(rgb: c).opacity(0.75), lineWidth: 1) }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct CornerFill: Shape {
    let shape: PanelShape
    func path(in rect: CGRect) -> Path {
        var p = Path(rect)
        p.addPath(shape.path(in: rect))
        return p
    }
}
