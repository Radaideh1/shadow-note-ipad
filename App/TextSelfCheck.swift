import UIKit
import ShadowCore

/// Run by the screen tests only (`-uitest`): text read, edited and written back as the page file has it. The result
/// becomes the title of a test page.
@MainActor
enum TextSelfCheck {
    static let table = "<table dir=\"rtl\" data-id=\"x-nb\"><tbody>"
        + "<tr><th style=\"width:50%\" data-id=\"x-w50\">A</th><th style=\"width:50%\" data-id=\"x-w50\">B</th></tr>"
        + "<tr><td rowspan=\"2\" data-id=\"x-r2\">1</td><td dir=\"rtl\" style=\"text-align:center\" data-id=\"x-ac\">3</td></tr>"
        + "<tr><td style=\"background-color:rgba(79,143,247,0.24)\">2</td></tr></tbody></table>"

    static let chat = #"""
    ### **الخطوة 1: نشتق**

    \\[ \boxed{u'=-x^{-2}=-\frac{1}{x^2}} \\]

    **ملاحظة:** مشتقة \\(\ln x\\) مهمة.

    | الرمز | العنصر | English |
    |---|---|:---:|
    | **Cu** | نحاس | Copper |
    | Fe | حديد | Iron |
    """#

    static let page = "<h2 dir=\"auto\" data-id=\"p1\">Second order equations</h2>"
        + "<div dir=\"auto\" data-id=\"p2\">The roots are \\(r=\\frac{-b\\pm\\sqrt{b^2-4ac}}{2a}\\) and then:</div>"
        + "<div dir=\"ltr\" data-id=\"p3\">\\[\\int_0^1 x^2\\,dx=\\left[\\frac{x^3}{3}\\right]_0^1=\\sum_{n=1}^{\\infty}\\frac{a_n}{2^n}\\]</div>"
        + "<table dir=\"rtl\"><tbody><tr><th>الرمز</th><th>العنصر</th><th>المعادلة</th></tr>"
        + "<tr><td>Cu</td><td>نحاس</td><td>\\(E=mc^2\\)</td></tr><tr><td>Fe</td><td style=\"background-color:rgba(63,191,127,0.24)\">حديد</td><td>12.5</td></tr></tbody></table>"
        + "<div dir=\"auto\" data-id=\"p4\">بعد الجدول: \\(\\begin{pmatrix}a&amp;b\\\\c&amp;d\\end{pmatrix}\\) مصفوفة</div>"

    /// "" when all is well, else what went wrong first.
    static func run() -> String {
        var wrong: [String] = []
        func same(_ a: String, _ b: String, _ what: String) { if a != b { wrong.append("\(what): \(a) INSTEAD OF \(b)"); NSLog("SNCHECK %@", wrong.last ?? "") } }
        func yes(_ v: Bool, _ what: String) { if !v { wrong.append(what); NSLog("SNCHECK %@", what) } }
        func box(_ h: String, _ w: CGFloat = 500) -> BoxEditor { BoxEditor(html: h, width: w, light: false, direction: nil) }

        for h in ["<div dir=\"auto\" data-id=\"a1\">one <b>two</b> \\(\\frac{1}{x}\\) end</div><div dir=\"rtl\" data-id=\"a2\" style=\"text-align:center\">ثلاثة</div>",
                  "<div dir=\"auto\" data-id=\"a1\">\\[a&lt;b\\]</div>",
                  "<div dir=\"auto\" data-id=\"a1\">&nbsp;&nbsp;x&nbsp;&nbsp;&nbsp;y&nbsp;</div><div dir=\"auto\" data-id=\"a2\"><br></div><div dir=\"auto\" data-id=\"a3\">z</div>",
                  "<pre dir=\"ltr\" data-id=\"a1\">int a;\n  b \\(x\\)</pre><div dir=\"auto\" data-id=\"a2\">l1<br>l2</div>",
                  "<ol dir=\"auto\"><li dir=\"auto\" data-id=\"a1\">one</li><li dir=\"auto\" data-id=\"a2\">two</li></ol><div dir=\"auto\" data-id=\"a3\"><span style=\"background-color:rgba(1,2,3,0.5)\">s</span></div>"] {
            same(RichText.html(from: RichText.attributed(h)), h, "text")
        }
        // the handoff's table: every cell opened and changed, and Undo
        let b = box(table)
        yes(b.finish() == table, "table untouched")
        for i in 0..<5 {
            b.go(BoxSpot(part: 0, cell: i), .end)
            b.insert(words: "x")
            b.undo()
            yes(b.canRedo, "redo")
        }
        same(b.finish(), table, "table after undo")
        b.go(BoxSpot(part: 0, cell: 0), .end)
        b.format(.select(.row))
        b.format(.table(.merge))
        b.format(.table(.split))
        b.undo(); b.undo()
        same(b.finish(), table, "merge, split, undo")
        // Tab walks on, and makes a row after the last cell
        let t = box("<table dir=\"rtl\"><tbody><tr><td>1</td><td>2</td></tr></tbody></table>")
        t.go(BoxSpot(part: 0, cell: 0), .start)
        t.tab(back: false)
        yes(t.spot.cell == 1, "tab to the next cell")
        t.tab(back: false)
        yes(t.spot.cell == 2 && t.table?.rows == 2, "tab after the last cell")
        // pasted cells come out as they went in, in a text and in cells
        let p = box("<div dir=\"auto\" data-id=\"q\">before</div>")
        p.fill(html: Markdown.pasted(text: chat, html: nil))
        let made = p.finish()
        yes(made.contains("before"), "the words it was pasted behind")
        yes(made.contains("<table dir=\"rtl\">") && made.contains("\\[\\boxed") && !made.contains("**"), "pasted answer: \(made)")
        // several lines changed together keep ids of their own
        let l = box("<div dir=\"auto\">a</div><div dir=\"auto\">b</div>")
        l.words.selectedRange = NSRange(location: 0, length: 3)
        l.format(.bullets)
        let ids = l.finish().components(separatedBy: "data-id=\"").dropFirst().map { $0.prefix { $0 != "\"" } }
        yes(ids.count == 2 && Set(ids).count == 2, "ids")
        // highlight on and off leaves no colour behind
        let c = box("<div dir=\"auto\" data-id=\"h\">word</div>")
        c.words.selectedRange = NSRange(location: 0, length: 4)
        c.format(.highlight("#fff3a3"))
        c.words.selectedRange = NSRange(location: 0, length: 4)
        c.format(.highlight(nil))
        same(c.finish(), "<div dir=\"auto\" data-id=\"h\">word</div>", "highlight")
        return wrong.first.map { "\(wrong.count) wrong: " + String($0.prefix(170)) } ?? ""
    }
}
