import UIKit
import PencilKit

struct MapKnob: Equatable { var id: UUID, point: CGPoint, left: Bool, count: Int, collapsed: Bool }

/// Mappe mentali: ogni oggetto con `node` è un nodo; il padre sta nel nodo.
enum MapLayout {
    static let gapX: CGFloat = 70, gapY: CGFloat = 20

    static func children(_ id: UUID, _ all: [CanvasObject]) -> [CanvasObject] { all.filter { $0.node?.parent == id } }

    /// Nodi nascosti perché un antenato è chiuso. I cicli non bloccano.
    static func hidden(_ all: [CanvasObject]) -> Set<UUID> {
        guard all.contains(where: { $0.node?.collapsed == true }) else { return [] }
        let by = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        var out: Set<UUID> = []
        for o in all { var seen: Set<UUID> = [o.id], p = o.node?.parent
            while let i = p, let n = by[i], seen.insert(i).inserted { if n.node?.collapsed == true { out.insert(o.id); break }; p = n.node?.parent } }
        return out
    }
    static func visible(_ objs: [CanvasObject], all: [CanvasObject]) -> [CanvasObject] { let h = hidden(all); return h.isEmpty ? objs : objs.filter { !h.contains($0.id) } }
    static func visibleInk(_ d: PKDrawing, _ all: [CanvasObject]) -> PKDrawing {
        let h = hidden(all); if h.isEmpty { return d }
        let ids = all.filter { h.contains($0.id) }.reduce(into: Set<UUID>()) { if case .strokes(let s) = $1.kind { $0.formUnion(s) } }
        return ids.isEmpty ? d : PKDrawing(strokes: d.strokes.filter { !ids.contains($0.id) })
    }

