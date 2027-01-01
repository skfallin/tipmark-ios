import Testing
import UIKit
@testable import Tipmark

@MainActor struct ObjectRenderTests {
    @Test func everyKindDrawsPixels() async throws {
        let s = try await session(), l = s.content.activeLayer
        let blob = try await s.put(solid(.red), ext: "png")
        let kinds: [ObjectKind] = [
            .image(blob), .text("Ciao", TextStyle()), .table([["a", "b"], ["c", "d"]]),
            .link(LinkCard(url: URL(string: "https://example.com")!, title: "Esempio")), .video(blob, poster: blob),
            .latex("\\frac{a}{b}", size: 24), .audio(AudioClip(blob: blob, start: .now, duration: 65)), .tape(color: "#FFCC00", revealed: false),
        ]
        for k in kinds {
            let o = CanvasObject(layer: l, frame: CGRect(x: 0, y: 0, width: 200, height: 120), kind: k)
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
            let im = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 120), format: f).image { ObjectRenderer.draw(o, assets: s.assets, in: $0.cgContext) }
            let hit = (0..<200).contains { x in (0..<120).contains { y in (x + y) % 3 == 0 && pixel(im, x, y).a > 0.2 } }
            #expect(hit, "\(k) non disegna niente")
        }
    }
    @Test func invalidLatexShowsMessage() {
        #expect(ObjectRenderer.latexError("\\frac{a}{") != nil)
        #expect(ObjectRenderer.latexError("x^2") == nil)
    }
    @Test func linkOnlyHttp() {
        for bad in ["javascript:alert(1)", "file:///etc/passwd", "data:text/html,x", ""] { #expect(Links.url(bad) == nil, "\(bad)") }
        #expect(Links.url("https://example.com/a")?.host() == "example.com")
        #expect(Links.url("example.com")?.scheme == "https")
    }
}
