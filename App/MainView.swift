import SwiftUI
import UniformTypeIdentifiers
import ShadowCore

/// The whole app: Bags pane, book pane (sections and pages), top bar, ribbon and the page.
struct MainView: View {
    @Environment(LibraryModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var editor = Editor()
    @State private var ui = AppUI()
    @AppStorage("ui.book") private var bookId = ""
    @AppStorage("ui.page") private var pageId = ""
    @AppStorage("ui.tab") private var tab = "draw"
    @State private var showBags = true
    @State private var showBook = true
    @State private var newTitle = ""
    @State private var pickingPDF = false
    @State private var pdfIntoPage = false
    @State private var readingPDF = false
    @State private var exporting = false

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 1000
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if !narrow { panes(narrow: false) }
                    main(narrow: narrow)
                }
                if narrow && (showBags || showBook) {
                    Color.black.opacity(0.45)
                        .ignoresSafeArea()
                        .onTapGesture { withAnimation(.snappy) { showBags = false; showBook = false } }
                    panes(narrow: true)
                        .shadow(color: .black.opacity(0.5), radius: 20)
                        .transition(.move(edge: .leading))
                }
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .tint(Theme.accent)
        .environment(ui)
        .environment(editor)
        .onAppear { chooseStart() }
        .onChange(of: model.revision) { _, _ in if model.item(bookId) == nil || model.item(bookId)?.deleted == true { chooseStart() } }
        .onChange(of: phase) { _, p in if p == .active { model.wake() } }
        .sheet(isPresented: $ui.showSettings) { SettingsView() }
        .sheet(isPresented: $ui.showBin) { RecycleBinView() }
        .sheet(isPresented: $exporting) {
            let t = openPage?.title ?? ""
            // a sheet does not get the views' environment by itself
            ExportSheet(title: t.isEmpty ? "Untitled page" : t).environment(editor)
        }
        .sheet(item: $ui.moving) { ref in if let it = model.item(ref.id) { MoveView(item: it) } }
        .alert("Rename", isPresented: Binding(get: { ui.renaming != nil }, set: { if !$0 { ui.renaming = nil } })) {
            TextField("Title", text: $newTitle)
            Button("Save") { if let r = ui.renaming { model.rename(r.id, to: newTitle) }; ui.renaming = nil }
            Button("Cancel", role: .cancel) { ui.renaming = nil }
        }
        .onChange(of: ui.renaming) { _, r in newTitle = r.flatMap { model.item($0.id)?.title } ?? "" }
        .fileImporter(isPresented: $pickingPDF, allowedContentTypes: [.pdf], allowsMultipleSelection: !pdfIntoPage) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            if pdfIntoPage { putPDFInPage(urls[0]) } else { newPDFPages(urls) }
        }
        .onOpenURL { url in
            // a PDF shared or opened from another app becomes a new page
            if url.pathExtension.lowercased() == "pdf" || url.isFileURL { newPDFPages([url]) }
        }
        .overlay(alignment: .top) {
            if readingPDF {
                Label("Reading the PDF…", systemImage: "doc.richtext")
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(Theme.pane2))
                    .overlay(Capsule().stroke(Theme.line))
                    .padding(.top, 60)
                    .transition(.opacity)
                    .accessibilityIdentifier("readingPDF")
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK", role: .cancel) { model.problem = nil }
        } message: {
            Text(model.problem ?? "")
        }
    }

    // MARK: panes

    private func panes(narrow: Bool) -> some View {
        HStack(spacing: 0) {
            if showBags {
                BagsPane(bookId: bookId) { id in
                    bookId = id
                    withAnimation(.snappy) { showBook = true }
                }
                .frame(width: 250)
                .background(Theme.pane)
                Divider().overlay(Theme.line)
            }
            if showBook {
                BookPane(bookId: bookId, pageId: pageId) { id in
                    pageId = id
                    if narrow { withAnimation(.snappy) { showBags = false; showBook = false } }
                }
                .frame(width: 262)
                .background(Theme.pane2)
                Divider().overlay(Theme.line)
            }
        }
    }

    // MARK: main column

    private func main(narrow: Bool) -> some View {
        VStack(spacing: 0) {
            TopBar(tab: $tab, panesOpen: showBags || showBook) {
                withAnimation(.snappy) {
                    let open = !(showBags || showBook)
                    showBags = open; showBook = open
                }
            }
            if !editor.reading {
                Ribbon(tab: tab, pageOpen: openPage != nil, addPage: addPage, addSection: addSection,
                       pickPDF: { into in pdfIntoPage = into; pickingPDF = true },
                       export: { exporting = true })
            }
            Divider().overlay(Theme.line)
            if let page = openPage {
                PageScreen(page: page).id(page.id)
            } else {
                ContentUnavailableView(model.item(bookId) == nil ? "Pick a book" : "Choose a page",
                                       systemImage: "doc.text",
                                       description: Text("Your notes are saved as files on this iPad: \(model.folderDescription)."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.bg)
            }
        }
    }

    private var openPage: Item? {
        guard let p = model.item(pageId), p.type == .page, !p.deleted else { return nil }
        return p
    }

    // MARK: actions

    /// Open the last book (or the first one) when the app starts or the book disappears.
    private func chooseStart() {
        if let b = model.item(bookId), b.type == .book, !b.deleted { return }
        bookId = model.firstBook()?.id ?? ""
    }

    /// The section of the open page, else the book's first section (made if there is none).
    private func currentSection() -> Item? {
        guard let book = model.item(bookId) else { return nil }
        var section = model.item(pageId).flatMap { $0.parentId }.flatMap { model.item($0) }
        if section?.parentId != book.id { section = model.children(of: book.id).first }
        if section == nil { section = model.add(.section, under: book.id) }
        return section
    }

    private func newPDFPages(_ urls: [URL]) {
        if model.item(bookId) == nil { bookId = model.firstBook()?.id ?? "" }
        guard let s = currentSection() else { model.problem = "Make a book first, then add the PDF to it."; return }
        withAnimation { readingPDF = true }
        Task {
            defer { withAnimation { readingPDF = false } }
            for url in urls {
                do {
                    let page = try await model.importPDFPage(url, into: s.id)
                    pageId = page.id
                } catch {
                    model.problem = "\(url.lastPathComponent): \(error.localizedDescription)"
                }
            }
        }
    }

    private func putPDFInPage(_ url: URL) {
        withAnimation { readingPDF = true }
        Task {
            defer { withAnimation { readingPDF = false } }
            do {
                let f = try await model.storePDF(url)
                editor.insertPDF(fileId: f.id, name: f.name, pages: f.pages)
            } catch {
                model.problem = "\(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    private func addPage() {
        guard let s = currentSection(), let page = model.add(.page, under: s.id) else { return }
        if s.collapsed { model.setCollapsed(s.id, false) }
        pageId = page.id
    }

    private func addSection() {
        guard model.item(bookId) != nil, let s = model.add(.section, under: bookId) else { return }
        if let page = model.add(.page, under: s.id) { pageId = page.id }
    }
}

// MARK: - top bar

private struct TopBar: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Editor.self) private var editor
    @Environment(AppUI.self) private var ui
    @Binding var tab: String
    let panesOpen: Bool
    let togglePanes: () -> Void

    var body: some View {
        ZStack {
            HStack(spacing: 6) {
                Button(action: togglePanes) {
                    Label("Books", systemImage: panesOpen ? "sidebar.left" : "books.vertical")
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 14, weight: .medium))
                        .padding(.horizontal, 12).frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Theme.chip))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Books")
                Spacer()
                SyncDot()
                Button { withAnimation(.snappy) { editor.reading.toggle() } } label: {
                    Image(systemName: "book").frame(width: 38, height: 38)
                        .background(RoundedRectangle(cornerRadius: 9).fill(editor.reading ? Theme.selb : .clear))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reading mode")
                Button { ui.showSettings = true } label: {
                    Image(systemName: "gearshape").frame(width: 38, height: 38)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
            }
            if editor.reading {
                Button { withAnimation(.snappy) { editor.reading = false } } label: {
                    Label("Reading · Done", systemImage: "book")
                        .font(.system(size: 13.5, weight: .medium))
                        .padding(.horizontal, 14).frame(height: 34)
                        .background(Capsule().fill(Theme.selb))
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 4) {
                    ForEach(["home", "insert", "draw", "view"], id: \.self) { t in
                        Button { tab = t } label: {
                            Text(t.capitalized)
                                .font(.system(size: 14, weight: tab == t ? .semibold : .regular))
                                .foregroundStyle(tab == t ? Theme.ink : Theme.mute)
                                .padding(.horizontal, 13).frame(height: 34)
                                .background(RoundedRectangle(cornerRadius: 8).fill(tab == t ? Theme.hov : .clear))
                                .overlay(alignment: .bottom) {
                                    if tab == t { Rectangle().fill(Theme.accent).frame(height: 2).padding(.horizontal, 4) }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 50)
        .background(Theme.rib)
    }
}

private struct SyncDot: View {
    @Environment(LibraryModel.self) private var model
    @Environment(AppUI.self) private var ui

    var body: some View {
        Button { ui.showSettings = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "icloud")
                Circle().fill(color).frame(width: 8, height: 8)
            }
            .foregroundStyle(Theme.mute)
            .frame(height: 38).padding(.horizontal, 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sync: \(model.statusText)")
    }

    private var color: Color {
        switch model.syncStatus {
        case .ok: return .green
        case .syncing, .connecting: return .yellow
        case .offline: return .orange
        case .error: return .red
        case .off: return Theme.mute
        }
    }
}
