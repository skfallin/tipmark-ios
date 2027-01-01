import Testing
import UIKit
import PencilKit
@testable import Tipmark

@MainActor struct FlashcardTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func card(_ days: Int, _ ease: Double = 2.5) -> Flashcard { var c = Flashcard(front: "a", back: "b"); c.interval = days; c.ease = ease; return c }

    @Test(arguments: [(Grade.again, [0, 0, 0]), (.hard, [1, 2, 12]), (.good, [1, 3, 25]), (.easy, [4, 7, 33])])
    func intervals(_ g: Grade, _ days: [Int]) {
        #expect([0, 1, 10].map { Review.next(card($0), grade: g, now: now).interval } == days)
    }
    @Test func goodGrowsByEase() {
        var c = card(0), seen: [Int] = []
        for _ in 0..<4 { c = Review.next(c, grade: .good, now: now); seen.append(c.interval) }
        #expect(seen == [1, 3, 8, 20])
    }
    @Test func easeHasAFloorAndDueStartsInTheMorning() {
        var c = card(10, 1.35)
        for _ in 0..<5 { c = Review.next(c, grade: .again, now: now) }
        #expect(c.ease == 1.3 && c.due == now && c.isDue(now))
        let g = Review.next(card(0), grade: .good, now: now), tomorrow = Calendar.current.startOfDay(for: now.addingTimeInterval(86_400))
        #expect(g.due == tomorrow && !g.isDue(now) && g.isDue(tomorrow))
    }
    @Test func cardsOfClosedNotesAreFoundAndGraded() async throws {
        let l = try Library(root: tempDir()); var n = NoteContent(); n.cards = [card(0), card(3)]
        let a = try l.create(.note, name: "con", in: nil, content: n); try l.create(.note, name: "senza", in: nil, content: NoteContent())
        let b = try l.create(.note, name: "cestino", in: nil, content: n); try l.trash(b.id)
        let d = await Deck.all(in: l)
        #expect(d.map(\.id) == [a.id] && d.first?.cards == n.cards)
        try Deck.save(Review.next(n.cards[0], grade: .good, now: now), in: l.package(a.id))
        #expect(try l.package(a.id).content().cards.map(\.interval) == [1, 3])
    }
    @Test func tapeIsAboveEveryLayer() async throws {
        let s = try await session(), low = s.content.activeLayer, top = NoteLayer(name: "sopra"), r = CGRect(x: 100, y: 100, width: 80, height: 40)
        s.edit("prova") { n in
            n.content.layers.append(top); n[top.id] = PKDrawing(strokes: [hline(100, 120, 80)])
            n.content.objects = [CanvasObject(layer: low, frame: r, kind: .tape(color: "0000FF", revealed: false))]
        }
        let im = try #require(await NoteRenderer.image(NoteSnapshot(state: s.state, assets: s.assets), rect: r, scale: 1))
        let p = pixel(im, 40, 20); #expect(p.b > 0.7 && p.r < 0.4, "\(p)")
        let c = CanvasController(session: s), v = c.stage.rotor.subviews
        c.stage.layoutIfNeeded()
        let tape = try #require(v.firstIndex(of: c.stage.tapes))
        #expect(c.stage.rotor.subviews.enumerated().allSatisfy { !($1 is PKCanvasView) || $0 < (c.stage.rotor.subviews.firstIndex(of: c.stage.tapes) ?? tape) })
    }
    @Test func holdingATapeSelectsItInsteadOfPinning() async throws {
        let s = try await session(), l = s.content.activeLayer
        s.edit("prova") { $0.content.objects = [CanvasObject(layer: l, frame: CGRect(x: 0, y: 0, width: 80, height: 40), kind: .tape(color: "0000FF", revealed: false))] }
        let c = CanvasController(session: s); c.held(CGPoint(x: 40, y: 20))
        #expect(s.content.pins.isEmpty); #expect(c.selection.objects == [s.content.objects[0].id])
        c.deleteSelection(); #expect(s.content.objects.isEmpty)
        c.held(CGPoint(x: 40, y: 20)); #expect(s.content.pins.count == 1)
    }
    @Test func allTapesAtOnce() async throws {
        let s = try await session(), l = s.content.activeLayer
        s.edit("prova") { $0.content.objects = [false, true].map { CanvasObject(layer: l, frame: .zero, kind: .tape(color: "0000FF", revealed: $0)) } }
        let c = CanvasController(session: s)
        #expect(c.tapes == (2, 1)); c.revealTapes(true); #expect(c.tapes == (2, 2)); c.revealTapes(false); #expect(c.tapes == (2, 0))
    }
}
