import SwiftUI
import ShadowCore

/// "12 / 40" in the corner of a PDF page. Tap: go to a page, or show all pages.
struct PDFPagePill: View {
    @Environment(Editor.self) private var editor
    @State private var asking = false
    @State private var typed = ""

    var body: some View {
        Menu {
            Button { typed = ""; asking = true } label: { Label("Go to page…", systemImage: "arrow.right.doc.on.clipboard") }
            Button { withAnimation(.snappy) { editor.showPages.toggle() } } label: {
                Label(editor.showPages ? "Hide pages" : "Show pages", systemImage: "square.grid.2x2")
            }
            Divider()
            Button { editor.goToPage(1) } label: { Label("First page", systemImage: "arrow.up.to.line") }
            Button { editor.goToPage(editor.pdfPages.count) } label: { Label("Last page", systemImage: "arrow.down.to.line") }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "doc.richtext").font(.system(size: 12, weight: .semibold))
                Text("\(max(editor.pdfPage, 1)) / \(editor.pdfPages.count)")
                    .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(Theme.pane2.opacity(0.92)))
            .overlay(Capsule().stroke(Theme.line))
        }
        .accessibilityIdentifier("pdfPagePill")
        .accessibilityLabel("Page \(max(editor.pdfPage, 1)) of \(editor.pdfPages.count)")
        .accessibilityValue(editor.pdfStatus)
        .alert("Go to page", isPresented: $asking) {
            TextField("1 – \(editor.pdfPages.count)", text: $typed)
                .keyboardType(.numberPad)
            Button("Go") { if let n = Int(typed.trimmingCharacters(in: .whitespaces)) { editor.goToPage(n) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This PDF has \(editor.pdfPages.count) pages.")
        }
    }
}

/// All the pages of the PDF down the side; tap one to go there.
struct PDFPagesPanel: View {
    @Environment(Editor.self) private var editor

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Pages").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.mute)
                Spacer()
                Button { withAnimation(.snappy) { editor.showPages = false } } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hide pages")
            }
            .padding(.horizontal, 10).padding(.top, 6)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(editor.pdfPages) { ref in
                            Button { editor.goToPage(ref.number) } label: {
                                VStack(spacing: 4) {
                                    PDFThumb(ref: ref)
                                        .frame(width: 104, height: 104 * ref.aspect)
                                        .overlay(RoundedRectangle(cornerRadius: 3)
                                            .stroke(ref.number == editor.pdfPage ? Theme.accent : Theme.line, lineWidth: ref.number == editor.pdfPage ? 2.5 : 1))
                                    Text("\(ref.number)").font(.system(size: 11).monospacedDigit())
                                        .foregroundStyle(ref.number == editor.pdfPage ? Theme.accent : Theme.mute)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Page \(ref.number)")
                            .id(ref.number)
                        }
                    }
                    .padding(.vertical, 10)
                }
                .onAppear { reader.scrollTo(max(editor.pdfPage, 1), anchor: .center) }
            }
        }
        .frame(width: 138)
        .background(Theme.pane.opacity(0.97))
        .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
        .accessibilityIdentifier("pdfPagesPanel")
    }
}

/// A small picture of one PDF page, from the same cache as the big ones.
struct PDFThumb: View {
    let ref: PDFPageRef
    @State private var image: CGImage?
    @State private var ticket = PDFTicket()

    var body: some View {
        ZStack {
            Color.white
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high)
            }
        }
        .onAppear(perform: load)
        .onDisappear { ticket.cancel(); ticket = PDFTicket() }
    }

    private func load() {
        guard image == nil, let cache = PDFCache.shared else { return }
        if let c = cache.cached(file: ref.file, index: ref.index, width: 256) { image = c.image; return }
        cache.request(file: ref.file, index: ref.index, width: 256, priority: 5 + Double(ref.number) / 10_000, ticket: ticket) { img, _, _ in
            if let img { image = img }
        }
    }
}
