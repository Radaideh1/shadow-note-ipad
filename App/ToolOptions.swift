import SwiftUI
import ShadowCore

/// Tap the eraser again: stroke or point eraser, erase everything, and scribble-to-erase on or off.
struct EraserOptions: View {
    @Environment(Editor.self) private var editor
    @Environment(\.dismiss) private var dismiss
    @State private var confirmAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Eraser").font(.headline)
            Picker("Eraser type", selection: Binding(get: { editor.pointEraser }, set: { editor.setPointEraser($0) })) {
                Text("Whole stroke").tag(false)
                Text("Part of a stroke").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Eraser type")

            Toggle(isOn: Binding(get: { editor.scribble }, set: { editor.setScribble($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Scribble to erase")
                    Text("Scribble quickly over writing with the pen and it disappears.")
                        .font(.caption).foregroundStyle(Theme.mute)
                }
            }
            .accessibilityLabel("Scribble to erase")

            Divider()
            Button(role: .destructive) { confirmAll = true } label: {
                Label("Erase everything on this page", systemImage: "trash")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityLabel("Erase everything on this page")
            .confirmationDialog("Erase all the ink on this page?", isPresented: $confirmAll, titleVisibility: .visible) {
                Button("Erase all ink", role: .destructive) {
                    editor.eraseAll()
                    dismiss()
                }
            } message: {
                Text("Text, pictures and PDF pages stay. You can bring the ink back with Undo.")
            }
        }
        .padding(18)
        .frame(width: 330)
        .presentationCompactAdaptation(.popover)
    }
}

/// Tap Shape again: which shape to draw.
struct ShapeOptions: View {
    @Environment(Editor.self) private var editor
    @Environment(\.dismiss) private var dismiss

    private let choices: [(InkShapes.Shape, String, String)] = [
        (.line, "Line", "line.diagonal"), (.arrow, "Arrow", "arrow.up.right"),
        (.rectangle, "Rectangle", "rectangle"), (.ellipse, "Circle", "circle"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Shape").font(.headline)
            HStack(spacing: 8) {
                ForEach(choices, id: \.1) { c in
                    Button {
                        editor.setShape(c.0)
                        dismiss()
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: c.2).font(.system(size: 22))
                            Text(c.1).font(.caption)
                        }
                        .frame(width: 66, height: 60)
                        .background(RoundedRectangle(cornerRadius: 9).fill(editor.shape == c.0 ? Theme.selb : Theme.pane2))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(editor.shape == c.0 ? Theme.accent : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.1)
                }
            }
            Text("Drag on the page with the pen. The colour is your last pen; hold the pen still to switch it from the wheel.")
                .font(.caption).foregroundStyle(Theme.mute)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(width: 330)
        .presentationCompactAdaptation(.popover)
    }
}

/// Tap a pen you already hold: its colour, thickness and type.
struct PenEditor: View {
    @Environment(Editor.self) private var editor
    @Environment(\.dismiss) private var dismiss
    let penId: String

    private let inkColors = ["auto", "#e5534b", "#f08c3a", "#e8c547", "#3fbf7f", "#2fb5b5", "#4f8ff7", "#986ee2", "#e46fb4", "#8e8e94"]
    private let markColors = ["#ffe14d", "#7dff9a", "#6fd3ff", "#ff9ad5", "#ffa94d", "#c9a2ff"]

    var body: some View {
        if let pen = editor.pen(penId) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(editor.name(of: pen)).font(.headline)
                    Spacer()
                    Picker("Type", selection: Binding(get: { pen.highlighter }, set: { h in
                        var p = pen; p.highlighter = h
                        p.width = PenSizes.of(highlighter: h)[2]
                        if h && p.color == "auto" { p.color = "#ffe14d" }
                        editor.update(p)
                    })) {
                        Text("Pen").tag(false)
                        Text("Highlighter").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 8), count: 6), spacing: 8) {
                    ForEach(pen.highlighter ? markColors : inkColors, id: \.self) { c in
                        Button { var p = pen; p.color = c; editor.update(p) } label: {
                            ZStack {
                                Circle().fill(c == "auto" ? Color(white: 0.95) : (Color(hex: c) ?? .white))
                                if c == "auto" { Text("A").font(.caption.bold()).foregroundStyle(.black) }
                            }
                            .frame(width: 30, height: 30)
                            .overlay(Circle().stroke(pen.color == c ? Theme.accent : Theme.line, lineWidth: pen.color == c ? 2.5 : 1).padding(-3))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(c == "auto" ? "Paper ink colour" : c)
                    }
                    ColorPicker("Custom colour", selection: Binding(get: {
                        Color(hex: pen.color) ?? .white
                    }, set: { col in
                        var p = pen; p.color = hexString(col); editor.update(p)
                    }), supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 30, height: 30)
                }
                Text("A = follows the page: light ink on dark pages, dark ink on light pages.")
                    .font(.caption).foregroundStyle(Theme.mute)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Thickness").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.mute)
                    let sizes = PenSizes.of(highlighter: pen.highlighter)
                    let picked = PenSizes.nearest(pen.width, in: sizes)
                    HStack(spacing: 6) {
                        ForEach(sizes.indices, id: \.self) { i in
                            let w = sizes[i]
                            Button { var p = pen; p.width = w; editor.update(p) } label: {
                                Squiggle()
                                    .stroke((pen.color == "auto" ? Color(white: 0.92) : (Color(hex: pen.color) ?? .white)).opacity(pen.highlighter ? 0.6 : 1),
                                            style: StrokeStyle(lineWidth: pen.highlighter ? w * 0.6 : w, lineCap: .round, lineJoin: .round))
                                    .padding(.horizontal, 11)
                                    .frame(width: 46, height: 46)
                                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(rgb: 0x1b1b1f)))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12)
                                        .stroke(picked == w ? Theme.ink.opacity(0.85) : Theme.line, lineWidth: picked == w ? 2 : 1))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Size \(i + 1)")
                            .accessibilityAddTraits(picked == w ? .isSelected : [])
                        }
                    }
                }

                HStack {
                    Text("Hold a pen in the toolbar and slide it to move it. The first 6 are in the wheel.")
                        .font(.caption).foregroundStyle(Theme.mute)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(role: .destructive) {
                        editor.deletePen(pen.id)
                        dismiss()
                    } label: { Label("Delete", systemImage: "trash") }
                    .disabled(editor.pens.count <= 1)
                }
            }
            .padding(18)
            .frame(width: 340)
            .presentationCompactAdaptation(.popover)
        }
    }

    private func hexString(_ c: Color) -> String {
        let u = UIColor(c)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        u.getRed(&r, green: &g, blue: &b, alpha: &a)
        func two(_ v: CGFloat) -> String {
            let n = Int((min(max(v, 0), 1) * 255).rounded())
            let digits = Array("0123456789abcdef")
            return String([digits[n / 16], digits[n % 16]])
        }
        return "#" + two(r) + two(g) + two(b)
    }
}


