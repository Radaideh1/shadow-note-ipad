import SwiftUI
import PhotosUI
import ShadowCore

/// The tools under the Home / Insert / Draw / View tabs.
struct Ribbon: View {
    @Environment(Editor.self) private var editor
    @Environment(LibraryModel.self) private var model
    let tab: String
    let pageOpen: Bool
    let addPage: () -> Void
    let addSection: () -> Void
    /// open the file picker for a PDF: false = as a new page, true = into this page
    let pickPDF: (Bool) -> Void
    let export: () -> Void
    var splitOn = false
    var toggleSplit: () -> Void = {}
    @State private var picture: PhotosPickerItem?
    @State private var eraserOptions = false
    @State private var shapeOptions = false
    @State private var editingPen: String?

    @State private var rulesOpen = false
    @State private var colourOpen = false
    @State private var templatesOpen = false
    @State private var textColourOpen = false
    @State private var highlightOpen = false
    @State private var tableOpen = false

    var body: some View {
        HStack(spacing: 0) {
            // undo and redo always stay here on the left, however many tools there are
            HStack(spacing: 3) {
                RibbonButton("Undo", symbol: "arrow.uturn.backward") { editor.undo() }
                RibbonButton("Redo", symbol: "arrow.uturn.forward") { editor.redo() }
            }
            .padding(.leading, 8)
            .disabled(!pageOpen)
            Rectangle().fill(Theme.line).frame(width: 1, height: 30).padding(.leading, 6)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    switch tab {
                    case "home": home
                    case "insert": insert
                    case "view": viewTab
                    case "table": TableTab()
                    default: draw
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
            }
            .disabled(!pageOpen && tab != "home" && tab != "insert")
        }
        .frame(height: 56)
        .skinPanel(.tools)
        .skinGap(.horizontal)
        .background(PaneBack(color: Theme.rib))
        .onChange(of: picture) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { editor.insertPicture(data) }
                picture = nil
            }
        }
    }

    // MARK: tabs

    /// Home: how the text in a text box looks (like the web app). Tap a text box first, or Insert › Text box.
    @ViewBuilder private var home: some View {
        let t = editor.text
        Menu {
            ForEach(RichText.fonts.indices, id: \.self) { i in
                let f = RichText.fonts[i]
                Button { editor.format(.family(f.name)) } label: { check(f.label, t.family == f.name) }
            }
        } label: { PickerFace(text: RichText.fonts.first { $0.name == t.family }?.label ?? "Plex Sans Arabic", width: 150) }
        .accessibilityLabel("Font")
        Menu {
            ForEach(RichText.sizes, id: \.self) { v in
                Button { editor.format(.size(v)) } label: { check(sizeText(v), t.size == v) }
            }
        } label: { PickerFace(text: sizeText(t.size), width: 58) }
        .accessibilityLabel("Font size")
        Sep()
        RibbonToggle("Copy text style", symbol: "paintbrush", isOn: Binding(get: { editor.painting }, set: { _ in editor.paint() }))
        RibbonToggle("Bold", symbol: "bold", isOn: Binding(get: { t.bold }, set: { _ in editor.format(.bold) }))
        RibbonToggle("Italic", symbol: "italic", isOn: Binding(get: { t.italic }, set: { _ in editor.format(.italic) }))
        RibbonToggle("Underline", symbol: "underline", isOn: Binding(get: { t.underline }, set: { _ in editor.format(.underline) }))
        RibbonToggle("Strikethrough", symbol: "strikethrough", isOn: Binding(get: { t.strike }, set: { _ in editor.format(.strike) }))
        Button { textColourOpen = true } label: {
            ColourFace(glyph: Text("A").font(.system(size: 17, weight: .bold)), bar: t.color.flatMap(Color.init(hex:)) ?? Color(rgb: 0xe5534b))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Font colour")
        .popover(isPresented: $textColourOpen) {
            SwatchGrid(title: "Font colour", colors: Self.textColours, current: t.color) { c in
                editor.format(.color(c)); textColourOpen = false
            }
        }
        Button { highlightOpen = true } label: {
            ColourFace(glyph: Image(systemName: "highlighter").font(.system(size: 16)), bar: t.highlight.flatMap(Color.init(hex:)) ?? Color(rgb: 0xffe14d))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Highlight")
        .popover(isPresented: $highlightOpen) {
            SwatchGrid(title: "Highlight", colors: Self.highlightColours, current: t.highlight) { c in
                editor.format(.highlight(c)); highlightOpen = false
            }
        }
        Sep()
        RibbonToggle("Bullets", symbol: "list.bullet", isOn: Binding(get: { t.paragraph == "ul" }, set: { _ in editor.format(.bullets) }))
        RibbonToggle("Numbering", symbol: "list.number", isOn: Binding(get: { t.paragraph == "ol" }, set: { _ in editor.format(.numbers) }))
        RibbonButton("Decrease indent", symbol: "decrease.indent") { editor.format(.outdent) }
        RibbonButton("Increase indent", symbol: "increase.indent") { editor.format(.indent) }
        Menu {
            ForEach(Self.paragraphStyles.indices, id: \.self) { i in
                let (kind, label) = Self.paragraphStyles[i]
                Button { editor.format(.paragraph(kind)) } label: { check(label, t.paragraph == kind) }
            }
        } label: { PickerFace(text: Self.paragraphStyles.first { $0.0 == t.paragraph }?.1 ?? "Normal", width: 110) }
        .accessibilityLabel("Paragraph style")
        RibbonButton("To-do checkbox", symbol: "checkmark.square") { editor.format(.todo) }
        Sep()
        AlignButtons()
        DirButton(label: "Auto", help: "Direction follows the first letter", on: t.editing && t.direction == "auto") { editor.format(.direction("auto")) }
        DirButton(label: "RTL", help: "Right to left", on: t.direction == "rtl") { editor.format(.direction("rtl")) }
        DirButton(label: "LTR", help: "Left to right", on: t.direction == "ltr") { editor.format(.direction("ltr")) }
        RibbonButton("Clear formatting", symbol: "text.badge.xmark") { editor.format(.clear) }
        Sep()
        RibbonButton("Copy link", symbol: "paragraphsign", showsLabel: true) { editor.format(.copyLink) }
    }

    /// Insert: everything you can put on a page, and new pages.
    @ViewBuilder private var insert: some View {
        Group {
            RibbonButton("Text box", symbol: "character.textbox", showsLabel: true) { editor.insertTextBox() }
            RibbonButton("Table", symbol: "tablecells", showsLabel: true) { tableOpen = true }
                .popover(isPresented: $tableOpen, arrowEdge: .top) {
                    TableSizePicker { rows, cols in
                        tableOpen = false
                        editor.insertTable(rows: rows, cols: cols)
                    }
                }
            RibbonButton("Equation", symbol: "function", showsLabel: true) { editor.openEquation() }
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
            templatesButton
            Sep()
            RibbonButton("Date & time", symbol: "clock", showsLabel: true) { editor.insertDate() }
            RibbonButton("Paste link", symbol: "link", showsLabel: true) { editor.pasteLink() }
            RibbonButton("Copy page link", symbol: "link.badge.plus", showsLabel: true) { editor.copyPageLink() }
        }
        .disabled(!pageOpen)
        Sep()
        RibbonButton("New page", symbol: "doc.badge.plus", showsLabel: true, action: addPage)
        RibbonButton("New section", symbol: "folder.badge.plus", showsLabel: true, action: addSection)
    }

    /// Graphs, K-maps, logic gates, boards and sensors — and your own (on Insert, and on Draw like the web app)
    private var templatesButton: some View {
        RibbonButton("Templates", symbol: "square.grid.3x3.square", showsLabel: true) { templatesOpen = true }
            .popover(isPresented: $templatesOpen, arrowEdge: .top) {
                TemplatesPanel { templatesOpen = false }
                    .environment(editor)
                    .environment(model)
            }
    }

    @ViewBuilder private var draw: some View {
        tool(.type, "Type") { Image(systemName: "character.cursor.ibeam").font(.system(size: 19, weight: .medium)) }
        tool(.lasso, "Lasso") { Image(systemName: "lasso") }
        tool(.eraser, "Eraser") { Image(systemName: "eraser") }
            .popover(isPresented: $eraserOptions) { EraserOptions().environment(editor) }
        Sep()
        PenStrip { pen in
            tool(.ink(pen.id), editor.name(of: pen)) {
                PenPicture(highlighter: pen.highlighter, color: swatch(pen.color), raised: editor.tool == .ink(pen.id))
            }
            .popover(isPresented: Binding(get: { editingPen == pen.id }, set: { if !$0 { editingPen = nil } })) {
                PenEditor(penId: pen.id).environment(editor)
            }
        } picture: { pen in
            PenPicture(highlighter: pen.highlighter, color: swatch(pen.color), raised: true)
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
        templatesButton
        RibbonToggle("Finger draws", symbol: "hand.draw", isOn: Binding(get: { editor.fingerDraws }, set: { editor.fingerDraws = $0 }))
    }

    @ViewBuilder private var viewTab: some View {
        Button { rulesOpen = true } label: { RibbonFace(symbol: "line.3.horizontal", label: "Rule lines", showsLabel: true, on: rulesOpen) }
            .buttonStyle(.plain)
            .accessibilityLabel("Rule lines")
            .popover(isPresented: $rulesOpen) { RulesPopover().environment(editor) }

        Button { colourOpen = true } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(editor.pageColor.flatMap(Color.init(hex:)) ?? Color(uiColor: PageTheme.paper))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.line))
                    .frame(width: 20, height: 20)
                Text("Page colour").font(.system(size: 13.5)).foregroundStyle(Theme.mute)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 9).fill(colourOpen ? Theme.selb : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Page colour")
        .popover(isPresented: $colourOpen) { PageColourPopover().environment(editor) }

        Menu {
            ForEach(ThemeMode.plain) { themeButton($0) }
            Menu("With pictures") { ForEach(ThemeMode.pictured) { themeButton($0) } }
        } label: { RibbonFace(symbol: "paintpalette", label: "Theme", showsLabel: true, on: false) }
        .accessibilityLabel("Theme")

        RibbonToggle("Split view", symbol: "rectangle.split.2x1", showsLabel: true,
                     isOn: Binding(get: { splitOn }, set: { _ in toggleSplit() }))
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
        RibbonButton("Print / PDF", symbol: "printer", showsLabel: true, action: export)
        Sep()
        RibbonToggle("Reading mode", symbol: "book", showsLabel: true,
                     isOn: Binding(get: { editor.reading }, set: { editor.reading = $0 }))
    }

    // MARK: helpers

    private func themeButton(_ m: ThemeMode) -> some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { ThemeStore.shared.setMode(m) } } label: {
            check(m.label, ThemeStore.shared.mode == m)
        }
    }

    private func tool<Icon: View>(_ t: PenTool, _ label: String, @ViewBuilder icon: () -> Icon) -> some View {
        let on = editor.tool == t
        return Button {
            // lifting the finger after moving a pen is not a tap
            if case .ink = t, Date().timeIntervalSince(editor.penMoveEnds) < 0.35 { return }
            // tapping the tool you already hold opens its options
            if on {
                switch t {
                case .eraser: eraserOptions = true
                case .shape: shapeOptions = true
                case .ink(let id): editingPen = id
                case .lasso, .type: break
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

    private func sizeText(_ v: Double) -> String { v.rounded() == v ? String(Int(v)) : String(format: "%.1f", v) }

    static let paragraphStyles: [(String, String)] = [
        ("div", "Normal"), ("h1", "Heading 1"), ("h2", "Heading 2"), ("h3", "Heading 3"), ("pre", "Code"), ("blockquote", "Quote"),
    ]
    static let textColours: [String?] = [nil, "#e5534b", "#f0883e", "#e3b341", "#3fbf7f", "#4f8ff7", "#986ee2", "#ec6cb9", "#8b949e", "#ffffff", "#1d1d1f"]
    static let highlightColours: [String?] = [nil, "#fff3a3", "#c6f6c9", "#c4e3ff", "#ffd1e8", "#ffd8b0", "#e2d4ff"]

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

/// A drop-down on the ribbon (font, size, paragraph style).
struct PickerFace: View {
    let text: String
    let width: CGFloat

    var body: some View {
        HStack(spacing: 4) {
            Text(text).font(.system(size: 13.5)).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer(minLength: 2)
            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.mute)
        }
        .padding(.horizontal, 10)
        .frame(width: width, height: 36)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.selb.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.line))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// A button with a colour bar under it (font colour, highlight).
struct ColourFace<Glyph: View>: View {
    let glyph: Glyph
    let bar: Color

    var body: some View {
        VStack(spacing: 3) {
            glyph.foregroundStyle(Theme.ink)
            RoundedRectangle(cornerRadius: 1.5).fill(bar).frame(width: 20, height: 3.5)
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
}

/// Auto / RTL / LTR.
struct DirButton: View {
    let label: String
    let help: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? Theme.ink : Theme.mute)
                .padding(.horizontal, 9)
                .frame(minWidth: 44, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 9).fill(on ? Theme.selb : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Colours to choose from (nil = none / the page's own ink).
struct SwatchGrid: View {
    let title: String
    let colors: [String?]
    let current: String?
    let pick: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.mute)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(38), spacing: 8), count: 6), spacing: 10) {
                ForEach(colors.indices, id: \.self) { i in
                    let c = colors[i]
                    Button { pick(c) } label: {
                        ZStack {
                            Circle().fill(c.flatMap(Color.init(hex:)) ?? Color.clear)
                            if c == nil { Image(systemName: "nosign").font(.system(size: 18)).foregroundStyle(Theme.mute) }
                        }
                        .frame(width: 32, height: 32)
                        .overlay(Circle().stroke(current == c ? Theme.accent : Theme.line, lineWidth: current == c ? 2.5 : 1))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.map { "Colour \($0)" } ?? "No colour")
                }
            }
        }
        .padding(16)
        .presentationCompactAdaptation(.popover)
    }
}
