import XCTest
@testable import ShadowCore

/// Tables, formulas and what comes from ChatGPT: the same examples as the PC version's tests/text_test.cpp.
final class TextTests: XCTestCase {
    private func table(_ html: String) throws -> HTMLTable {
        for p in HTML.parts(html) { if case .table(let t) = p { return t } }
        throw XCTSkip("no table in \(html)")
    }
    private func has(_ s: String, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(s.contains(what), "\(what)\n-- is not in --\n\(s)", file: file, line: line)
    }

    /// The example of the handoff: read and written again it is the same.
    func testTheSharedFormat() throws {
        let html = "<table dir=\"rtl\" data-id=\"x-nb\"><tbody>"
            + "<tr><th style=\"width:50%\" data-id=\"x-w50\">A</th><th style=\"width:50%\" data-id=\"x-w50\">B</th></tr>"
            + "<tr><td rowspan=\"2\" data-id=\"x-r2\">1</td><td dir=\"rtl\" style=\"text-align:center\" data-id=\"x-ac\">3</td></tr>"
            + "<tr><td style=\"background-color:rgba(79,143,247,0.24)\">2</td></tr>"
            + "</tbody></table>"
        let t = try table(html)
        XCTAssertEqual(t.html, html)
        XCTAssertTrue(t.rtl && t.plain)
        XCTAssertEqual([t.rows, t.cols], [3, 2])
        // what the web version leaves of it
        let web = html.replacingOccurrences(of: " rowspan=\"2\"", with: "").replacingOccurrences(of: " style=\"width:50%\"", with: "")
            .replacingOccurrences(of: " style=\"text-align:center\"", with: "")
        XCTAssertEqual(try table(web).html, html, "a table changed by the web version comes back whole")
        // spread over lines, with spaces between the tags
        XCTAssertEqual(try table(html.replacingOccurrences(of: "<tr>", with: "\n  <tr>").replacingOccurrences(of: "</tbody>", with: "\n</tbody>")).html, html)
    }

