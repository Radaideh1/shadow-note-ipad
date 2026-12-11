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
