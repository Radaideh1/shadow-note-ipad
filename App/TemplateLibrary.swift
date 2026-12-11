import SwiftUI
import UIKit
import ShadowCore

/// A ready-made template from the web app (graphs, K-maps, logic gates, ESP boards, sensors…).
struct BuiltInTemplate: Identifiable {
    let id: String
    let cat: String
    let name: String
    /// has real colours: not turned dark on light pages
    let keep: Bool
    let w: Double
    let h: Double
    let svg: String
}

/// The templates that come with the app (made from the web app's code by scripts/make-templates.js).
enum TemplateCatalog {
    struct Category: Identifiable, Hashable {
        let id: String
        let name: String
    }
    static let categories: [Category] = [
        Category(id: "m", name: "Maths & graphs"), Category(id: "k", name: "K-maps & tables"), Category(id: "g", name: "Logic gates"),
        Category(id: "esp", name: "ESP & boards"), Category(id: "sen", name: "Sensors"), Category(id: "act", name: "Actuators"),
        Category(id: "dsp", name: "Displays"), Category(id: "pwr", name: "Power & wireless"), Category(id: "sym", name: "Circuit symbols"),
        Category(id: "mine", name: "My templates"),
    ]
    /// categories with big pictures (two cards a row)
    static let big: Set<String> = ["esp", "sen", "act", "dsp", "pwr"]

    static let all: [BuiltInTemplate] = {
        guard let url = Bundle.main.url(forResource: "templates", withExtension: "json"),
              let data = try? Data(contentsOf: url), let list = (try? JSON.parse(data))?["templates"]?.array else { return [] }
        return list.compactMap { t in
            guard let id = t["id"]?.string, let svg = t["svg"]?.string else { return nil }
            return BuiltInTemplate(id: id, cat: t["cat"]?.string ?? "m", name: t["name"]?.string ?? id, keep: t["keep"]?.truthy == true,
                                   w: t["w"]?.double ?? 100, h: t["h"]?.double ?? 100, svg: svg)
        }
    }()
    static let ids: Set<String> = Set(all.map(\.id))
}

/// Small pictures of templates for the cards, drawn away from the screen's thread and kept.
enum TemplateThumbs {
    private static let cache = NSCache<NSString, UIImage>()

    static func cached(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }

    static func image(key: String, source: String, isDataURL: Bool, fit: CGSize) async -> UIImage? {
        if let i = cached(key) { return i }
        let scale = UITraitCollection.current.displayScale > 0 ? UITraitCollection.current.displayScale : 2
        let made: CGImage? = await Task.detached(priority: .userInitiated) {
            guard let svg = isDataURL ? SVGImage(dataURL: source) : SVGImage(string: source), svg.width > 0, svg.height > 0 else { return nil }
            let k = min(fit.width / svg.width, fit.height / svg.height, 3) * scale
            return svg.image(scale: k)
        }.value
        guard let made else { return nil }
        let img = UIImage(cgImage: made, scale: scale, orientation: .up)
        cache.setObject(img, forKey: key as NSString)
        return img
    }
}

extension LibraryModel {
    /// Your templates and the ones you removed (shared with the web app).
    func templateLibrary() -> Doc {
        library?.doc(Templates.libraryId) ?? Doc(id: Templates.libraryId, device: library?.device ?? "ipad")
    }

    func saveTemplateLibrary(_ d: Doc) {
        try? library?.saveLocal(d)
        didSaveLocally()
    }
}

/// Insert › Templates: search, categories, tap to place; press and hold to choose some and remove them.
struct TemplatesPanel: View {
    @Environment(LibraryModel.self) private var model
    @Environment(Editor.self) private var editor
    let close: () -> Void

    @AppStorage("tpl.cat") private var savedCat = "m"
    @State private var cat = ""
    @State private var query = ""
    @State private var lib: Doc?
    @State private var selected: Set<String>?
    @State private var askRemove = false
    @State private var deleting: (id: String, name: String)?

    private struct Card: Identifiable {
        let id: String
        let name: String
        let source: String
        let isDataURL: Bool
        let w: Double, h: Double
        let keep: Bool
    }

    private var doc: Doc { lib ?? model.templateLibrary() }
    private var hidden: Set<String> { Set(Templates.hidden(doc)) }
    private var current: String { cat.isEmpty ? savedCat : cat }

    private func mineCards() -> [Card] {
        Templates.mine(doc).compactMap { o in
            guard let id = o["id"]?.string, let src = o["src"]?.string else { return nil }
            return Card(id: id, name: o["name"]?.string ?? "My template", source: src, isDataURL: true,
                        w: o["w"]?.double ?? 100, h: o["h"]?.double ?? 100, keep: false)
        }
    }