// MARK: - paper

/// Tap Rule lines: line and grid styles as small pictures, line colour, margin, A4 guides, and a default for new pages.
struct RulesPopover: View {
    @Environment(Editor.self) private var editor
    @Environment(LibraryModel.self) private var model
    @State private var savedDefault = false

    private let lines = ["none", "lines-narrow", "lines-college", "lines-standard", "lines-wide"]
    private let grids = ["grid-small", "grid-medium", "grid-large", "dots"]
    private let colours = ["blue", "gray", "green", "red", "purple"]
    private let names = ["none": "No lines", "lines-narrow": "Narrow lines", "lines-college": "College lines", "lines-standard": "Standard lines",
                         "lines-wide": "Wide lines", "grid-small": "Small grid", "grid-medium": "Medium grid", "grid-large": "Large grid", "dots": "Dot grid"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            label("Rule lines")
            HStack(spacing: 8) { ForEach(lines, id: \.self) { thumb($0) } }
            label("Grid lines")
            HStack(spacing: 8) { ForEach(grids, id: \.self) { thumb($0) } }
            label("Line colour")
            HStack(spacing: 12) {
                ForEach(colours, id: \.self) { c in
                    let (r, g, b, _) = Paper.ruleColor(c)
                    Button { editor.setPaper("color", .string(c)) } label: {
                        Circle().fill(Color(red: r, green: g, blue: b)).frame(width: 34, height: 34)
                            .overlay(Circle().stroke(Theme.ink, lineWidth: editor.ruleColor == c ? 2.5 : 0).padding(-4))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.capitalized + " lines")
                }
            }
            .padding(.vertical, 2)
            Divider().overlay(Theme.line)
            Toggle("Red margin line", isOn: Binding(get: { editor.margin }, set: { editor.setPaper("margin", .bool($0)) }))
            Divider().overlay(Theme.line)
            Toggle("A4 guides", isOn: Binding(get: { editor.a4 }, set: { editor.setPaper("a4", .bool($0)) }))
            Divider().overlay(Theme.line)
            Button {
                model.setDefaultPaper(editor.paper)
                withAnimation { savedDefault = true }
            } label: {
                Label(savedDefault ? "New pages will start like this" : "Always create pages like this",
                      systemImage: savedDefault ? "checkmark" : "doc")
            }
            .buttonStyle(.plain)
            .padding(.vertical, 4)
        }
        .padding(16)
        .frame(width: 340)
        .tint(Theme.accent)
        .presentationCompactAdaptation(.popover)
    }

    private func label(_ t: String) -> some View {
        Text(t).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.mute)
    }

    private func thumb(_ key: String) -> some View {
        let on = editor.rule == key
        return Button { editor.setPaper("rule", .string(key)) } label: {
            RuleThumb(rule: key, colour: editor.ruleColor, margin: editor.margin,
                      paper: editor.pageColor.flatMap(Color.init(hex:)) ?? Color(uiColor: PageTheme.paper))
                .frame(width: 56, height: 56)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Theme.accent : Theme.line, lineWidth: on ? 2.5 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(names[key] ?? key)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A small picture of a paper style, like the web app's.
struct RuleThumb: View {
    let rule: String
    let colour: String
    let margin: Bool
    let paper: Color

    var body: some View {
        let r = Paper.rule(rule)
        let (cr, cg, cb, _) = Paper.ruleColor(colour)
        let line = Color(red: cr, green: cg, blue: cb).opacity(0.85)
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(paper)
            if r.kind == .none {
                Text("None").font(.system(size: 12)).foregroundStyle(Theme.mute)
            } else {
                Canvas { ctx, size in
                    let sp = max(4, CGFloat(r.spacing) / 3.2)
                    switch r.kind {
                    case .lines:
                        var y = sp * 1.6
                        while y < size.height - 2 {
                            ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.8)), with: .color(line))
                            y += sp
                        }
                        if margin { ctx.fill(Path(CGRect(x: 14, y: 0, width: 1.4, height: size.height)), with: .color(Color(red: 0.92, green: 0.3, blue: 0.3))) }
                    case .grid:
                        var v = sp
                        while v < max(size.width, size.height) {
                            ctx.fill(Path(CGRect(x: 0, y: v, width: size.width, height: 0.7)), with: .color(line))
                            ctx.fill(Path(CGRect(x: v, y: 0, width: 0.7, height: size.height)), with: .color(line))
                            v += sp
                        }
                    case .dots:
                        var y = sp / 1.5
                        while y < size.height {
                            var x = sp / 1.5
                            while x < size.width { ctx.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)), with: .color(line)); x += sp / 1.5 }
                            y += sp / 1.5
                        }
                    default: break
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }
}

