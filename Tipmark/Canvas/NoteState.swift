import Foundation
import PencilKit

/// Tutto ciò che un annulla deve poter riportare indietro. Copiarlo costa poco: i disegni condividono i tratti.
struct NoteState: Sendable {
    var content: NoteContent
    private(set) var drawings: [UUID: PKDrawing] = [:]
    /// Numero unico per ogni disegno diverso: dice cosa ricaricare e cosa è già su disco.
    private(set) var revision: [UUID: Int] = [:]
    private static let counter = Counter()

    init(content: NoteContent, drawings: [UUID: PKDrawing] = [:]) {
        self.content = content
        for l in content.layers { self[l.id] = drawings[l.id] ?? PKDrawing() }
    }
    subscript(layer: UUID) -> PKDrawing {
        get { drawings[layer] ?? PKDrawing() }
        set { drawings[layer] = newValue; revision[layer] = Self.counter.next() }
    }

    var contentBounds: CGRect? {
        let all = content.layers.map { self[$0.id].bounds }.filter { !$0.isNull && !$0.isEmpty } + content.objects.map(\.bounds)
        return all.isEmpty ? nil : all.reduce(CGRect.null) { $0.union($1) }
    }
    func isEditable(_ layer: UUID) -> Bool { content.layers.first { $0.id == layer }.map { !$0.hidden && !$0.locked } ?? false }

    /// Aggiunge copie con identificativi nuovi e restituisce la selezione delle copie.
    @discardableResult
    mutating func paste(strokes: [UUID: [PKStroke]], objects: [CanvasObject], moved d: CGPoint, to layer: UUID? = nil) -> Selection {
        var sel = Selection(), ids: [UUID: UUID] = [:]
        let t = CGAffineTransform(translationX: d.x, y: d.y)
        for (l, list) in strokes where !list.isEmpty {
            let target = layer ?? (content.layers.contains { $0.id == l } ? l : content.activeLayer)
            let new = list.map { s -> PKStroke in
                let n = PKStroke(ink: s.ink, path: s.path, transform: s.transform.concatenating(t), mask: s.mask, randomSeed: s.randomSeed)
                ids[s.id] = n.id; sel.strokes.insert(n.id); return n
            }
            self[target] = PKDrawing(strokes: self[target].strokes + new)
        }
        for o in objects { ids[o.id] = UUID() }
        for o in objects {
            var n = o; n.id = ids[o.id]!; n.frame.origin = o.frame.origin + d
            if let layer { n.layer = layer } else if !content.layers.contains(where: { $0.id == o.layer }) { n.layer = content.activeLayer }
            if case .strokes(let s) = o.kind { n.kind = .strokes(Set(s.compactMap { ids[$0] })) }
            if let p = o.node?.parent { n.node?.parent = ids[p] ?? p }
            content.objects.append(n); sel.objects.insert(n.id)
        }
        return sel
    }

    private final class Counter: @unchecked Sendable {
        private var n = 0; private let lock = NSLock()
        func next() -> Int { lock.withLock { n += 1; return n } }
    }
}

extension CanvasObject {
    /// Rettangolo occupato tenendo conto della rotazione.
    var bounds: CGRect { rotation == 0 ? frame : frame.applying(transform) }
    /// Rotazione attorno al centro, in coordinate della nota.
    var transform: CGAffineTransform { CGAffineTransform(translationX: frame.midX, y: frame.midY).rotated(by: rotation).translatedBy(x: -frame.midX, y: -frame.midY) }
    func contains(_ p: CGPoint) -> Bool { frame.contains(p.applying(transform.inverted())) }
    var isTape: Bool { if case .tape = kind { true } else { false } }
}
