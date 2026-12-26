import SwiftUI
import ShadowCore

/// The Table tab: there while the cursor is in a table.
struct TableTab: View {
    @Environment(Editor.self) private var editor
    @State private var shading = false

    private func run(_ c: HTMLTable.Command) { editor.format(.table(c)) }

    var body: some View {
        let t = editor.text.table ?? TableState()
        Menu {
            Button("Table") { editor.format(.select(.table)) }
            Button("Row") { editor.format(.select(.row)) }
            Button("Column") { editor.format(.select(.column)) }
            Button("Cell") { editor.format(.select(.cell)) }
        } label: { RibbonFace(symbol: "rectangle.dashed", label: "Select", showsLabel: true) }
        .accessibilityLabel("Select")
        Menu {
            Button { run(.deleteRows) } label: { Label("Delete rows", systemImage: "minus.rectangle") }
            Button { run(.deleteColumns) } label: { Label("Delete columns", systemImage: "minus.rectangle.portrait") }
            Button(role: .destructive) { editor.format(.deleteTable) } label: { Label("Delete table", systemImage: "trash") }
        } label: { RibbonFace(symbol: "trash", label: "Delete", showsLabel: true) }
        .accessibilityLabel("Delete cells")
        Sep()
        RibbonButton("Row above", symbol: "arrow.up.to.line") { run(.rowAbove) }
        RibbonButton("Row below", symbol: "arrow.down.to.line") { run(.rowBelow) }
        RibbonButton("Column left", symbol: "arrow.left.to.line") { run(.columnLeft) }
        RibbonButton("Column right", symbol: "arrow.right.to.line") { run(.columnRight) }
        Sep()
        RibbonButton("Merge", symbol: "arrow.triangle.merge", showsLabel: true) { run(.merge) }
            .disabled(!t.several).opacity(t.several ? 1 : 0.4)
        RibbonButton("Split", symbol: "square.split.2x1", showsLabel: true) { run(.split) }
        Sep()
        RibbonToggle("Header row", symbol: "tablecells.badge.ellipsis", showsLabel: true, isOn: Binding(get: { t.head }, set: { _ in run(.head) }))
        RibbonToggle("Hide borders", symbol: "squareshape.split.2x2.dotted", showsLabel: true, isOn: Binding(get: { t.plain }, set: { _ in run(.borders) }))
        Button { shading = true } label: {
            ColourFace(glyph: Image(systemName: "paintbrush.pointed").font(.system(size: 16)),
                       bar: t.shade.flatMap(RichText.color(hex:)).map { Color(uiColor: $0) } ?? Theme.line)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Shading")
        .popover(isPresented: $shading) { ShadingGrid(current: t.shade) { run(.shade($0)) } }
        Sep()
        AlignButtons()
        Sep()
        RibbonToggle("First column at the right", symbol: "arrow.left.arrow.right", isOn: Binding(get: { t.rtl }, set: { _ in run(.turn) }))
        Menu {
            Button("Columns of the same width") { run(.even) }
            Button("As wide as the words need") { run(.fit) }
        } label: { RibbonFace(symbol: "arrow.left.and.right.square", label: "Columns", showsLabel: true) }
        .accessibilityLabel("Columns")
    }
}

/// Left, centre, right (on Home and on Table). Tapping the one that is on goes back to "by the direction".
struct AlignButtons: View {
    @Environment(Editor.self) private var editor

    var body: some View {
        ForEach([("left", "Align left", "text.alignleft"), ("center", "Centre", "text.aligncenter"), ("right", "Align right", "text.alignright")], id: \.0) { a in
            RibbonToggle(a.1, symbol: a.2, isOn: Binding(get: { editor.text.align == a.0 }, set: { on in editor.format(.align(on ? a.0 : nil)) }))
        }
    }
}

/// Nine colours in two strengths, see-through so the words can be read on light and dark pages.
private struct ShadingGrid: View {
    let current: String?
    let pick: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var own = Color(.sRGB, red: 0.31, green: 0.56, blue: 0.97, opacity: 0.3)
    static let colours: [(Int, Int, Int)] = [(0x4f, 0x8f, 0xf7), (0x2f, 0xb5, 0xb5), (0x3f, 0xbf, 0x7f), (0xe3, 0xb3, 0x41), (0xf0, 0x88, 0x3e),
                                             (0xe5, 0x53, 0x4b), (0xec, 0x6c, 0xb9), (0x98, 0x6e, 0xe2), (0x8b, 0x94, 0x9e)]

    static func css(_ c: (Int, Int, Int), _ alpha: Double) -> String { "rgba(\(c.0),\(c.1),\(c.2),\(String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), alpha)))" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Shading").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.mute)
            ForEach([60.0, 115.0], id: \.self) { a in
                HStack(spacing: 4) {
                    ForEach(Self.colours.indices, id: \.self) { i in
                        let css = Self.css(Self.colours[i], a / 255)
                        Button { pick(css); dismiss() } label: {
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color(uiColor: RichText.color(hex: css) ?? .clear))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(current == css ? Theme.accent : Theme.line, lineWidth: current == css ? 2.5 : 1))
                                .frame(width: 32, height: 32).frame(width: 38, height: 40)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Shade \(i + 1)\(a > 100 ? " strong" : "")")
                    }
                }
            }
            HStack {
                Button { pick(nil); dismiss() } label: { Label("No shading", systemImage: "nosign") }
                Spacer()
                ColorPicker("Other colour", selection: $own).fixedSize()
                    .onChange(of: own) { _, c in
                        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                        guard UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
                        func n(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
                        pick(Self.css((n(r), n(g), n(b)), Double(a)))
                    }
            }
            .font(.system(size: 14))
        }
        .padding(16)
        .presentationCompactAdaptation(.popover)
    }
}

/// Insert › Table: drag over the squares, or tap one.
struct TableSizePicker: View {
    let pick: (Int, Int) -> Void
    @State private var size = (rows: 0, cols: 0)
    private let rows = 8, cols = 10, side: CGFloat = 30

    var body: some View {
        VStack(spacing: 10) {
            Text(size.rows > 0 ? "\(size.cols) × \(size.rows)" : "Columns × rows").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.mute)
            VStack(spacing: 0) {
                ForEach(1...rows, id: \.self) { r in
                    HStack(spacing: 0) {
                        ForEach(1...cols, id: \.self) { c in
                            let on = r <= size.rows && c <= size.cols
                            RoundedRectangle(cornerRadius: 3)
                                .fill(on ? Theme.accent.opacity(0.35) : Color.clear)
                                .overlay(RoundedRectangle(cornerRadius: 3).stroke(on ? Theme.accent : Theme.line))
                                .padding(2)
                                .frame(width: side, height: side)
                                .accessibilityElement()
                                .accessibilityLabel("\(c) by \(r)")
                                .accessibilityAddTraits(.isButton)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { size = at($0.location) }
                .onEnded { let s = at($0.location); pick(s.rows, s.cols) })
        }
        .padding(16)
        .presentationCompactAdaptation(.popover)
    }

    private func at(_ p: CGPoint) -> (rows: Int, cols: Int) {
        (min(max(Int(p.y / side) + 1, 1), rows), min(max(Int(p.x / side) + 1, 1), cols))
    }
}
