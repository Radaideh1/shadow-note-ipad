import SwiftUI
import ShadowCore

/// The open page. The tools live in the ribbon; both share the `Editor`.
struct PageScreen: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Editor.self) private var editor
    let page: Item

    var body: some View {
        if let library = model.library {
            PageCanvas(pageId: page.id, isPDF: page.isPDF, library: library,
                       setup: ToolSetup(tool: editor.tool, pen: editor.currentPen, pointEraser: editor.pointEraser,
                                        scribble: editor.scribble, shape: editor.shape),
                       fingerDraws: editor.fingerDraws, ruler: editor.ruler, reading: editor.reading,
                       revision: model.revision, editor: editor, onSaved: { model.didSaveLocally() },
                       title: page.title, created: page.createdAt, onTitle: { model.rename(page.id, to: $0) })
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .topLeading) {
                    if let t = editor.titleEdit { TitleBox(edit: t) }
                }
                .overlay(alignment: .trailing) {
                    if editor.showPages && !editor.pdfPages.isEmpty {
                        PDFPagesPanel().transition(.move(edge: .trailing))
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !editor.pdfPages.isEmpty {
                        PDFPagePill()
                            .padding(.trailing, editor.showPages && !editor.pdfPages.isEmpty ? 152 : 16)
                            .padding(.bottom, 16)
                    }
                }
        }
    }
}

/// Typing the page title, right on the page (Scribble works here too).
private struct TitleBox: View {
    @Environment(Editor.self) private var editor
    let edit: Editor.TitleEdit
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
            .onChange(of: editor.titleDoneRequest) { _, _ in done() }
            .accessibilityLabel("Page title")
            .accessibilityIdentifier("pageTitle")
    }

    private func done() {
        guard !finished else { return }
        finished = true
        editor.finishTitle(text)
    }
}
