import Testing
import UIKit
import PencilKit
@testable import Tipmark

@MainActor struct SelectionTests {
    func lasso(_ r: CGRect) -> CGPath { CGPath(rect: r, transform: nil) }
    @Test func lassoTakesStrokesAndObjects() async throws {
        let s = try await session(), l = s.content.activeLayer, other = NoteLayer(name: "2")
        s.ink(l, PKDrawing(strokes: [hline(10, 10), hline(500, 10)]))
        s.edit("x") { n in n.content.layers.append(other)
            n.content.objects = [CanvasObject(layer: l, frame: CGRect(x: 10, y: 40, width: 40, height: 40), kind: .text("a", TextStyle())),
                                 CanvasObject(layer: other.id, frame: CGRect(x: 10, y: 40, width: 40, height: 40), kind: .text("b", TextStyle()))] }
        let sel = Selection.inside(lasso(CGRect(x: 0, y: 0, width: 100, height: 100)), layer: l, in: s.state)
        #expect(sel.strokes == [s.state[l].strokes[0].id]); #expect(sel.objects == [s.content.objects[0].id])
        #expect(Selection.inside(lasso(CGRect(x: 0, y: 0, width: 25, height: 100)), layer: l, in: s.state).isEmpty)
    }
    @Test func moveCopyResizeDeleteUndo() async throws {
        let s = try await session(), l = s.content.activeLayer
        s.ink(l, PKDrawing(strokes: [hline(10, 10)]))
        s.edit("x") { $0.content.objects = [CanvasObject(layer: l, frame: CGRect(x: 10, y: 40, width: 40, height: 20), kind: .text("a", TextStyle(size: 10)))] }
        let sel = Selection(strokes: [s.state[l].strokes[0].id], objects: [s.content.objects[0].id])
        s.edit("Sposta") { sel.apply(CGAffineTransform(translationX: 100, y: 5), to: &$0) }
        #expect(s.content.objects[0].frame.origin == CGPoint(x: 110, y: 45)); #expect(abs(s.state[l].strokes[0].renderBounds.midY - 15) < 1)
        let c = try #require(s.edit("Copia") { sel.duplicate(in: &$0) })
        #expect(s.state[l].strokes.count == 2); #expect(s.content.objects.count == 2); #expect(c.strokes.isDisjoint(with: sel.strokes)); #expect(c.bounds(in: s.state) != nil)
        s.edit("Ridimensiona") { c.apply(CGAffineTransform(scaleX: 2, y: 2), to: &$0) }
        #expect(s.content.objects[1].frame.width == 80); if case .text(_, let t) = s.content.objects[1].kind { #expect(t.size == 20) }
        s.edit("Elimina") { sel.delete(from: &$0) }
        #expect(s.state[l].strokes.map(\.id) == Array(c.strokes)); #expect(s.content.objects.count == 1)
        for _ in 0..<4 { s.undoLast() }
        #expect(s.content.objects[0].frame.origin == CGPoint(x: 10, y: 40)); #expect(s.state[l].strokes.count == 1)
    }
    @Test func movesSelectionToAnotherLayer() async throws {
        let s = try await session(), l = s.content.activeLayer, up = NoteLayer(name: "2")
        s.ink(l, PKDrawing(strokes: [hline(0, 0), hline(0, 40)]))
        let sel = Selection(strokes: [s.state[l].strokes[1].id])
        s.edit("x") { $0.content.layers.append(up); sel.move(to: up.id, in: &$0) }
        #expect(s.state[l].strokes.count == 1); #expect(s.state[up.id].strokes.map(\.id) == Array(sel.strokes))
    }
}
