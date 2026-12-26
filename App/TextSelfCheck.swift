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

    /// A small picture for the checks: a blue field with a yellow spot.
    static let picture: JSON = {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        let i = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 150), format: f).image { c in
            UIColor(rgb: 0x2f6fed).setFill()
            c.fill(CGRect(x: 0, y: 0, width: 300, height: 150))
            UIColor(rgb: 0xffd23f).setFill()
            c.cgContext.fillEllipse(in: CGRect(x: 20, y: 20, width: 60, height: 60))
        }
        return PictureMaker.record(i) ?? .null
    }()

    /// The page of a box with a picture in it, as the PC version writes it.
    static func picturePage(_ p: JSON) -> (blocks: [JSON], images: [JSON]) {
        var m = p.object ?? [:]
        m["id"] = "p1"; m["in"] = "b1"; m["x"] = 90; m["y"] = 160
        let html = "<div dir=\"rtl\" data-id=\"l1\">كلام قبل الصورة</div><div dir=\"rtl\" data-id=\"l2\"><img data-id=\"x-p1\" width=\"300\" height=\"150\"></div><div dir=\"auto\" data-id=\"l3\">كلام بعد الصورة</div>"
        let big = "<div dir=\"auto\" data-id=\"o1\">From OneNote</div><div dir=\"auto\" data-id=\"o2\"><span style=\"font-size:24px;font-family:'Calibri'\"><br></span></div><div dir=\"auto\" data-id=\"o3\">after a tall empty line</div>"
        return ([.object(["id": "b1", "x": 64, "y": 130, "w": 460, "html": .string(html)]),
                 .object(["id": "b2", "x": 64, "y": 480, "w": 460, "fs": 15, "lh": 0, "html": .string(big)])], [.object(m)])
    }

    private static func pictures(_ same: (String, String, String) -> Void, _ yes: (Bool, String) -> Void) {
        func box(_ h: String, _ w: CGFloat = 460) -> BoxEditor { BoxEditor(html: h, width: w, light: false, direction: nil) }
        func bare(_ h: String) -> String { PasteHTML.withoutIds(h).replacingOccurrences(of: "x-" + id, with: "x-P") }
        let id = picture["id"]?.string ?? ""
        let pic = "<img data-id=\"x-P\" width=\"300\" height=\"150\">", own = pic.replacingOccurrences(of: "x-P", with: "x-" + id)
        func line(_ d: String, _ s: String, _ style: String = "") -> String { "<div dir=\"\(d)\"\(style)>\(s)</div>" }
        let mid = " style=\"text-align:center\""

        let page = "<div dir=\"auto\" data-id=\"l1\">a</div><div dir=\"rtl\" data-id=\"l2\" style=\"text-align:center\"><img data-id=\"x-none\" width=\"300\" height=\"150\"></div><div dir=\"auto\" data-id=\"l3\">b</div>"
        same(RichText.html(from: RichText.attributed(page)), page, "picture read and written")
        yes(RichText.attributed("<div><img src=\"x.png\" width=\"3\" height=\"3\">a</div>").string == "a", "a picture that is not ours")

        // at the cursor: before, the picture, after
        let a = box(line("auto", "onetwo"))
        a.words.selectedRange = NSRange(location: 3, length: 0)
        a.putPicture(picture)
        a.insert(words: "X")
        same(bare(a.finish()), line("auto", "one") + line("ltr", pic) + line("auto", "Xtwo"), "picture in a line")
        a.undo(); a.undo()
        same(bare(a.finish()), line("auto", "onetwo"), "picture undone")
        // at the end of Arabic words: at their side, with an empty line after it
        let b = box(line("auto", "كلام"))
        b.putPicture(picture)
        same(bare(b.finish()), line("auto", "كلام") + line("rtl", pic) + line("auto", "<br>"), "picture after Arabic")
        // selected, moved to the middle, larger than the box, deleted
        b.pick(id)
        yes(b.picked != nil, "picture selected")
        b.format(.align("center"))
        b.sizePicked(corner: 2, dx: 0, dy: 0, state: .began)
        b.sizePicked(corner: 2, dx: 100, dy: 50, state: .changed)
        b.sizePicked(corner: 2, dx: 300, dy: 150, state: .changed)
        b.sizePicked(corner: 2, dx: 300, dy: 150, state: .ended)
        same(bare(b.finish()), line("auto", "كلام") + line("rtl", pic.replacingOccurrences(of: "300", with: "600").replacingOccurrences(of: "150", with: "300"), mid) + line("auto", "<br>"), "picture made larger")
        yes(b.width == 600, "the box grew with it: \(b.width)")
        b.undo()
        yes(b.width == 460 && TextPictures.tags(b.finish()).first?.w == 300, "one step back")
        b.pick(id)
        b.deletePicked()
        same(bare(b.finish()), line("auto", "كلام") + line("auto", "<br>"), "picture deleted")
        // to another line, with its side; the line it leaves goes
        let c = box(line("auto", "one") + line("ltr", own, mid) + line("auto", "two"))
        c.pick(id)
        c.movePicked(to: CGPoint(x: 20, y: c.bounds.height - 3))
        same(bare(c.finish()), line("auto", "one") + line("auto", "two") + line("ltr", pic, mid), "picture moved down")
        c.movePicked(to: CGPoint(x: 20, y: 2))
        same(bare(c.finish()), line("ltr", pic, mid) + line("auto", "one") + line("auto", "two"), "picture moved up")
        // in a list: under the words of the item
        let l = box("<ol dir=\"auto\"><li dir=\"auto\">one</li><li dir=\"auto\">two</li></ol>")
        l.words.selectedRange = NSRange(location: ("1. one" as NSString).length, length: 0)
        l.putPicture(picture)
        same(bare(l.finish()), "<ol dir=\"auto\"><li dir=\"auto\">one<br>\(pic)</li><li dir=\"auto\">two</li></ol>", "picture in a list")
        l.pick(id)
        l.deletePicked()
        same(bare(l.finish()), "<ol dir=\"auto\"><li dir=\"auto\">one</li><li dir=\"auto\">two</li></ol>", "picture out of a list")
        // in a cell: not wider than it
        let t = box("<table><tbody><tr><th style=\"width:50%\">1</th><th style=\"width:50%\">2</th></tr></tbody></table>", 300)
        t.go(BoxSpot(part: 0, cell: 1), .end)
        t.putPicture(picture)
        yes((TextPictures.tags(t.finish()).first?.w ?? 999) <= 140 && t.width == 300, "picture in a cell: \(t.finish())")
        // a new box begins with it
        let n = box("", 200)
        n.putPicture(picture)
        same(bare(n.finish()), line("ltr", pic) + line("auto", "<br>"), "a box with a picture")
        yes(n.width == 460, "its width")
        // a copy has a picture of its own
        let copy = TextPictureStore.adopt(own)
        yes(TextPictures.tags(copy).count == 1 && !copy.contains(id), "copied picture")
        // the font of words stays, however its name is quoted
        let font = "<div dir=\"auto\" data-id=\"f1\"><span style=\"font-family:'Calibri'\">abc</span></div>"
        same(RichText.html(from: RichText.attributed(font)), font, "font of words")
        same(RichText.html(from: RichText.attributed(font.replacingOccurrences(of: "'", with: "&quot;"))), font, "font in other quotes")
        // OneNote's boxes: the size of an empty line stays
        let o = picturePage(picture).blocks[1]
        let e = BoxEditor(html: o["html"]?.string ?? "", width: 460, look: BoxLook(light: false, block: o), direction: nil)
        e.insert(words: "!")
        same(e.finish(), (o["html"]?.string ?? "").replacingOccurrences(of: "empty line", with: "empty line!"), "a tall empty line")
    }

    /// "" when all is well, else what went wrong first.
    static func run() -> String {
        var wrong: [String] = []
        func same(_ a: String, _ b: String, _ what: String) { if a != b { wrong.append("\(what): \(a) INSTEAD OF \(b)"); NSLog("SNCHECK %@", wrong.last ?? "") } }
        func yes(_ v: Bool, _ what: String) { if !v { wrong.append(what); NSLog("SNCHECK %@", what) } }
        func box(_ h: String, _ w: CGFloat = 500) -> BoxEditor { BoxEditor(html: h, width: w, light: false, direction: nil) }

        for h in ["<div dir=\"auto\" data-id=\"a1\">one <b>two</b> \\(\\frac{1}{x}\\) end</div><div dir=\"rtl\" data-id=\"a2\" style=\"text-align:center\">ثلاثة</div>",
                  "<div dir=\"auto\" data-id=\"a1\">\\[a&lt;b\\]</div>",
                  "<div dir=\"auto\" data-id=\"a1\">&nbsp;&nbsp;x &nbsp;&nbsp;y&nbsp;</div><div dir=\"auto\" data-id=\"a2\"><br></div><div dir=\"auto\" data-id=\"a3\">z</div>",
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
        pictures(same, yes)
        return wrong.first.map { "\(wrong.count) wrong: " + String($0.prefix(170)) } ?? ""
    }
}
