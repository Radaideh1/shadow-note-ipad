import SwiftUI
import ShadowCore

/// The open page. The tools live in the ribbon; both share the `Editor`.
struct PageScreen: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Editor.self) private var editor
    let page: Item
    /// 0 = left (or the only page), 1 = right in split view
    var side = 0
    /// two pages are open: mark the one the ribbon works on
    var split = false
    var onClose: (() -> Void)? = nil
    var onSwap: (() -> Void)? = nil
    @State private var state = PageState()

    var body: some View {
        if let library = model.library {
            PageCanvas(pageId: page.id, isPDF: page.isPDF, library: library,
                       setup: ToolSetup(tool: editor.tool, pen: editor.currentPen, pointEraser: editor.pointEraser,
                                        scribble: editor.scribble, shape: editor.shape),
                       fingerDraws: editor.fingerDraws, ruler: editor.ruler && (!split || editor.activeSide == side), reading: editor.reading,
                       revision: model.revision, editor: editor, onSaved: { model.pageSaved() },
                       title: page.title, created: page.createdAt, onTitle: { model.rename(page.id, to: $0) },
                       side: side, state: state, onLibraryChanged: { model.didSaveLocally() })
                .overlay { if let s = Skin.now { PageFrame(skin: s) } }
                .padding(.bottom, Skin.on ? Skin.sill : 0)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .topLeading) {
                    if let t = state.titleEdit { TitleBox(edit: t) }
                }
                .overlay(alignment: .trailing) {
                    if state.showPages && !state.pdfPages.isEmpty {
                        PDFPagesPanel().transition(.move(edge: .trailing))
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !state.pdfPages.isEmpty {
                        PDFPagePill()
                            .padding(.trailing, state.showPages && !state.pdfPages.isEmpty ? 152 : 16)
                            .padding(.bottom, 16)
                    }
                }
                .overlay(alignment: .top) {
                    // the page the ribbon works on, when two are open
                    if split && editor.activeSide == side {
                        Rectangle().fill(Theme.accent).frame(height: 3).accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if onClose != nil || onSwap != nil {
                        HStack(spacing: 6) {
                            if let onSwap { sideButton("arrow.left.arrow.right", "Swap sides", onSwap) }
                            if let onClose { sideButton("xmark", "Close split view", onClose) }
                        }
                        .padding(10)
                    }
                }
                .padding([.horizontal, .top], Skin.on ? 5 : 0)
                .background { if let s = Skin.now { WallSheet(skin: s).ignoresSafeArea(edges: .bottom) } }
                .environment(state)
        }
    }
}

extension PageScreen {
    fileprivate func sideButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.pane2.opacity(0.95)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Typing the page title, right on the page (Scribble works here too).
private struct TitleBox: View {
    @Environment(PageState.self) private var state
    let edit: PageState.TitleEdit
    @State private var text = ""
    @State private var finished = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Untitled page", text: $text)
            .font(.system(size: edit.fontSize, weight: .medium))
            .foregroundStyle(edit.ink)
            .tint(Theme.accent)
            .textFieldStyle(.plain)
            .submitLabel(.done)
            .autocorrectionDisabled()
            .frame(width: edit.frame.width, height: edit.frame.height, alignment: .leading)
            .background(edit.paper)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.accent).frame(height: 2).offset(y: 4) }
            .offset(x: edit.frame.minX, y: edit.frame.minY)
            .environment(\.layoutDirection, state.titleRTL == true ? .rightToLeft : .leftToRight)
            .focused($focused)
            .onSubmit(done)
            .onAppear {
                text = edit.text
                // ask for the keyboard a few times while the box settles in
                for delay in [0.0, 0.15, 0.4, 0.8] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { if !finished && !focused { focused = true } }
                }
            }
            .onChange(of: focused) { _, f in if !f { done() } }
            .onChange(of: state.titleDoneRequest) { _, _ in done() }
            .accessibilityLabel("Page title")
            .accessibilityIdentifier("pageTitle")
    }

    private func done() {
        guard !finished else { return }
        finished = true
        state.finishTitle(text)
    }
}
