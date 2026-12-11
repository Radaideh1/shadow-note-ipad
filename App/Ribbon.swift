import SwiftUI
import PhotosUI
import ShadowCore

/// The tools under the Home / Insert / Draw / View tabs.
struct Ribbon: View {
    @Environment(Editor.self) private var editor
    let tab: String
    let pageOpen: Bool
    let addPage: () -> Void
    let addSection: () -> Void
    /// open the file picker for a PDF: false = as a new page, true = into this page
    let pickPDF: (Bool) -> Void
    let export: () -> Void
    @State private var picture: PhotosPickerItem?
    @State private var eraserOptions = false
    @State private var shapeOptions = false
    @State private var editingPen: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 3) {
                switch tab {
                case "home": home
                case "insert": insert
                case "view": viewTab
                default: draw
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        }
        .frame(height: 56)
        .background(Theme.rib)
        .disabled(!pageOpen && tab != "home")
        .onChange(of: picture) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { editor.insertPicture(data) }
                picture = nil
            }
        }
    }

    // MARK: tabs

    @ViewBuilder private var home: some View {
        RibbonButton("Undo", symbol: "arrow.uturn.backward") { editor.undo() }.disabled(!pageOpen)
        RibbonButton("Redo", symbol: "arrow.uturn.forward") { editor.redo() }.disabled(!pageOpen)
        Sep()
        RibbonButton("New page", symbol: "doc.badge.plus", showsLabel: true, action: addPage)
        RibbonButton("New section", symbol: "folder.badge.plus", showsLabel: true, action: addSection)
        RibbonButton("New PDF page", symbol: "doc.richtext", showsLabel: true) { pickPDF(false) }
        Sep()
        RibbonButton("Export", symbol: "square.and.arrow.up", showsLabel: true, action: export).disabled(!pageOpen)
    }

    @ViewBuilder private var insert: some View {
        PhotosPicker(selection: $picture, matching: .images) {
            RibbonFace(symbol: "photo", label: "Picture", showsLabel: true, on: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Picture")
        Menu {
            Button { pickPDF(false) } label: { Label("As a new page", systemImage: "doc.badge.plus") }
            Button { pickPDF(true) } label: { Label("Into this page", systemImage: "doc.on.doc") }
        } label: { RibbonFace(symbol: "doc.richtext", label: "PDF", showsLabel: true, on: false) }
        .accessibilityLabel("PDF")
    }

    @ViewBuilder private var draw: some View {
        tool(.lasso, "Lasso") { Image(systemName: "lasso") }
        tool(.eraser, "Eraser") { Image(systemName: "eraser") }
            .popover(isPresented: $eraserOptions) { EraserOptions().environment(editor) }
        Sep()
        ForEach(editor.pens) { pen in
            tool(.ink(pen.id), editor.name(of: pen)) {
                PenPicture(highlighter: pen.highlighter, color: swatch(pen.color), raised: editor.tool == .ink(pen.id))
            }
            .popover(isPresented: Binding(get: { editingPen == pen.id }, set: { if !$0 { editingPen = nil } })) {
                PenEditor(penId: pen.id).environment(editor)
            }
        }
        Menu {
            Button { editingPen = editor.addPen(highlighter: false) } label: { Label("Add pen", systemImage: "pencil.tip") }
            Button { editingPen = editor.addPen(highlighter: true) } label: { Label("Add highlighter", systemImage: "highlighter") }
            Divider()
            Button(role: .destructive) { editor.resetPens() } label: { Label("Back to the 6 starting pens", systemImage: "arrow.counterclockwise") }
        } label: { RibbonFace(symbol: "plus", label: "Add pen", on: false) }
        .accessibilityLabel("Add pen")
        Sep()
        tool(.shape, "Shape") { Image(systemName: shapeSymbol(editor.shape)).font(.system(size: 19, weight: .medium)) }
            .popover(isPresented: $shapeOptions) { ShapeOptions().environment(editor) }
        RibbonToggle("Ruler", symbol: "ruler", isOn: Binding(get: { editor.ruler }, set: { editor.ruler = $0 }))
        RibbonToggle("Finger draws", symbol: "hand.draw", isOn: Binding(get: { editor.fingerDraws }, set: { editor.fingerDraws = $0 }))
        Sep()
        RibbonButton("Undo", symbol: "arrow.uturn.backward") { editor.undo() }
        RibbonButton("Redo", symbol: "arrow.uturn.forward") { editor.redo() }
    }

    @ViewBuilder private var viewTab: some View {
        Menu {
            ForEach(ruleChoices.indices, id: \.self) { i in
                let r = ruleChoices[i]
                Button { editor.setPaper("rule", .string(r.0)) } label: { check(r.1, editor.rule == r.0) }
            }
            Divider()
            Menu("Line colour") {
                ForEach(["blue", "gray", "green", "red", "purple"], id: \.self) { c in
                    Button { editor.setPaper("color", .string(c)) } label: { check(c.capitalized, editor.ruleColor == c) }
                }
            }
            if editor.rule.hasPrefix("lines") && !editor.a4 {
                Button { editor.setPaper("margin", .bool(!editor.margin)) } label: { check("Red margin line", editor.margin) }
            }
        } label: { RibbonFace(symbol: "line.3.horizontal", label: "Rule lines", showsLabel: true, on: false) }
        .accessibilityLabel("Rule lines")

        Menu {
            ForEach(pageColors.indices, id: \.self) { i in
                let c = pageColors[i]
                Button { editor.setPaper("bg", c.1.map(JSON.string) ?? .null) } label: { check(c.0, editor.pageColor == c.1) }
            }
        } label: { RibbonFace(symbol: "paintbrush", label: "Page colour", showsLabel: true, on: false) }
        .accessibilityLabel("Page colour")

        RibbonToggle("A4 guides", symbol: "doc", showsLabel: true,
                     isOn: Binding(get: { editor.a4 }, set: { editor.setPaper("a4", .bool($0)) }))
        Menu {
            Button { editor.setPaper("orient", "p") } label: { check("Portrait", !editor.landscape) }
            Button { editor.setPaper("orient", "l") } label: { check("Landscape", editor.landscape) }
        } label: {
            RibbonFace(symbol: editor.landscape ? "rectangle" : "rectangle.portrait", label: editor.landscape ? "Landscape" : "Portrait", showsLabel: true, on: false)
        }
        .accessibilityLabel("Page direction")
        Sep()
        RibbonButton("Zoom out", symbol: "minus.magnifyingglass") { editor.zoom(by: 1 / 1.25) }
        Text("\(editor.zoomPercent)%").font(.system(size: 14, weight: .medium).monospacedDigit())
            .foregroundStyle(Theme.mute).frame(minWidth: 52)
        RibbonButton("Zoom in", symbol: "plus.magnifyingglass") { editor.zoom(by: 1.25) }
        RibbonButton("Fit", symbol: "arrow.up.left.and.arrow.down.right", showsLabel: true) { editor.fit() }
        Sep()
        RibbonToggle("Reading mode", symbol: "book", showsLabel: true,
                     isOn: Binding(get: { editor.reading }, set: { editor.reading = $0 }))
    }

    // MARK: helpers

    private func tool<Icon: View>(_ t: PenTool, _ label: String, @ViewBuilder icon: () -> Icon) -> some View {
        let on = editor.tool == t
        return Button {
            // tapping the tool you already hold opens its options
            if on {
                switch t {
                case .eraser: eraserOptions = true
                case .shape: shapeOptions = true
                case .ink(let id): editingPen = id
                case .lasso: break
                }
            } else {
                editor.select(t)
            }
        } label: {
            icon()
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 9).fill(on ? Theme.selb : .clear))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? Theme.accent : .clear, lineWidth: 1.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func shapeSymbol(_ s: InkShapes.Shape) -> String {
        switch s {
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        }
    }

    /// "auto" is the paper's ink: light on dark pages, dark on light ones
    private func swatch(_ hex: String) -> Color {
        hex == "auto" ? (PageTheme.paper.lightness > 0.5 ? Color(rgb: 0x2a2a2e) : Color(white: 0.95)) : (Color(hex: hex) ?? .white)
    }

    @ViewBuilder private func check(_ title: String, _ on: Bool) -> some View {
        if on { Label(title, systemImage: "checkmark") } else { Text(title) }
    }

    private let ruleChoices: [(String, String)] = [
        ("none", "No lines"), ("lines-narrow", "Narrow lines"), ("lines-college", "College lines"),
        ("lines-standard", "Standard lines"), ("lines-wide", "Wide lines"), ("grid-small", "Small grid"),
        ("grid-medium", "Medium grid"), ("grid-large", "Large grid"), ("dots", "Dots"),
    ]
    private let pageColors: [(String, String?)] = [
        ("Default (night)", nil), ("White", "#ffffff"), ("Paper", "#f6f1e4"), ("Slate", "#22252b"),
        ("Navy", "#16213a"), ("Forest", "#15261d"),
    ]
}

/// What a ribbon button looks like.
/// A pen or highlighter from the pictures, in its colour; the one in your hand stands up a little.
struct PenPicture: View {
    let highlighter: Bool
    let color: Color
    let raised: Bool

    var body: some View {
        Image(highlighter ? ShadowIcon.highlighter.rawValue : ShadowIcon.pen.rawValue)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .colorMultiply(color)
            .frame(width: 17)
            .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
            .offset(y: raised ? 6 : 14)
            .frame(width: 44, height: 44, alignment: .top)
            .clipped()
            .animation(.snappy(duration: 0.18), value: raised)
            .accessibilityHidden(true)
    }
}

struct RibbonFace: View {
    let symbol: String
    let label: String
    var showsLabel = false
    var on = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 17))
            if showsLabel { Text(label).font(.system(size: 13.5)).foregroundStyle(on ? Theme.ink : Theme.mute) }
        }
        .padding(.horizontal, showsLabel ? 10 : 0)
        .frame(minWidth: 44, minHeight: 44)
        .background(RoundedRectangle(cornerRadius: 9).fill(on ? Theme.selb : .clear))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? Theme.accent : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
    }
}

struct RibbonButton: View {
    let label: String
    let symbol: String
    var showsLabel = false
    let action: () -> Void

    init(_ label: String, symbol: String, showsLabel: Bool = false, action: @escaping () -> Void) {
        self.label = label; self.symbol = symbol; self.showsLabel = showsLabel; self.action = action
    }

    var body: some View {
        Button(action: action) { RibbonFace(symbol: symbol, label: label, showsLabel: showsLabel, on: false) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

struct RibbonToggle: View {
    let label: String
    let symbol: String
    var showsLabel = false
    @Binding var isOn: Bool

    init(_ label: String, symbol: String, showsLabel: Bool = false, isOn: Binding<Bool>) {
        self.label = label; self.symbol = symbol; self.showsLabel = showsLabel; _isOn = isOn
    }

    var body: some View {
        Button { isOn.toggle() } label: { RibbonFace(symbol: symbol, label: label, showsLabel: showsLabel, on: isOn) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct Sep: View {
    var body: some View { Rectangle().fill(Theme.line).frame(width: 1, height: 26).padding(.horizontal, 6) }
}
