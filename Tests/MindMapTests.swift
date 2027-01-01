import Testing
import PencilKit
@testable import Tipmark

@MainActor struct MindMapTests {
    let layer = UUID()
    func node(_ parent: CanvasObject?, _ at: CGPoint = .zero, h: CGFloat = 40, collapsed: Bool = false, pinned: Bool = false) -> CanvasObject {
        CanvasObject(layer: layer, frame: CGRect(center: at, size: CGSize(width: 120, height: h)), kind: .text("a", TextStyle()), node: MapNode(parent: parent?.id, collapsed: collapsed, pinned: pinned))
    }
    func placed(_ all: [CanvasObject]) -> [CanvasObject] {
        let p = MapLayout.layout(all)
        return all.map { var o = $0; if let c = p[o.id] { o.frame = CGRect(center: c, size: o.frame.size) }; return o }
    }
    /// Una nota con questi nodi sul suo primo livello.
    func state(_ all: [CanvasObject]) -> NoteState {
        var c = NoteContent(); c.objects = all.map { var o = $0; o.layer = c.layers[0].id; return o }
        return NoteState(content: c)
    }

    @Test func layoutHasNoOverlap() {
        var all = [node(nil, CGPoint(x: 500, y: 500))]
        for i in 1..<60 { all.append(node(all[(i * 7) % i / 3], CGPoint(x: i % 2 == 0 ? 100 : 900, y: CGFloat(i)), h: CGFloat(30 + i % 5 * 25))) }
        let out = placed(all)
        #expect(out[0].frame == all[0].frame)
        for i in out.indices { for j in out.indices where j > i { #expect(!out[i].frame.intersects(out[j].frame), "\(i) \(j)") } }
        #expect(out.contains { $0.frame.maxX < 440 } && out.contains { $0.frame.minX > 560 })
    }
    @Test func manualNodeStays() {
        let r = node(nil), a = node(r, CGPoint(x: 700, y: -300), pinned: true), b = node(r), c = node(a)
        let out = placed([r, a, b, c])
        #expect(out[1].frame == a.frame)
        #expect(out[3].frame.minX == a.frame.maxX + MapLayout.gapX && out[3].frame.midY == a.frame.midY)
        #expect(out[2].frame.midY == 0)
    }
    @Test func collapseHidesDescendants() {
        let r = node(nil), a = node(r, collapsed: true), b = node(a), c = node(b), d = node(r, CGPoint(x: 0, y: 9))
        #expect(MapLayout.hidden([r, a, b, c, d]) == [b.id, c.id])
        // Un ramo chiuso occupa solo il posto del suo nodo.
        let many = (0..<10).map { node(a, CGPoint(x: 0, y: CGFloat($0))) }, out = placed([r, a, d] + many)
        #expect(out[2].frame.minY == out[1].frame.maxY + MapLayout.gapY)
    }
    @Test func deletingNodeReattachesChildren() {
        let r = node(nil), a = node(r), b = node(a), c = node(b)
        var s = state([r, a, b, c]); Selection(objects: [a.id, b.id]).delete(from: &s)
        #expect(s.content.objects.map(\.id) == [r.id, c.id] && s.content.objects[1].node?.parent == r.id)
        Selection(objects: [r.id]).delete(from: &s)
        #expect(s.content.objects[0].node?.parent == nil)
    }
    @Test func cycleIsBroken() {
        var a = node(nil), b = node(a), c = node(b); a.node?.parent = c.id; c.node?.collapsed = true; b.node?.pinned = false
        let p = MapLayout.parents([a, b, c])
        #expect(p.count == 2 && MapLayout.layout([a, b, c]).count == 3)
        var s = state([node(nil)]); let r = s.content.objects[0]
        var k = node(r); k.layer = r.layer; s.content.objects.append(k)
        #expect(!MapLayout.link(Selection(objects: [r.id]), to: k.id, in: &s))
        #expect(s.content.objects[0].node?.parent == nil)
    }
    @Test func writingBecomesNodeAndFollowsLayout() {
        let r = node(nil, CGPoint(x: 300, y: 300))
        var s = state([r]); let l = s.content.layers[0].id, k = hline(0, 0), other = hline(0, 900)
        s[l] = PKDrawing(strokes: [k, other])
        #expect(MapLayout.link(Selection(strokes: [k.id]), to: r.id, in: &s))
        #expect(s.content.objects.count == 2 && s.content.objects[1].kind == .strokes([k.id]))
        MapLayout.arrange(&s, around: r.id, reset: true)
        let f = s.content.objects[1].frame, now = s[l].strokes
        #expect(f.midY == 300 && f.maxX < r.frame.minX)
        #expect(f.contains(now[0].renderBounds) && now[1].renderBounds == other.renderBounds)
        // Un accento aggiunto dentro il nodo ne fa parte; cancellati tutti i tratti il nodo sparisce.
        let accent = hline(f.midX - 2, f.midY, 4), before = s[l]
        s[l] = before.appending(PKDrawing(strokes: [accent])); s.refreshInkNodes(l, before: before)
        #expect(s.content.objects[1].kind == .strokes([k.id, accent.id]))
        let full = s[l]; s[l] = PKDrawing(strokes: [now[1]]); s.refreshInkNodes(l, before: full)
        #expect(s.content.objects.map(\.id) == [r.id])
    }

    /// I nodi di scrittura ricordano i tratti per identificativo: deve restare lo stesso dopo salvataggio e riapertura.
    @Test func strokeIdentitySurvivesSaving() throws {
        let d = PKDrawing(strokes: [ink([.zero, CGPoint(x: 50, y: 20)]), ink([.zero, CGPoint(x: 80, y: 20)])])
        let r = try PKDrawing(data: d.dataRepresentation())
        #expect(d.strokes.map(\.id) == d.strokes.map(\.id))
        #expect(r.strokes.map(\.id) == r.strokes.map(\.id))
        #expect(r.strokes.map(\.id) == d.strokes.map(\.id))
        let q = PKDrawing(strokes: r.strokes)
        #expect(q.strokes.map(\.id) == d.strokes.map(\.id))
    }
}
