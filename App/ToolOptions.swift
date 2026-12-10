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
                        p.width = h ? max(p.width, 12) : min(p.width, 8)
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

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Thickness")
                        Spacer()
                        Text(String(format: "%.1f", pen.width)).monospacedDigit().foregroundStyle(Theme.mute)
                    }
                    Slider(value: Binding(get: { pen.width }, set: { w in var p = pen; p.width = (w * 2).rounded() / 2; editor.update(p) }),
                           in: pen.highlighter ? 8...40 : 1...16)
                    .accessibilityLabel("Thickness")
                    // what it will look like
                    Capsule()
                        .fill((pen.color == "auto" ? Color(white: 0.95) : (Color(hex: pen.color) ?? .white)).opacity(pen.highlighter ? 0.5 : 1))
                        .frame(width: 180, height: max(1, pen.width))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color(rgb: 0x101012)))
                }

                HStack {
                    Button { editor.movePen(pen.id, by: -1) } label: { Image(systemName: "arrow.left") }
                        .accessibilityLabel("Move left")
                    Button { editor.movePen(pen.id, by: 1) } label: { Image(systemName: "arrow.right") }
                        .accessibilityLabel("Move right")
                    Text("The first 6 are in the wheel").font(.caption).foregroundStyle(Theme.mute)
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
