import SwiftUI
import ShadowCore

/// One page: the tool bar and the canvas.
struct PageScreen: View {
    @Environment(LibraryModel.self) private var model
    let page: Item
    @State private var tool: PenTool = .pen(0)
    @State private var fingerDraws = false
    @State private var ruler = false
    @State private var actions = CanvasActions()

    var body: some View {
        VStack(spacing: 0) {
            ToolBar(tool: $tool, fingerDraws: $fingerDraws, ruler: $ruler, actions: actions)
            Divider()
            if let library = model.library {
                PageCanvas(pageId: page.id, isPDF: page.isPDF, library: library, tool: tool,
                           fingerDraws: fingerDraws, ruler: ruler, revision: model.revision, actions: actions,
                           onSaved: { model.didSaveLocally() }, onToolChange: { tool = $0 })
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .navigationTitle(page.title.isEmpty ? "Untitled page" : page.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ToolBar: View {
    @Binding var tool: PenTool
    @Binding var fingerDraws: Bool
    @Binding var ruler: Bool
    let actions: CanvasActions

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(penSpecs.indices, id: \.self) { i in
                    toolButton(.pen(i)) {
                        Circle().fill(swatch(penSpecs[i].color)).frame(width: 18, height: 18)
                            .overlay(Circle().stroke(.white.opacity(0.25), lineWidth: 1))
                    }
                }
                ForEach(highlighterSpecs.indices, id: \.self) { i in
                    toolButton(.highlighter(i)) {
                        RoundedRectangle(cornerRadius: 3).fill(swatch(highlighterSpecs[i].color).opacity(0.85)).frame(width: 22, height: 12)
                    }
                }
                Divider().frame(height: 24)
                toolButton(.eraser) { Image(systemName: "eraser") }
                toolButton(.lasso) { Image(systemName: "lasso") }
                Divider().frame(height: 24)
                toggle(isOn: $ruler, symbol: "ruler", label: "Ruler")
                toggle(isOn: $fingerDraws, symbol: "hand.draw", label: "Finger draws")
                Divider().frame(height: 24)
                Button { actions.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .frame(width: 40, height: 40)
                    .accessibilityLabel("Undo")
                Button { actions.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .frame(width: 40, height: 40)
                    .accessibilityLabel("Redo")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(.bar)
    }

    private func swatch(_ hex: String) -> Color {
        hex == "auto" ? Color(white: 0.95) : (Color(hex: hex) ?? .white)
    }

    private func toolButton<Icon: View>(_ t: PenTool, @ViewBuilder icon: () -> Icon) -> some View {
        Button { tool = t } label: {
            icon()
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(tool == t ? Color.white.opacity(0.14) : .clear))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(tool == t ? Color.accentColor : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    private func toggle(isOn: Binding<Bool>, symbol: String, label: String) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            Image(systemName: symbol)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(isOn.wrappedValue ? Color.white.opacity(0.14) : .clear))
                .foregroundStyle(isOn.wrappedValue ? Color.accentColor : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
