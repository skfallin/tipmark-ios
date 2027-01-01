import Foundation
import PencilKit

/// Tratti e oggetti scelti insieme, su qualunque livello.
struct Selection: Equatable, Sendable {
    var strokes: Set<UUID> = []
    var objects: Set<UUID> = []
    var isEmpty: Bool { strokes.isEmpty && objects.isEmpty }

    /// Prende ciò che sta per più di metà dentro il contorno.
    static func inside(_ path: CGPath, layer: UUID, in s: NoteState) -> Selection {
        var sel = Selection()
        let box = path.boundingBox
        for st in s[layer].strokes where st.renderBounds.intersects(box) {
            let pts = st.samples(6)
            if pts.filter({ path.contains($0, using: .evenOdd) }).count * 2 > pts.count { sel.strokes.insert(st.id) }
        }
        for o in s.content.objects where o.layer == layer && o.bounds.intersects(box) {
            let t = o.transform, f = o.frame
            var n = 0
            for i in 0..<5 { for j in 0..<5 where path.contains(CGPoint(x: f.minX + f.width * (CGFloat(i) + 0.5) / 5, y: f.minY + f.height * (CGFloat(j) + 0.5) / 5).applying(t), using: .evenOdd) { n += 1 } }
            if n > 12 { sel.objects.insert(o.id) }
        }
        return sel.completed(in: s)
    }
    /// Un nodo di scrittura e i suoi tratti viaggiano sempre insieme.
    func completed(in s: NoteState) -> Selection {
        var r = self
        for o in s.content.objects { if case .strokes(let ids) = o.kind { if objects.contains(o.id) || !ids.isDisjoint(with: strokes) { r.objects.insert(o.id); r.strokes.formUnion(ids) } } }
        return r
    }

    func pick(_ s: NoteState) -> (strokes: [UUID: [PKStroke]], objects: [CanvasObject]) {
        var out: [UUID: [PKStroke]] = [:]
        if !strokes.isEmpty { for l in s.content.layers { let m = s[l.id].strokes.filter { strokes.contains($0.id) }; if !m.isEmpty { out[l.id] = m } } }
        return (out, s.content.objects.filter { objects.contains($0.id) })
    }
    func bounds(in s: NoteState) -> CGRect? {
        let p = pick(s), r = p.strokes.values.joined().map(\.renderBounds) + p.objects.map(\.bounds)
        return r.isEmpty ? nil : r.reduce(CGRect.null) { $0.union($1) }
    }
    private func editStrokes(_ s: inout NoteState, _ f: (PKStroke) -> PKStroke?) {
        guard !strokes.isEmpty else { return }
        for l in s.content.layers {
            let all = s[l.id].strokes
            if all.contains(where: { strokes.contains($0.id) }) { s[l.id] = PKDrawing(strokes: all.compactMap { strokes.contains($0.id) ? f($0) : $0 }) }
        }
    }

    func apply(_ t: CGAffineTransform, to s: inout NoteState) {
        editStrokes(&s) { var n = $0; n.transform = $0.transform.concatenating(t); return n }
        let k = sqrt(abs(t.a * t.d - t.b * t.c)), angle = atan2(t.b, t.a)
        for i in s.content.objects.indices where objects.contains(s.content.objects[i].id) {
            var o = s.content.objects[i]
            o.frame = CGRect(center: o.frame.mid.applying(t), size: CGSize(width: o.frame.width * k, height: o.frame.height * k))
            o.rotation += angle
            if case .text(let x, var st) = o.kind { st.size *= k; o.kind = .text(x, st) }
            if case .latex(let x, let z) = o.kind { o.kind = .latex(x, size: z * k) }
            // Di un ramo spostato intero si ferma a mano solo la cima.
            if let n = o.node, n.parent.map(objects.contains) != true { o.node?.pinned = true }
            s.content.objects[i] = o
        }
    }
    func delete(from s: inout NoteState) {
        editStrokes(&s) { _ in nil }
        // I rami rimasti senza padre passano al primo antenato che resta.
        let up = MapLayout.parents(s.content.objects)
        s.content.objects.removeAll { objects.contains($0.id) }
        for i in s.content.objects.indices {
            guard var p = s.content.objects[i].node?.parent, objects.contains(p) else { continue }
            while objects.contains(p), let q = up[p] { p = q }
            s.content.objects[i].node?.parent = objects.contains(p) ? nil : p
        }
    }
    func duplicate(in s: inout NoteState) -> Selection { let p = pick(s); return s.paste(strokes: p.strokes, objects: p.objects, moved: CGPoint(x: 24, y: 24)) }
    func move(to layer: UUID, in s: inout NoteState) {
        let p = pick(s), moving = p.strokes.filter { $0.key != layer }.flatMap(\.value)
        for l in p.strokes.keys where l != layer { s[l] = PKDrawing(strokes: s[l].strokes.filter { !strokes.contains($0.id) }) }
        if !moving.isEmpty { s[layer] = PKDrawing(strokes: s[layer].strokes + moving) }
        for i in s.content.objects.indices where objects.contains(s.content.objects[i].id) { s.content.objects[i].layer = layer }
    }
    /// Davanti o dietro agli altri oggetti del livello.
    func restack(front: Bool, in s: inout NoteState) {
        let mine = s.content.objects.filter { objects.contains($0.id) }, rest = s.content.objects.filter { !objects.contains($0.id) }
        s.content.objects = front ? rest + mine : mine + rest
    }
}

extension PKStroke {
    /// Punti lungo il tratto in coordinate della nota.
    func samples(_ step: CGFloat) -> [CGPoint] {
        guard !path.isEmpty else { return [] }
        let p = path.interpolatedPoints(by: .distance(max(step, 0.5))).map { $0.location.applying(transform) }
        return p.isEmpty ? [path[0].location.applying(transform)] : p
    }
}
