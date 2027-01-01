import Testing
import UIKit
import PencilKit
@testable import Tipmark

@MainActor struct ExportTests {
    let box = CGRect(x: 1000, y: 1000, width: 100, height: 100)
    /// Tratto rosso orizzontale a y=1050 sul livello 1, immagine blu sul livello 2.
    func layered() async throws -> NoteSession {
        let s = try await session(), l = s.content.activeLayer
        let b = try await s.put(solid(.blue), ext: "png")
        s.ink(l, PKDrawing(strokes: [hline(1000, 1050, 100)]))
        s.edit("Livello") { n in
            let up = NoteLayer(name: "Livello 2"); n.content.layers.append(up)
            n.content.objects.append(CanvasObject(layer: up.id, frame: CGRect(x: 1030, y: 1030, width: 40, height: 40), kind: .image(b)))
        }
        return s
    }
    func shot(_ s: NoteSession, transparent: Bool = false) async throws -> UIImage {
        let im = await NoteRenderer.image(NoteSnapshot(state: s.state, assets: s.assets), rect: box, scale: 1, transparent: transparent)
        return try #require(im)
    }
    @Test func imageAboveAndBelowInkByPixel() async throws {
        let s = try await layered()
        var p = pixel(try await shot(s), 50, 50); #expect(p.b > 0.8 && p.r < 0.3)
        let left = pixel(try await shot(s), 15, 50); #expect(left.r > 0.6 && left.b < 0.5)
        s.edit("Ordine") { $0.content.layers.reverse() }
        p = pixel(try await shot(s), 50, 50); #expect(p.r > 0.6 && p.b < 0.5)
        await s.close()
        let r = try await NoteSession(library: s.library, id: s.id)
        p = pixel(try await shot(r), 50, 50); #expect(p.r > 0.6 && p.b < 0.5)
    }
    @Test func hiddenLayerNotExported() async throws {
        let s = try await layered()
        s.edit("Nascondi") { $0.content.layers[1].hidden = true }
        let p = pixel(try await shot(s), 50, 35); #expect(p.r > 0.95 && p.b > 0.95 && p.g > 0.95)
    }
    @Test func transparentPNGHasAlpha() async throws {
        let s = try await layered(), png = try #require(try await shot(s, transparent: true).pngData()), im = try #require(UIImage(data: png))
        #expect(pixel(im, 5, 5).a == 0); #expect(pixel(im, 50, 35).a == 1)
    }
    @Test func pdfInkIsVector() async throws {
        let s = try await session(), l = s.content.activeLayer
        s.ink(l, PKDrawing(strokes: [hline(1000, 1050, 100)]))
        let d = try await NoteRenderer.pdf(NoteSnapshot(state: s.state, assets: s.assets), rects: [box, box])
        let doc = try #require(CGPDFDocument(CGDataProvider(data: d as CFData)!)); #expect(doc.numberOfPages == 2)
        var res: CGPDFDictionaryRef?, x: CGPDFDictionaryRef?
        #expect(CGPDFDictionaryGetDictionary(try #require(doc.page(at: 1)?.dictionary), "Resources", &res))
        let images = res.map { CGPDFDictionaryGetDictionary($0, "XObject", &x) } == true ? CGPDFDictionaryGetCount(x!) : 0
        #expect(images == 0)
        // E il tratto c'è davvero, al suo posto.
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        let im = UIGraphicsImageRenderer(size: box.size, format: f).image { c in UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: box.size)); NoteRenderer.draw(doc.page(at: 1)!, in: CGRect(origin: .zero, size: box.size), c.cgContext) }
        #expect(pixel(im, 50, 50).g < 0.5); #expect(pixel(im, 50, 20).g > 0.9)
    }
    @Test(arguments: [PKInk.InkType.pen, .monoline, .fountainPen], [3, 6, 14] as [CGFloat]) func vectorMatchesPencilKit(_ t: PKInk.InkType, _ w: CGFloat) {
        let pts = (0...30).map { PKStrokePoint(location: CGPoint(x: 20 + 5 * CGFloat($0), y: 50 + 25 * sin(CGFloat($0) / 5)), timeOffset: Double($0) * 0.01, size: CGSize(width: w, height: w), opacity: 1, force: 1, azimuth: 0.7, altitude: 1) }
        let d = PKDrawing(strokes: [PKStroke(ink: PKInk(t, color: .black), path: PKStrokePath(controlPoints: pts, creationDate: .now))]), r = CGRect(x: 0, y: 0, width: 200, height: 100)
        let f = UIGraphicsImageRendererFormat(); f.scale = 4
        let mine = UIGraphicsImageRenderer(size: r.size, format: f).image { InkVector.draw(d, rect: r, in: $0.cgContext) }
        func area(_ im: UIImage) -> Double {
            var p = [UInt8](repeating: 0, count: 800 * 400)
            CGContext(data: &p, width: 800, height: 400, bitsPerComponent: 8, bytesPerRow: 800, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)!.draw(im.cgImage!, in: CGRect(x: 0, y: 0, width: 800, height: 400))
            return p.reduce(0) { $0 + Double($1) }
        }
        let k = area(mine) / area(d.image(from: r, scale: 4)); #expect(k > 0.85 && k < 1.2, "\(k)")
    }
    @Test func largePhotoIsDownsampledOriginalKept() async throws {
        let s = try await session(), d = solid(.green, 8064, 6048), b = try await s.put(d, ext: "png")
        let im = try #require(s.assets.image(b)); #expect(max(im.size.width, im.size.height) <= 4096)
        #expect(try s.package.data(b) == d); #expect(Assets.size(of: d) == CGSize(width: 8064, height: 6048))
    }
    @Test func fileNames() {
        #expect(FileName.safe("a/b") == "a-b"); #expect(FileName.safe("") == "Senza titolo"); #expect(FileName.safe("📐", ext: "png") == "📐.png")
        #expect(FileName.safe("Note", ext: "md", avoiding: ["note.md", "Note 2.md"]) == "Note 3.md"); #expect(FileName.safe("../x") == "-x" || FileName.safe("../x") == "x")
        #expect(FileName.safe(String(repeating: "è", count: 400)).utf8.count <= 180)
        for n in [".nascosto", ".\u{301}nascosto", "..\u{301}.\u{301}x", "\0.x", "/\u{301}x"] {
            let s = FileName.safe(n); #expect(s.utf8.first != 46 && !s.utf8.contains(47) && !s.utf8.contains(0))
        }
        #expect(FileName.safe(".\u{301}") == "Senza titolo"); #expect(FileName.safe(". .nascosto") == "nascosto"); #expect(FileName.safe("a", ext: "  ") == "a")
        #expect(FileName.safe("a", ext: "p/../n\0g") == "a.p-..-n-g"); #expect(FileName.safe("a", ext: "/\u{301}x").utf8.contains(47) == false)
        #expect(FileName.safe(String(repeating: "è", count: 400), ext: String(repeating: "x", count: 400), avoiding: ["a"]).utf8.count <= 221)
    }
}
