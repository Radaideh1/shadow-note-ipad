import SwiftUI

/// The "Space station" look: worn metal with copper edges around every part, a planet and a dish on the moon.
/// The other looks draw nothing from here: each modifier leaves the view as it was.
enum Space {
    static var on: Bool { ThemeStore.shared.mode == .space }
    static let copper = Color(rgb: 0xb87446)
    static let copperLight = Color(rgb: 0xe0a070)
    static let copperDark = Color(rgb: 0x5a3822)
    static let screen = Color(rgb: 0x0b100d)
    static let teal = Color(rgb: 0x3f9a78)
    /// room between the metal's edge and a part
    static let gap: CGFloat = 5
    /// metal under the page (the home bar is there)
    static let sill: CGFloat = 24

    static var edge: LinearGradient {
        LinearGradient(colors: [copperLight, copper, copperDark, copper], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// A rectangle with its corners cut off; the left side can lean (the tools at the top right).
struct CutCorners: InsettableShape {
    var cut: CGFloat = 12
    var lean: CGFloat = 0
    var inset: CGFloat = 0

    func inset(by amount: CGFloat) -> CutCorners { var s = self; s.inset += amount; return s }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        guard r.width > 0, r.height > 0 else { return Path() }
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

/// Brown worn metal: a gradient with small scratches and grains, always the same ones.
struct MetalSheet: View {
    var body: some View {
        LinearGradient(colors: [Color(rgb: 0x3d2d22), Color(rgb: 0x2a1f19), Color(rgb: 0x33261d)], startPoint: .top, endPoint: .bottom)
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
                    ctx.fill(light, with: .color(Color(rgb: 0xc98a5c).opacity(0.35)))
                    ctx.fill(dark, with: .color(.black.opacity(0.4)))
                }
            }
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// What lies behind a pane: its colour, or metal in the space look.
struct PaneBack: View {
    let color: Color
    var body: some View {
        if Space.on { MetalSheet().ignoresSafeArea() } else { color.ignoresSafeArea() }
    }
}

private struct SpacePanel: ViewModifier {
    let cut: CGFloat
    let lean: CGFloat

    func body(content: Content) -> some View {
        let on = Space.on
        let shape = CutCorners(cut: cut, lean: lean)
        content
            .background { if on { shape.fill(Space.screen) } }
            .overlay {
                if on {
                    ZStack {
                        shape.strokeBorder(.black.opacity(0.55), lineWidth: 3.5)
                        shape.strokeBorder(Space.edge, lineWidth: 1.6)
                    }
                    .allowsHitTesting(false)
                }
            }
    }
}

/// The chosen row of a list: filled, and in the space look with a glowing edge.
struct ChosenRow: View {
    let on: Bool
    let radius: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        shape.fill(on ? Theme.selb : .clear)
            .overlay {
                if on && Space.on {
                    shape.strokeBorder(Theme.accent, lineWidth: 1.6)
                        .shadow(color: Theme.accent.opacity(0.7), radius: 5)
                }
            }
    }
}

extension View {
    /// In the space look: a dark screen with a copper edge and cut corners.
    func spacePanel(cut: CGFloat = 12, lean: CGFloat = 0) -> some View { modifier(SpacePanel(cut: cut, lean: lean)) }

    /// In the space look: room around it, where the metal shows.
    func spaceGap(_ edges: Edge.Set = .all) -> some View { padding(edges, Space.on ? Space.gap : 0) }
}

/// The strip under the book's name: a ringed planet and its light bars.
struct PlanetBanner: View {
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

/// The picture at the foot of the pages pane.
struct DishScene: View {
    var body: some View {
        Image("SpaceDish").resizable().interpolation(.high).scaledToFit()
            .padding(.top, 6)
            .frame(maxWidth: .infinity)
            .clipShape(CutCorners(cut: 12))
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// The frame over the edges of the page. It is drawn on top instead of cutting the page's view: cutting it would
/// make every pen stroke go through one more drawing step.
struct PageFrame: View {
    private let cut: CGFloat = 18

    var body: some View {
        ZStack {
            // metal in the four corners
            GeometryReader { g in
                Path { p in
                    let w = g.size.width, h = g.size.height
                    let corners: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(0, 0, cut, cut), (w, 0, -cut, cut), (w, h, -cut, -cut), (0, h, cut, -cut)]
                    for (x, y, dx, dy) in corners {
                        p.addLines([CGPoint(x: x, y: y), CGPoint(x: x + dx, y: y), CGPoint(x: x, y: y + dy)])
                        p.closeSubpath()
                    }
                }
                .fill(Color(rgb: 0x33261d))
            }
            CutCorners(cut: cut).strokeBorder(.black.opacity(0.6), lineWidth: 4)
            CutCorners(cut: cut).strokeBorder(Space.edge, lineWidth: 1.8)
            CutCorners(cut: cut + 2, inset: 5).stroke(Space.teal.opacity(0.75), lineWidth: 1)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
