import SwiftUI
import ShadowCore

/// The open page. The tools live in the ribbon; both share the `Editor`.
struct PageScreen: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Editor.self) private var editor
    let page: Item

    var body: some View {
        if let library = model.library {
            PageCanvas(pageId: page.id, isPDF: page.isPDF, library: library, tool: editor.tool,
                       fingerDraws: editor.fingerDraws, ruler: editor.ruler, reading: editor.reading,
                       revision: model.revision, editor: editor, onSaved: { model.didSaveLocally() })
                .ignoresSafeArea(edges: .bottom)
        }
    }
}