    private func builtInCards(_ list: [BuiltInTemplate]) -> [Card] {
        list.map { Card(id: $0.id, name: $0.name, source: $0.svg, isDataURL: false, w: $0.w, h: $0.h, keep: $0.keep) }
    }

    private var cards: [Card] {
        let h = hidden
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            return builtInCards(TemplateCatalog.all.filter { !h.contains($0.id) && $0.name.lowercased().contains(q) })
                + mineCards().filter { $0.name.lowercased().contains(q) }
        }
        if current == "mine" { return mineCards() }
        return builtInCards(TemplateCatalog.all.filter { $0.cat == current && !h.contains($0.id) })
    }

    private struct Removed: Identifiable {
        let id: String
        let name: String
        let builtIn: Bool
    }

    /// removed templates: built-in (can only be restored) and yours (restore or delete for good)
    private var removed: [Removed] {
        let h = hidden
        var out: [Removed] = TemplateCatalog.all.filter { h.contains($0.id) }.map { Removed(id: $0.id, name: $0.name, builtIn: true) }
        for o in Templates.removedMine(doc) {
            guard let id = o["id"]?.string else { continue }
            out.append(Removed(id: id, name: o["name"]?.string ?? "My template", builtIn: false))
        }
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(12)
                .background(Theme.pane)
            Rectangle().fill(Theme.line).frame(height: 1)
            ScrollView {
                content.padding(12)
            }
        }
        .frame(width: 452, height: 600)
        .background(Theme.pane)
        .onAppear { lib = model.templateLibrary() }
        .onChange(of: model.revision) { _, _ in lib = model.templateLibrary() }
        .alert(removeTitle, isPresented: $askRemove) {
            Button("Remove", role: .destructive) { removeSelected() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("They move to Removed, where you can restore them.") }
        .alert("Delete forever?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) {
                if let d = deleting { change { Templates.deleteForever(d.id, in: &$0) } }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { Text("“\(deleting?.name ?? "This template")” will be gone for good.") }
    }

    private var removeTitle: String { (selected?.count ?? 0) > 1 ? "Remove \(selected?.count ?? 0) templates?" : "Remove this template?" }

    @ViewBuilder private var header: some View {
        if let sel = selected {
            HStack(spacing: 8) {
                Text("\(sel.count) selected").font(.system(size: 15, weight: .bold))
                Spacer()
                Button("Select all") { selected = Set(cards.map(\.id)) }.buttonStyle(MiniButton())
                Button("Cancel") { selected = nil }.buttonStyle(MiniButton())
                Button("Remove") { askRemove = true }.buttonStyle(MiniButton(danger: true)).disabled(sel.isEmpty)
            }
            .frame(minHeight: 36)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.mute)
                    TextField("Search templates", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.mute)
                                .frame(width: 34, height: 34).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 11)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.chip))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                FlowChips(items: chipItems, on: query.isEmpty ? current : "") { id in
                    query = ""
                    cat = id
                    if id != "gone" { savedCat = id }
                }
                if current != "gone" || !query.isEmpty {
                    Text("Press and hold a template to select and remove.")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.mute)
                }
            }
        }
    }

    private var chipItems: [TemplateCatalog.Category] {
        let r = removed.count
        var list = TemplateCatalog.categories
        if r > 0 { list.append(TemplateCatalog.Category(id: "gone", name: "Removed · \(r)")) }
        return list
    }

    @ViewBuilder private var content: some View {
        if current == "gone" && query.isEmpty {
            let list = removed
            if list.isEmpty {
                hint("Nothing removed.")
            } else {
                VStack(spacing: 2) {
                    ForEach(list) { x in
                        HStack(spacing: 8) {
                            Text(x.name).font(.system(size: 14)).lineLimit(1)
                            Spacer()
                            Button("Restore") { change { Templates.restore(x.id, in: &$0) }; leaveGoneIfEmpty() }.buttonStyle(MiniButton())
                            if !x.builtIn { Button("Delete forever") { deleting = (x.id, x.name) }.buttonStyle(MiniButton(danger: true)) }
                        }
                        .padding(.vertical, 5)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if current == "mine" && query.isEmpty && selected == nil {
                    Button {
                        close()
                        editor.startTemplatePick()
                    } label: {
                        Label("New from the page", systemImage: "plus.viewfinder")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity).frame(height: 38)
                            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.16)))
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                }
                let list = cards
                if list.isEmpty {
                    hint(current == "mine" && query.isEmpty
                         ? "Write or draw something on a page, then press “New from the page” and draw a box around it to keep it here."
                         : "No templates here.")
                } else {
                    let big = query.isEmpty && TemplateCatalog.big.contains(current)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: big ? 2 : 3), spacing: 8) {
                        ForEach(list) { c in
                            TemplateCardView(id: c.id, name: c.name, source: c.source, isDataURL: c.isDataURL, big: big,
                                             selecting: selected != nil, isSelected: selected?.contains(c.id) == true)
                                .onTapGesture { tapped(c) }
                                .onLongPressGesture(minimumDuration: 0.45) {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    if selected == nil { selected = [] }
                                    selected?.insert(c.id)
                                }
                        }
                    }
                }
            }
        }
    }

    private func hint(_ s: String) -> some View {
        Text(s).font(.system(size: 13)).foregroundStyle(Theme.mute).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
    }

    private func tapped(_ c: Card) {
        if selected != nil {
            if selected?.contains(c.id) == true { selected?.remove(c.id) } else { selected?.insert(c.id) }
            return
        }
        let src = c.isDataURL ? c.source : SVGImage.dataURL(svg: c.source)
        editor.insertTemplate(src: src, w: c.w, h: c.h, keep: c.keep)
        close()
    }

    private func change(_ f: (inout Doc) -> Void) {
        var d = doc
        f(&d)
        model.saveTemplateLibrary(d)
        lib = model.templateLibrary()
    }

    private func removeSelected() {
        guard let sel = selected, !sel.isEmpty else { return }
        let n = sel.count
        change { Templates.remove(sel, builtIn: TemplateCatalog.ids, from: &$0) }
        selected = nil
        editor.notice = n > 1 ? "\(n) templates removed" : "Template removed"
    }

    private func leaveGoneIfEmpty() { if removed.isEmpty { cat = savedCat } }
}