/// Tap Page colour: dark and light page colours like the web app, no colour, or any colour.
struct PageColourPopover: View {
    @Environment(Editor.self) private var editor

    static let dark = ["#0f1b2d", "#0d1f1f", "#12241a", "#2a0f10", "#141a33", "#10191c", "#172416", "#2e1214",
                       "#1b1c38", "#14161f", "#1f2414", "#2a1a17", "#251634", "#2f1028", "#241f12", "#261a10"]
    static let light = ["#ffffff", "#fdf6e3", "#fff4e6", "#fdecef", "#f1f8e9", "#e8f5f3", "#e8f0fe", "#f3e8fd",
                        "#fffde7", "#eceff1", "#f5f5f5", "#fbe9e7"]

    var body: some View {
        let lightLook = ThemeStore.shared.palette.scheme == .light
        VStack(alignment: .leading, spacing: 10) {
            Text("Page colour").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.mute)
            grid(lightLook ? Self.light : Self.dark)
            Text("More").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.mute)
            grid(lightLook ? Self.dark : Self.light)
            Divider().overlay(Theme.line)
            Button { editor.setPaper("bg", .null) } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6).stroke(Theme.line, lineWidth: 1.5).frame(width: 28, height: 28)
                        Rectangle().fill(Color.red).frame(width: 34, height: 2).rotationEffect(.degrees(-45))
                    }
                    .frame(width: 28, height: 28).clipped()
                    Text("No colour")
                    Spacer()
                    if editor.pageColor == nil { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("No colour")
            ColorPicker(selection: Binding(get: { editor.pageColor.flatMap(Color.init(hex:)) ?? Color(uiColor: PageTheme.paper) },
                                           set: { editor.setPaper("bg", .string($0.hexString)) }), supportsOpacity: false) {
                Label("More colours…", systemImage: "paintpalette")
            }
        }
        .padding(16)
        .frame(width: 360)
        .presentationCompactAdaptation(.popover)
    }

    private func grid(_ colours: [String]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 8), count: 8), alignment: .leading, spacing: 8) {
            ForEach(colours, id: \.self) { c in
                let on = editor.pageColor?.lowercased() == c
                Button { editor.setPaper("bg", .string(c)) } label: {
                    RoundedRectangle(cornerRadius: 6).fill(Color(hex: c) ?? .gray)
                        .frame(width: 34, height: 34)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Theme.accent : Theme.line, lineWidth: on ? 2.5 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Page colour " + c)
            }
        }
    }
}

