import SwiftUI
import ShadowCore

/// A formula drawn in a view (the preview and the buttons of the equation window).
struct FormulaView: View {
    let tex: String
    var size: CGFloat = 24
    var own = true

    var body: some View {
        Canvas { ctx, box in
            let f = Tex.layout(tex, size: size, display: own)
            let k = min(1, box.width / max(1, f.width), box.height / max(1, f.height))
            let at = CGPoint(x: (box.width - f.width * k) / 2, y: (box.height - f.height * k) / 2 + f.ascent * k)
            ctx.withCGContext { f.draw(in: $0, at: at, scale: k, color: UIColor(Theme.ink).cgColor) }
        }
    }
}

/// Insert › Equation: LaTeX with a live preview, and buttons for those who don't know it by heart.
struct EquationSheet: View {
    @State var edit: EquationEdit
    let done: (EquationEdit) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var field = LaTeXField.Remote()

    private static let structures: [(put: String, shown: String)] = [
        (#"\frac{@}{}"#, #"\frac{a}{b}"#), ("@^{}", "x^{n}"), ("@_{}", "x_{n}"), (#"\sqrt{@}"#, #"\sqrt{x}"#), (#"\sqrt[3]{@}"#, #"\sqrt[3]{x}"#),
        (#"\left(@\right)"#, #"\left(\frac{a}{b}\right)"#), (#"\left[@\right]"#, #"\left[\frac{a}{b}\right]"#), (#"\left|@\right|"#, #"\left|x\right|"#),
        (#"\int_{@}^{}"#, #"\int_{a}^{b}"#), (#"\iint @"#, #"\iint"#), (#"\oint @"#, #"\oint"#), (#"\frac{d}{dx}@"#, #"\frac{d}{dx}"#),
        (#"\frac{\partial @}{\partial x}"#, #"\frac{\partial f}{\partial x}"#), (#"\sum_{n=1}^{\infty}@"#, #"\sum_{n}^{k}"#), (#"\prod_{n=1}^{\infty}@"#, #"\prod_{n}^{k}"#),
        (#"\lim_{x\to 0}@"#, #"\lim_{x\to0}"#), (#"\boxed{@}"#, #"\boxed{x}"#), (#"\vec{@}"#, #"\vec{a}"#), (#"\hat{@}"#, #"\hat{a}"#), (#"\overline{@}"#, #"\overline{ab}"#),
        (#"\begin{pmatrix}@ & \\ & \end{pmatrix}"#, #"\begin{pmatrix}a&b\\c&d\end{pmatrix}"#), (#"\begin{bmatrix}@ & \\ & \end{bmatrix}"#, #"\begin{bmatrix}a&b\\c&d\end{bmatrix}"#),
        (#"\begin{cases}@ & \\ & \end{cases}"#, #"\begin{cases}a\\b\end{cases}"#), (#"\begin{aligned}@ &= \\ &= \end{aligned}"#, #"\begin{aligned}a&=b\\&=c\end{aligned}"#),
        (#"\text{@}"#, #"\text{abc}"#),
    ]
    private static func names(_ s: String) -> [(put: String, shown: String)] { s.split(separator: " ").map { ("\($0) ", String($0)) } }
    private static let greek = names(#"\alpha \beta \gamma \delta \epsilon \zeta \eta \theta \lambda \mu \nu \xi \pi \rho \sigma \tau \phi \varphi \chi \psi \omega \Gamma \Delta \Theta \Lambda \Pi \Sigma \Phi \Psi \Omega"#)
    private static let symbols = names(#"\pm \times \div \cdot \neq \leq \geq \approx \equiv \propto \infty \partial \nabla \to \Rightarrow \Leftrightarrow \in \notin \subset \subseteq \cup \cap \emptyset \forall \exists \neg \land \lor \oplus \therefore \angle \perp \parallel \degree \cdots \mathbb{R}"#)
    private var pieces: [(put: String, shown: String)] { page == 0 ? Self.structures : page == 1 ? Self.greek : Self.symbols }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                FormulaView(tex: edit.tex, size: 30, own: edit.own)
                    .frame(maxWidth: .infinity).frame(height: 110)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.pane2))
                    .accessibilityLabel("Preview")
                LaTeXField(text: $edit.tex, remote: field)
                    .frame(height: 84)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.pane2))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.line))
                Toggle("On a line of its own", isOn: $edit.own).tint(Theme.accent)
                Picker("", selection: $page) {
                    Text("Structures").tag(0)
                    Text("Greek").tag(1)
                    Text("Symbols").tag(2)
                }
                .pickerStyle(.segmented)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 6)], spacing: 6) {
                        ForEach(pieces.indices, id: \.self) { i in
                            let p = pieces[i]
                            Button { field.put(p.put) } label: {
                                FormulaView(tex: p.shown, size: 17)
                                    .padding(4)
                                    .frame(maxWidth: .infinity).frame(height: 46)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.pane2))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(p.put.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespaces))
                        }
                    }
                }
            }
            .padding(16)
            .background(Theme.bg)
            .navigationTitle(edit.isNew ? "Equation" : "Edit equation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        edit.tex = Self.bare(edit.tex)
                        done(edit)
                        dismiss()
                    }
                    .disabled(edit.tex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .tint(Theme.accent)
    }

    /// Pasted with the signs around it: they are not part of the formula.
    static func bare(_ t: String) -> String {
        let s = t.trimmingCharacters(in: .whitespacesAndNewlines)
        for (a, b) in [("$$", "$$"), (#"\\["#, #"\\]"#), (#"\\("#, #"\\)"#), (#"\["#, #"\]"#), (#"\("#, #"\)"#), ("$", "$")]
        where s.count > a.count + b.count && s.hasPrefix(a) && s.hasSuffix(b) {
            return String(s.dropFirst(a.count).dropLast(b.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }
}

/// The LaTeX, always from the left and without corrections; the buttons put their piece where the cursor is.
private struct LaTeXField: UIViewRepresentable {
    @Binding var text: String
    let remote: Remote

    @MainActor final class Remote {
        weak var view: UITextView?
        /// `@` is where the cursor goes (and the selected words).
        func put(_ piece: String) {
            guard let v = view else { return }
            let inside = (v.text as NSString).substring(with: v.selectedRange)
            let from = v.selectedRange.location
            let at = (piece as NSString).range(of: "@")
            v.insertText(piece.replacingOccurrences(of: "@", with: inside))
            if at.location != NSNotFound { v.selectedRange = NSRange(location: from + at.location + (inside as NSString).length, length: 0) }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var changed: (String) -> Void
        init(_ f: @escaping (String) -> Void) { changed = f }
        func textViewDidChange(_ v: UITextView) { changed(v.text) }
    }

    func makeCoordinator() -> Coordinator { Coordinator { text = $0 } }

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.font = .monospacedSystemFont(ofSize: 17, weight: .regular)
        v.backgroundColor = .clear
        v.textColor = UIColor(Theme.ink)
        v.autocorrectionType = .no
        v.autocapitalizationType = .none
        v.spellCheckingType = .no
        v.smartQuotesType = .no
        v.smartDashesType = .no
        v.keyboardType = .asciiCapable
        v.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        v.text = text
        v.delegate = context.coordinator
        v.accessibilityIdentifier = "latexField"
        v.accessibilityLabel = "LaTeX"
        remote.view = v
        DispatchQueue.main.async { v.becomeFirstResponder() }
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) { if v.text != text { v.text = text } }
}