/// One card: the template on a dark tile (they are drawn for dark pages), its name under it.
struct TemplateCardView: View {
    let id: String
    let name: String
    let source: String
    let isDataURL: Bool
    let big: Bool
    let selecting: Bool
    let isSelected: Bool
    @State private var image: UIImage?

    var body: some View {
        let tileH: CGFloat = big ? 120 : 74
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 7).fill(Color(hex: "#111114") ?? .black)
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().padding(big ? 6 : 5)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(height: tileH)
            Text(name).font(.system(size: 11.5)).foregroundStyle(Theme.mute).lineLimit(1).truncationMode(.tail)
        }
        .padding(EdgeInsets(top: 7, leading: 6, bottom: 8, trailing: 6))
        .background(RoundedRectangle(cornerRadius: 11).fill(isSelected ? Theme.accent.opacity(0.14) : Theme.chip))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(isSelected ? Theme.accent : Theme.line, lineWidth: isSelected ? 2 : 1))
        .overlay(alignment: .topTrailing) {
            if selecting {
                ZStack {
                    Circle().fill(isSelected ? Theme.accent : Theme.pane)
                    Circle().stroke(isSelected ? Theme.accent : Theme.mute, lineWidth: 2)
                    if isSelected { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white) }
                }
                .frame(width: 22, height: 22)
                .padding(4)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isSelected ? "selected" : "")
        .task(id: id) {
            let fit = CGSize(width: big ? 190 : 124, height: big ? 108 : 64)
            if let c = TemplateThumbs.cached(id) { image = c; return }
            image = await TemplateThumbs.image(key: id, source: source, isDataURL: isDataURL, fit: fit)
        }
    }
}

/// Category buttons that wrap onto more lines.
struct FlowChips: View {
    let items: [TemplateCatalog.Category]
    let on: String
    let pick: (String) -> Void

    var body: some View {
        WrapLayout(spacing: 6) {
            ForEach(items) { it in
                Button { pick(it.id) } label: {
                    Text(it.name)
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Capsule().fill(on == it.id ? Theme.accent : Theme.chip))
                        .overlay(Capsule().stroke(on == it.id ? Theme.accent : Theme.line))
                        .foregroundStyle(on == it.id ? Color.white : Theme.ink)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on == it.id ? .isSelected : [])
            }
        }
    }
}

/// Lays children out in rows, starting a new row when one is full.
struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > width { x = 0; y += row + spacing; row = 0 }
            x += sz.width + spacing
            row = max(row, sz.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            row = max(row, sz.height)
        }
    }
}

/// The small buttons in the template window.
struct MiniButton: ButtonStyle {
    var danger = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8).fill(danger ? Color.red.opacity(0.16) : Theme.chip))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(danger ? Color.red.opacity(0.4) : Theme.line))
            .foregroundStyle(danger ? Color.red : Theme.ink)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