/// Six clear steps, from a hairline to very thick: how wide the line looks on the page (at 100 %).
enum PenSizes {
    static let pen: [Double] = [0.7, 1.2, 2, 3.5, 6, 10]
    static let highlighter: [Double] = [6, 10, 14, 20, 28, 38]
    static func of(highlighter h: Bool) -> [Double] { h ? highlighter : pen }
    static func nearest(_ w: Double, in sizes: [Double]) -> Double {
        sizes.min { abs($0 - w) < abs($1 - w) } ?? w
    }

    /// A wavy line of this thickness, for menus and the wheel.
    static func picture(_ i: Int, size: CGSize = CGSize(width: 30, height: 22), highlighter: Bool = false, color: UIColor? = nil) -> UIImage {
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            let w = CGFloat(highlighter ? [2, 3.5, 5, 7, 9, 12][i] : pen[i])
            let c = ctx.cgContext
            c.addPath(Squiggle.path(in: CGRect(origin: .zero, size: size).insetBy(dx: 5, dy: 0)))
            c.setLineCap(.round)
            c.setLineJoin(.round)
            c.setLineWidth(w)
            c.setStrokeColor((color ?? .black).cgColor)
            c.strokePath()
        }
        return image.withRenderingMode(color == nil ? .alwaysTemplate : .alwaysOriginal)
    }
}

/// One wave, like a short piece of handwriting.
struct Squiggle: Shape {
    func path(in r: CGRect) -> Path { Path(Self.path(in: r)) }

    static func path(in r: CGRect) -> CGPath {
        let p = CGMutablePath()
        let h = min(r.height * 0.22, r.width * 0.3)
        p.move(to: CGPoint(x: r.minX, y: r.midY + h * 0.5))
        p.addCurve(to: CGPoint(x: r.midX, y: r.midY), control1: CGPoint(x: r.minX + r.width * 0.15, y: r.midY - h * 1.6),
                   control2: CGPoint(x: r.minX + r.width * 0.35, y: r.midY - h * 1.2))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.midY - h * 0.5), control1: CGPoint(x: r.minX + r.width * 0.65, y: r.midY + h * 1.2),
                   control2: CGPoint(x: r.minX + r.width * 0.85, y: r.midY + h * 1.6))
        return p
    }
}

/// Colours with a name you can say.
enum ColourName {
    static let usual = ["auto", "#e5534b", "#f08c3a", "#e8c547", "#3fbf7f", "#2fb5b5", "#4f8ff7", "#986ee2", "#e46fb4", "#8e8e94"]
    private static let names = ["auto": "Page ink", "#e5534b": "Red", "#f08c3a": "Orange", "#e8c547": "Yellow", "#3fbf7f": "Green", "#2fb5b5": "Teal",
                                "#4f8ff7": "Blue", "#986ee2": "Purple", "#e46fb4": "Pink", "#8e8e94": "Grey", "#ffe14d": "Bright yellow", "#7dff9a": "Bright green"]
    static func of(_ c: String) -> String { names[c.lowercased()] ?? c }
}