    // MARK: disposizione
    /// Padre valido di ogni nodo: fili spezzati e giri su sé stessi non contano.
    static func parents(_ all: [CanvasObject]) -> [UUID: UUID] {
        let ids = Set(all.map(\.id)); var out: [UUID: UUID] = [:]
        for o in all {
            guard let p = o.node?.parent, ids.contains(p) else { continue }
            var up: UUID? = p; while let u = up, u != o.id { up = out[u] }
            if up == nil { out[o.id] = p }
        }
        return out
    }
    static func root(of id: UUID, _ up: [UUID: UUID]) -> UUID { var r = id; while let p = up[r] { r = p }; return r }
    /// Questi nodi e tutto ciò che ne discende.
    static func branch(_ ids: Set<UUID>, _ all: [CanvasObject]) -> Set<UUID> {
        let up = parents(all); var out = ids
        for o in all { var p = up[o.id]; while let u = p { if ids.contains(u) { out.insert(o.id); break }; p = up[u] } }
        return out
    }
    /// Centro di ogni nodo: la radice resta ferma, i figli in colonna ai suoi lati, quelli spostati a mano dove sono.
    static func layout(_ all: [CanvasObject], tree: UUID? = nil) -> [UUID: CGPoint] {
        let up = parents(all), nodes = all.filter { $0.node != nil }, by = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        let kids = Dictionary(grouping: nodes.filter { up[$0.id] != nil }) { up[$0.id]! }.mapValues { $0.sorted { $0.frame.midY < $1.frame.midY } }
        var tall: [UUID: CGFloat] = [:], out: [UUID: CGPoint] = [:]
        func stack(_ l: [CanvasObject]) -> CGFloat { l.map { height($0) }.reduce(0, +) + gapY * CGFloat(max(l.count - 1, 0)) }
        func height(_ o: CanvasObject) -> CGFloat {
            if let h = tall[o.id] { return h }
            let own = o.bounds.height, h = o.node?.collapsed == true ? own : max(own, stack((kids[o.id] ?? []).filter { $0.node?.pinned != true }))
            tall[o.id] = h; return h
        }
        func place(_ o: CanvasObject, _ c: CGPoint, side: CGFloat?) {
            out[o.id] = c
            let list = kids[o.id] ?? []
            for k in list where k.node?.pinned == true { place(k, k.frame.mid, side: k.frame.midX < c.x ? -1 : 1) }
            let free = list.filter { $0.node?.pinned != true }
            for s in side.map({ [$0] }) ?? [-1, 1] {
                let mine = side == nil ? free.filter { ($0.frame.midX < o.frame.midX) == (s < 0) } : free
                var y = c.y - stack(mine) / 2
                for k in mine { let h = height(k); place(k, CGPoint(x: c.x + s * (o.bounds.width / 2 + gapX + k.bounds.width / 2), y: y + h / 2), side: s); y += h + gapY }
            }
        }
        for o in nodes where up[o.id] == nil && (tree == nil || o.id == tree) { place(by[o.id]!, o.frame.mid, side: nil) }
        return out
    }
    /// Rimette in ordine la mappa di questo nodo. Con `reset` anche ciò che era stato spostato a mano.
    static func arrange(_ s: inout NoteState, around id: UUID, reset: Bool = false) {
        let tree = root(of: id, parents(s.content.objects))
        if reset { let ids = branch([tree], s.content.objects); for i in s.content.objects.indices where ids.contains(s.content.objects[i].id) { s.content.objects[i].node?.pinned = false } }
        let to = layout(s.content.objects, tree: tree); var moved: [UUID: CGPoint] = [:]
        for i in s.content.objects.indices {
            let o = s.content.objects[i]
            guard let c = to[o.id], c != o.frame.mid else { continue }
            s.content.objects[i].frame = CGRect(center: c, size: o.frame.size)
            if case .strokes(let ids) = o.kind { for k in ids { moved[k] = c - o.frame.mid } }
        }
        guard !moved.isEmpty else { return }
        for l in s.content.layers where s[l.id].strokes.contains(where: { moved[$0.id] != nil }) {
            s[l.id] = PKDrawing(strokes: s[l.id].strokes.map { guard let d = moved[$0.id] else { return $0 }; var n = $0; n.transform = $0.transform.concatenating(CGAffineTransform(translationX: d.x, y: d.y)); return n })
        }
    }
    /// Fa di ciò che è scelto uno o più nodi; la scrittura sciolta diventa un nodo solo.
    @discardableResult
    static func makeNodes(_ sel: Selection, in s: inout NoteState) -> Set<UUID> {
        var loose = sel.strokes, ids = sel.objects
        for i in s.content.objects.indices where sel.objects.contains(s.content.objects[i].id) {
            if s.content.objects[i].node == nil { s.content.objects[i].node = MapNode(pinned: true) }
            if case .strokes(let k) = s.content.objects[i].kind { loose.subtract(k) }
        }
        for (l, list) in Selection(strokes: loose).pick(s).strokes {
            let r = list.reduce(CGRect.null) { $0.union($1.renderBounds) }.insetBy(dx: -8, dy: -6)
            let o = CanvasObject(layer: l, frame: r, kind: .strokes(Set(list.map(\.id))), node: MapNode(pinned: true))
            s.content.objects.append(o); ids.insert(o.id)
        }
        return ids
    }
    /// Attacca ciò che è scelto sotto `parent`, lasciandolo dov'è. Falso se ne nascerebbe un giro.
    static func link(_ sel: Selection, to parent: UUID, in s: inout NoteState) -> Bool {
        guard !branch(sel.objects, s.content.objects).contains(parent) else { return false }
        let ids = makeNodes(sel, in: &s), up = parents(s.content.objects)
        makeNodes(Selection(objects: [parent]), in: &s)
        for i in s.content.objects.indices {
            let o = s.content.objects[i]
            if ids.contains(o.id), up[o.id].map(ids.contains) != true { s.content.objects[i].node?.parent = parent; s.content.objects[i].node?.pinned = true }
        }
        return true
    }

