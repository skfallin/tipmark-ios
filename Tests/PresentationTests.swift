import Testing
import UIKit
import PencilKit
@testable import Tipmark

@MainActor struct PresentationTests {
    @Test func laserTrailShrinksAndKeepsTheTipWhileDown() {
        let l = Laser()
        l.add([CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0)], first: true, now: 0)
        l.add([CGPoint(x: 20, y: 0)], first: false, now: 0.5)
        l.trim(now: Laser.life + 0.1)
        #expect(l.path.boundingBox.minX == 20)
        l.trim(now: 9); #expect(!l.path.isEmpty, "la punta resta finché la penna è giù")
        l.lift(now: 9); l.trim(now: 9 + Laser.life + 0.1); #expect(l.path.isEmpty)
    }
    @Test func laserNeverEntersTheNote() async throws {
        let c = CanvasController(session: try await session()), before = c.session.content, r = c.session.state.revision
        c.fingerDraws = true; c.use(.laser); defer { c.use(.ink) }
        #expect(c.claims(CGPoint(x: 100, y: 100), pen: true))
        c.dragBegan(at: .zero); c.dragMoved([.zero, CGPoint(x: 50, y: 50)]); c.dragEnded([.zero, CGPoint(x: 50, y: 50)], cancelled: false)
        #expect(c.session.content == before && c.session.state.revision == r && !c.session.canUndo && !c.session.isDirty)
    }
    /// Lo schermo esterno mostra il centro della nota, si aggiorna in fretta, e staccarlo non tocca la nota.
    @Test func externalScreenFollowsTheNote() async throws {
        let c = CanvasController(session: try await session()), w = UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 800))
        c.stage.frame = w.bounds; w.addSubview(c.stage); w.isHidden = false; c.stage.layoutIfNeeded(); defer { w.isHidden = true }
        c.stage.go(to: CGPoint(x: 50_000, y: 50_000), zoom: 2, animated: false)
        let view = PresenterView(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080)), p = Presentation()
        p.follow(c); p.connect(view)
        // Altezza 800 → 1080, quindi 100 punti sotto il centro cadono a 540 + 100·2·1.35.
        let q = view.board.convert(CGPoint(x: 50_000, y: 50_100), to: view)
        #expect(abs(q.x - 960) < 0.5 && abs(q.y - 810) < 0.5, "\(q)")
        c.session.edit("tratto") { $0[c.stage.active] = PKDrawing(strokes: [ink([CGPoint(x: 49_900, y: 50_000), CGPoint(x: 50_100, y: 50_000)], color: .red, width: 20)]) }
        p.changed()
        var red = false
        for _ in 0..<15 where !red {
            try await Task.sleep(for: .milliseconds(20))
            if let im = view.image.image { let s = CGPoint(x: im.size.width / 2, y: im.size.height / 2), k = pixel(im, Int(s.x), Int(s.y)); red = k.r > 0.6 && k.g < 0.5 }
        }
        #expect(red, "il tratto non è arrivato entro 0,3 s")
        let next = PresenterView(frame: view.frame)
        p.connect(next); p.disconnect(view); #expect(p.view === next, "la vista vecchia che se ne va non spegne la nuova")
        p.disconnect(next); #expect(p.view == nil && p.canvas === c && c.session.broken.isEmpty)
    }
}
