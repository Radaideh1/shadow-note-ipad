#if canImport(CoreGraphics) && canImport(CoreText)
import XCTest
import CoreGraphics
@testable import ShadowCore

final class SVGTests: XCTestCase {
    /// RGBA (0…255) of the pixel at x, y (top-left origin) of an image.
    private func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> (Int, Int, Int, Int) {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let i = (y * w + x) * 4
        return (Int(px[i]), Int(px[i + 1]), Int(px[i + 2]), Int(px[i + 3]))
    }

    private func filled(_ img: CGImage) -> Int {
        let w = img.width, h = img.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        var n = 0
        for i in stride(from: 3, to: px.count, by: 4) where px[i] > 20 { n += 1 }
        return n
    }

    let sample = """
    <svg xmlns="http://www.w3.org/2000/svg" width="200" height="100" viewBox="0 0 200 100" font-family="Helvetica Neue,Helvetica,Arial,sans-serif">
    <rect x="10" y="10" width="30" height="30" rx="4" fill="#ff0000"/>
    <circle cx="25" cy="70" r="12" fill="rgba(0,255,0,1)"/>
    <path d="M60,10 H70 A20,20 0 0 1 70,50 H60 Z" fill="#0000ff"/>
    <line x1="100" y1="5" x2="100" y2="95" stroke="#ffffff" stroke-width="4"/>
    <g transform="translate(120 0)"><rect x="10" y="10" width="20" height="20" fill="#ffff00"/></g>
    <g opacity=".5"><rect x="160" y="10" width="20" height="20" fill="#ffffff"/></g>
    <text x="150" y="85" fill="#ffffff" font-size="20" text-anchor="middle" font-weight="700">Hi Ω</text>
    </svg>
    """

    func testShapesColoursAndPlaces() throws {
        let svg = try XCTUnwrap(SVGImage(string: sample))
        XCTAssertEqual(svg.width, 200); XCTAssertEqual(svg.height, 100)
        let img = try XCTUnwrap(svg.image(scale: 1))
        XCTAssertEqual(img.width, 200); XCTAssertEqual(img.height, 100)
        let red = pixel(img, 25, 25); XCTAssertGreaterThan(red.0, 200); XCTAssertLessThan(red.1, 40)
        let green = pixel(img, 25, 70); XCTAssertGreaterThan(green.1, 200)
        let arc = pixel(img, 82, 30); XCTAssertGreaterThan(arc.2, 200, "inside the arc's bulge")
        XCTAssertLessThan(pixel(img, 95, 30).3, 20, "outside the arc (radius 20 from x=70)")
        XCTAssertGreaterThan(pixel(img, 100, 50).0, 200, "the line")
        let moved = pixel(img, 140, 20); XCTAssertGreaterThan(moved.0, 200); XCTAssertGreaterThan(moved.1, 200, "group moved by translate")
        XCTAssertLessThan(pixel(img, 20, 20 + 0).2, 40)
        let half = pixel(img, 170, 20); XCTAssertEqual(Double(half.3), 128, accuracy: 20, "group opacity .5")
        // the text left something white around its middle
        var text = 0
        for x in 125...175 { for y in 68...86 where pixel(img, x, y).3 > 100 { text += 1 } }
        XCTAssertGreaterThan(text, 60)
        // sharper at a bigger scale, same picture
        let big = try XCTUnwrap(svg.image(scale: 3))
        XCTAssertEqual(big.width, 600)
        XCTAssertGreaterThan(pixel(big, 75, 75).0, 200)
    }

    func testDataURLsLikeTheWebApp() throws {
        let url = SVGImage.dataURL(svg: sample)
        XCTAssertTrue(SVGImage.isSVGDataURL(url))
        let svg = try XCTUnwrap(SVGImage(dataURL: url))
        XCTAssertEqual(svg.width, 200)
        XCTAssertNil(SVGImage(string: "<html></html>"))
    }

    func testPathsWithEveryCommand() {
        let p = SVGImage.path("M10,10 h20 v20 l-5,5 L5,40 C5,50 15,50 15,40 S25,30 25,40 Q30,50 35,40 T45,40 a5,5 0 1 0 10,0 z m60,0 l10,10")
        let b = p.boundingBoxOfPath
        XCTAssertEqual(b.minX, 5, accuracy: 0.5)
        XCTAssertEqual(b.maxX, 80, accuracy: 0.5, "the last move and line after z")
        XCTAssertGreaterThan(b.maxY, 44)
        // numbers glued together and exponents
        let q = SVGImage.path("M0 0L10-5l.5.5 1e1 0")
        XCTAssertEqual(q.boundingBoxOfPath.maxX, 20.5, accuracy: 0.01)
        XCTAssertEqual(q.boundingBoxOfPath.minY, -5, accuracy: 0.01)
    }

    func testAMyTemplateFromTheWebWithInkImageAndArabic() throws {
        // a 4×4 red PNG, inside a template saved on the web (ink, picture, right-to-left text)
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAEUlEQVR4XmP8z4AATEhsPBwAM9EBB8XE3yEAAAAASUVORK5CYII="
        let s = """
        <svg xmlns="http://www.w3.org/2000/svg" width="120" height="80" viewBox="0 0 120 80" font-family="Helvetica Neue,Helvetica,Arial,sans-serif"><g transform="translate(-10 -10)">\
        <image href="data:image/png;base64,\(png)" x="10" y="10" width="40" height="40" preserveAspectRatio="none"/>\
        <g fill="none" stroke="#f2f2f2" stroke-linecap="round" stroke-linejoin="round"><path d="M60,20C70,10 80,30 90,20" stroke-width="3"/></g>\
        <text x="125" y="80" font-size="16" fill="#f2f2f2" direction="rtl">قانون أوم &amp; Ohm</text></g></svg>
        """
        let svg = try XCTUnwrap(SVGImage(string: s))
        let img = try XCTUnwrap(svg.image(scale: 2))
        XCTAssertGreaterThan(pixel(img, 30, 30).0, 200, "the picture inside the template")
        XCTAssertGreaterThan(filled(img), 2000)
    }

    /// Every template of the web app draws, quickly.
    func testAllWebTemplatesDraw() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../App/Resources/templates.json").standardized
        let data = try Data(contentsOf: url)
        let lib = try XCTUnwrap(JSON.parse(data).object)
        let list = try XCTUnwrap(lib["templates"]?.array)
        XCTAssertGreaterThanOrEqual(list.count, 80)
        let start = Date()
        for t in list {
            let o = try XCTUnwrap(t.object)
            let name = o["name"]?.string ?? "?"
            let svg = try XCTUnwrap(SVGImage(string: o["svg"]?.string ?? ""), "\(name) parses")
            XCTAssertEqual(Double(svg.width), o["w"]?.double ?? 0, accuracy: 0.01)
            let img = try XCTUnwrap(svg.image(scale: 1), "\(name) draws")
            XCTAssertGreaterThan(filled(img), 200, "\(name) has something on it")
        }
        print("SVG timing: \(list.count) templates drawn in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    }
}
#endif