    static func edges(_ all: [CanvasObject], layer: UUID, without gone: Set<UUID> = []) -> CGPath {
        let p = CGMutablePath(), h = hidden(all), by = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        for o in all where o.layer == layer && !h.contains(o.id) && !gone.contains(o.id) {
            guard let pid = o.node?.parent, let q = by[pid] else { continue }
            if o.frame.minX < q.frame.maxX, q.frame.minX < o.frame.maxX {
                // Uno sopra l'altro: il ramo esce da sotto o da sopra.
                let down = o.frame.midY >= q.frame.midY, a = CGPoint(x: q.frame.midX, y: down ? q.frame.maxY : q.frame.minY), b = CGPoint(x: o.frame.midX, y: down ? o.frame.minY : o.frame.maxY), m = (a.y + b.y) / 2
                p.move(to: a); p.addCurve(to: b, control1: CGPoint(x: a.x, y: m), control2: CGPoint(x: b.x, y: m)); continue
            }
            let right = o.frame.midX >= q.frame.midX
            let a = CGPoint(x: right ? q.frame.maxX : q.frame.minX, y: q.frame.midY), b = CGPoint(x: right ? o.frame.minX : o.frame.maxX, y: o.frame.midY), m = (a.x + b.x) / 2
            p.move(to: a); p.addCurve(to: b, control1: CGPoint(x: m, y: a.y), control2: CGPoint(x: m, y: b.y))
        }
        return p
    }
    static func knobs(_ c: NoteContent) -> [MapKnob] {
        guard c.objects.contains(where: { $0.node?.parent != nil }) else { return [] }
        let h = hidden(c.objects), up = parents(c.objects), off = Set(c.layers.filter(\.hidden).map(\.id)), kids = Dictionary(grouping: c.objects.filter { up[$0.id] != nil }) { up[$0.id]! }
        return c.objects.compactMap { o in
            guard let k = kids[o.id], !h.contains(o.id), !off.contains(o.layer) else { return nil }
            let left = k.allSatisfy { $0.frame.midX < o.frame.midX }
            return MapKnob(id: o.id, point: CGPoint(x: left ? o.bounds.minX : o.bounds.maxX, y: o.frame.midY), left: left, count: branch([o.id], c.objects).count - 1, collapsed: o.node?.collapsed == true)
        }
    }
    static let edgeColor = UIColor.systemGray
    static func drawEdges(_ all: [CanvasObject], layer: UUID, in ctx: CGContext) {
        guard all.contains(where: { $0.node?.parent != nil && $0.layer == layer }) else { return }
        ctx.saveGState(); ctx.setStrokeColor(edgeColor.cgColor); ctx.setLineWidth(2); ctx.addPath(edges(all, layer: layer)); ctx.strokePath(); ctx.restoreGState()
    }
}

extension NoteState {
    /// Dopo una scrittura o una gomma: i tratti nuovi dentro un nodo di scrittura ne fanno parte, un nodo senza più tratti sparisce.
    mutating func refreshInkNodes(_ layer: UUID, before: PKDrawing) {
        let mine = content.objects.indices.filter { if case .strokes = content.objects[$0].kind { content.objects[$0].layer == layer } else { false } }
        guard !mine.isEmpty else { return }
        let now = self[layer].strokes, ids = Set(now.map(\.id)), old = Set(before.strokes.map(\.id)), new = now.filter { !old.contains($0.id) }
        var empty: Set<UUID> = []
        for i in mine {
            guard case .strokes(let had) = content.objects[i].kind else { continue }
            let f = content.objects[i].frame, joined = new.filter { f.contains($0.renderBounds.mid) }
            let all = had.intersection(ids).union(joined.map(\.id))
            if all == had { continue }
            if all.isEmpty { empty.insert(content.objects[i].id); continue }
            content.objects[i].kind = .strokes(all)
            content.objects[i].frame = joined.reduce(f) { $0.union($1.renderBounds) }
        }
        if !empty.isEmpty { Selection(objects: empty).delete(from: &self) }
    }
}