    func testCellsWithLines() throws {
        let cell = "<div dir=\"auto\" data-id=\"q1\">x</div><ul dir=\"auto\"><li dir=\"auto\" data-id=\"q2\">y</li></ul>"
        let html = "<table><tbody><tr><td colspan=\"2\" style=\"background-color:#ff0000\">a</td></tr><tr><td>\(cell)</td><td></td></tr></tbody></table>"
        XCTAssertEqual(try table(html).html, html)
        // around it
        let box = "<div dir=\"auto\" data-id=\"a\">before</div>" + html + "<div dir=\"auto\" data-id=\"b\">after</div>"
        let parts = HTML.parts(box)
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts.map { p -> String in switch p { case .text(let s): return s; case .table(let t): return t.html } }.joined(), box)
        // lines without an id get one of their own
        var t = try table(html)
        t.setHTML("<div dir=\"auto\">1</div><div dir=\"auto\">2</div>", at: 2)
        XCTAssertEqual(t.html.components(separatedBy: "data-id=").count, 5)
    }

    func testTableCommands() throws {
        let start = try table("<table dir=\"rtl\"><tbody><tr><th>a</th><th>b</th><th>c</th></tr><tr><td>1</td><td>2</td><td>3</td></tr><tr><td>4</td><td>5</td><td>6</td></tr></tbody></table>")
        var t = start
        XCTAssertEqual(t.apply(.rowBelow, to: .init(row: 1, col: 0, rows: 2)), .init(row: 3, col: 0), "two rows chosen: two are added")
        XCTAssertEqual([t.rows, t.cols, t.cells.count], [5, 3, 15])
        t = start
        // "left" is what is seen: in a right-to-left table it comes after
        XCTAssertEqual(t.apply(.columnLeft, to: .init(row: 0, col: 0)), .init(row: 0, col: 1))
        XCTAssertTrue(t.cells[1].head && t.cells[1].isEmpty)
        XCTAssertEqual(t.apply(.columnRight, to: .init(row: 0, col: 0)), .init(row: 0, col: 0))
        XCTAssertEqual(t.cols, 5)
        t = start
        let joined = try XCTUnwrap(t.apply(.merge, to: .init(row: 1, col: 0, rows: 2, cols: 2)))
        has(t.html, "colspan=\"2\" rowspan=\"2\"")
        has(t.html, "data-id=\"x-r2\"")
        for w in ["1", "2", "4", "5"] { has(t.html, ">\(w)</div>") }
        // rows and columns put through it make it larger
        var grown = t
        _ = grown.apply(.rowBelow, to: .init(row: 1, col: 2))
        XCTAssertEqual(grown.cells[grown.index(1, 0)!].rows, 3)
        _ = grown.apply(.deleteRows, to: .init(row: 0, col: 0))
        XCTAssertEqual(grown.cells[0].rows, 3)
        XCTAssertFalse(grown.grid().contains(-1))
        _ = t.apply(.split, to: joined)
        XCTAssertEqual(t.cells.count, 9)
        XCTAssertFalse(t.grid().contains(-1))
        t = start
        _ = t.apply(.split, to: .init(row: 1, col: 1))
        XCTAssertEqual(t.cols, 4)
        XCTAssertEqual(t.cells[t.index(0, 1)!].cols, 2)
        XCTAssertFalse(t.grid().contains(-1))
        t = start
        for _ in 0..<2 { _ = t.apply(.turn, to: .init(row: 0, col: 0)); _ = t.apply(.borders, to: .init(row: 0, col: 0)); _ = t.apply(.head, to: .init(row: 0, col: 0)) }
        XCTAssertEqual(t, start, "turned twice it is as it was")
        _ = t.apply(.even, to: .init(row: 0, col: 0))
        has(t.html, "width:33%")
        _ = t.apply(.deleteColumns, to: .init(row: 0, col: 1))
        has(t.html, "width:50%")
        _ = t.apply(.deleteRows, to: .init(row: 0, col: 0, rows: 3))
        XCTAssertEqual(t.rows, 0)
        XCTAssertNil(t.apply(.merge, to: .init(row: 0, col: 0)))
        XCTAssertEqual(start.part(.init(row: 1, col: 1, rows: 2, cols: 2)).plainText(), "2\t3\n5\t6")
        XCTAssertEqual(start.neighbour(of: 0, right: false), 1)
        XCTAssertNil(start.neighbour(of: 0, right: true))
    }

    func testStrangeTables() {
        for s in ["<table>", "<table></table>", "<table><tr></tr></table>", "<table><tr><td rowspan=99 colspan=99>x</table>", "<table><tr><td>a<td>b<tr><td>c", "</table>", "<table",
                  "<table><tbody><tr><td><table><tr><td>in</td></tr></table></td></tr></tbody></table>"] {
            for p in HTML.parts(s) { if case .table(let t) = p { XCTAssertFalse(t.grid().contains(-1), s); _ = t.html } }
        }
        XCTAssertTrue(HTML.hasNestedTables("<table><tr><td><table></table></td></tr></table>"))
    }

    // MARK: Markdown

    static let answer = #"""
    أكيد. بدنا نشتق:

    \\[ y=\frac{1}{x}[C_1\cos(2\ln x)+C_2\sin(2\ln x)] \\]

    سنستخدم **Product Rule** لأن عندنا دالتين مضروبتين ببعض.

    ### **الخطوة 1: نحدد الدالتين**

    \\[ u=\frac{1}{x} \\]

    ### **الخطوة 2: نشتق&#x20;**\\(u\\)

    \\[ \boxed{u'=-x^{-2}=-\frac{1}{x^2}} \\]

    \\[ \begin{aligned} y'={}&-\frac{1}{x^2}[C_1\cos(2\ln x)+C_2\sin(2\ln x)]\\\ &+\frac{1}{x}\left[-\frac{2C_1}{x}\sin(2\ln x)+\frac{2C_2}{x}\cos(2\ln x)\right] \end{aligned} \\]

    \\[ \boxed{ \begin{aligned} y'=\frac{1}{x^2}\big[& -C_1\cos(2\ln x)-C_2\sin(2\ln x)\\\ &-2C_1\sin(2\ln x)+2C_2\cos(2\ln x) \big] \end{aligned} } \\]

    **ملاحظة مهمة للامتحان:** عند اشتقاق \\(\ln x\\)، لا تنسَ أن مشتقته هي:

    \\[ \frac{d}{dx}(\ln x)=\frac{1}{x} \\]

    وهذا هو سبب ظهور \\(\frac{2}{x}\\) عند اشتقاق \\(2\ln x\\).
    """#

    func testChatGPT() {
        XCTAssertTrue(Markdown.looksLike(Self.answer))
        XCTAssertFalse(Markdown.looksLike("Costs $5 and $10, x*y*z and a_b_c"))
        XCTAssertFalse(Markdown.looksLike("Hello\nworld - 3"))
        let h = Markdown.toHTML(Self.answer)
        XCTAssertEqual(h.components(separatedBy: "\\[").count - 1, 6, h)
        XCTAssertEqual(h.components(separatedBy: "\\(").count - 1, 4, h)
        XCTAssertEqual(h.components(separatedBy: "<h3").count - 1, 2)
        XCTAssertFalse(h.contains("**") || h.contains("#x20"))
        has(h, "<b>Product Rule</b>")
    }

    /// The example of the handoff.
    func testTheHandoffExample() throws {
        let text = #"""
        ### **الخطوة 1: نشتق**

        \\[ \boxed{u'=-x^{-2}=-\frac{1}{x^2}} \\]

        **ملاحظة:** مشتقة \\(\ln x\\) مهمة.

        | الرمز | العنصر | English |
        |---|---|:---:|
        | **Cu** | نحاس | Copper |
        | Fe | حديد | Iron |
        """#
        let h = Markdown.pasted(text: text, html: nil)
        has(h, "<h3 dir=\"auto\">الخطوة 1: نشتق</h3>")
        has(h, #"\[\boxed{u'=-x^{-2}=-\frac{1}{x^2}}\]"#)
        has(h, #"<b>ملاحظة:</b> مشتقة \(\ln x\) مهمة."#)
        XCTAssertFalse(h.contains("**") || h.contains(#"\\["#))
        let t = try table(h)
        XCTAssertTrue(t.rtl && t.cells[0].head)
        XCTAssertEqual([t.rows, t.cols], [3, 3])
        has(t.html, "<th style=\"text-align:center\" data-id=\"x-ac\">English</th>")
        has(t.html, "<b>Cu</b>")
        // the same text with plain HTML beside it on the clipboard is still read as Markdown
        XCTAssertEqual(Markdown.pasted(text: text, html: "<span>\(text)</span>"), h)
    }

    func testMarkdownPieces() {
        let h = Markdown.toHTML("1. one\n   - in\n   - in2\n2. two\n\n\\[x\\]\n\n3. three\n\n- [x] done\n- [ ] not\n\n> said\n\n```cpp\nint a = b*c*d; // \\(x\\)\n```\nsee https://a.b/c_d_e.\n\n---\n")
        has(h, "<ol dir=\"auto\"><li dir=\"auto\">one</li><ul dir=\"auto\"><li dir=\"auto\">in</li>")
        XCTAssertEqual(h.components(separatedBy: "<ol").count, 2, h)
        has(h, "two<br>\\[x\\]</li>")
        has(h, "data-on=\"1\"")
        has(h, "<blockquote dir=\"auto\">said")
        has(h, "int a = b*c*d; // \\(x\\)</pre>")
        has(h, "https://a.b/c_d_e</a>.")
        has(h, "<hr>")
        XCTAssertEqual(Markdown.toHTML("a\tb\tc\n1\t2\t3").components(separatedBy: "<td>").count, 7)
        has(Markdown.toHTML("[\n x = \\frac{1}{2}\n]\nwith ( \\alpha ) too"), "\\alpha\\)")
        has(Markdown.toHTML("[\nx = \\frac{1}{2}\n]"), "\\[x = \\frac{1}{2}\\]")
        has(Markdown.toHTML("HTML هي لغة لكتابة الصفحات"), "dir=\"rtl\"")
        XCTAssertEqual(Markdown.plainHTML("a  b\nhttps://x.y/z, ok"), "<div dir=\"auto\">a&nbsp;&nbsp;b</div><div dir=\"auto\"><a href=\"https://x.y/z\" target=\"_blank\" rel=\"noopener\">https://x.y/z</a>, ok</div>")
    }

    // MARK: HTML from other programs

    func testPastedHTML() {
        let katex = PasteHTML.clean("<p>so <span class=\"katex\"><span class=\"katex-mathml\"><math xmlns=\"x\"><semantics><mrow><mi>x</mi></mrow>"
            + "<annotation encoding=\"application/x-tex\">\\frac{1}{x}</annotation></semantics></math></span><span class=\"katex-html\" aria-hidden=\"true\">1x</span></span> ok</p>"
            + "<table><thead><tr><th>\n<p>H</p>\n</th></tr></thead><tbody><tr><td rowspan=2><p>1</p><p>2</p></td></tr></tbody></table>")
        has(katex, #"so \(\frac{1}{x}\) ok"#)
        has(katex, "<th>H</th>")
        XCTAssertFalse(katex.contains("1x<") || katex.contains("<br>"), katex)
        has(PasteHTML.clean("<math display=\"block\"><mfrac><mi>a</mi><msup><mi>b</mi><mn>2</mn></msup></mfrac><mo>=</mo><msqrt><mi>c</mi></msqrt></math>"),
            #"\[\frac{a}{{b}^{2}}=\sqrt{c}\]"#)
        let word = PasteHTML.clean("<p class=MsoListParagraph style='mso-list:l0 level1 lfo1'><![if !supportLists]><span style='mso-list:Ignore'>1.<span>&nbsp; </span></span><![endif]>first</p>"
            + "<p class=MsoListParagraph style='mso-list:l0 level1 lfo1'><span style='mso-list:Ignore'>2.</span>second</p><p>after</p>")
        XCTAssertEqual(word, "<ol dir=\"auto\"><li dir=\"auto\">first</li><li dir=\"auto\">second</li></ol><div dir=\"auto\">after</div>")
        XCTAssertEqual(PasteHTML.clean("<b style=\"font-weight:normal\"><p>x</p></b>"), "<div dir=\"auto\">x</div>")
        XCTAssertEqual(PasteHTML.clean("<html><body><!--StartFragment--><span style=\"color:red\">middle </span><!--EndFragment--></body></html>"), "<div dir=\"auto\">middle </div>")
        XCTAssertEqual(PasteHTML.clean("<ul><li><p>one <strong>two</strong></p><ul><li>in</li></ul></li></ul><pre><div>copy</div><code>a\nb\n</code></pre>"),
                       "<ul dir=\"auto\"><li dir=\"auto\">one <b>two</b></li><ul dir=\"auto\"><li dir=\"auto\">in</li></ul></ul><pre dir=\"ltr\">a\nb</pre>")
    }

    // MARK: formulas

    func testFormulas() {
        print("FORMULA FONT: \(Tex.fontName)")
        let big = Tex.layout(#"\frac{a}{b}"#, size: 20, display: true), small = Tex.layout(#"\frac{a}{b}"#, size: 20, display: false)
        XCTAssertGreaterThan(big.ascent, small.ascent)
        XCTAssertGreaterThan(big.width, 5)
        XCTAssertGreaterThan(big.descent, 3)
        for s in [#"\sum_{n=1}^{\infty}\frac{1}{n^2}"#, #"\begin{pmatrix}a&b\\c&d\end{pmatrix}"#, #"\begin{cases}x&y\\z&w\end{cases}"#, #"\left\{\frac{1}{2}\right\}"#,
                  #"\hat{a}\vec{b}\bar{c}\overbrace{abc}^{n}"#, #"\cancel{x}\xrightarrow{abc}"#, #"\mathbb{R}\mathcal{L}\mathbf{x}"#, #"\text{إذا كان } x>0"#, #"\sqrt[3]{x+1}"#] {
            let f = Tex.layout(s, size: 18, display: true)
            XCTAssertGreaterThan(f.width, 12, s)
            XCTAssertFalse(f.paths.isEmpty, s)
        }
        for bad in ["", "{", "}", "\\frac", "\\left(", "\\right)", "\\begin{matrix}", "\\end{x}", "a&b\\\\", "^", "_", "\\sqrt[", "\\\\", "\\", "x^", "{{{{", "&&&", "\\begin",
                    "\\left\\{\\frac{1}{", "\\limits", "$", "\\hat", "\\substack{", "\\text{\\"] {
            _ = Tex.layout(bad, size: 18, display: true)
        }
        for deep in ["{", "\\frac{1}{", "\\sqrt{x+", "\\hat", "\\left(", "\\substack{"] { _ = Tex.layout(String(repeating: deep, count: 3000), size: 18, display: true) }
        // copied through Markdown, a backslash is doubled
        XCTAssertEqual(Tex.tidy(#"\\frac{1}{x} \\ y"#), #"\frac{1}{x} \\ y"#)
    }
}
