import UIKit

/// Comandi delle mappe mentali.
extension CanvasController {
    /// L'unico elemento scelto, contando un nodo di scrittura e i suoi tratti come una cosa sola.
    var singleNode: CanvasObject? {
        guard selection.objects.count == 1, let o = object(selection.objects.first!) else { return nil }
        if case .strokes(let ids) = o.kind { return selection.strokes.isSubset(of: ids) ? o : nil }
        return selection.strokes.isEmpty ? o : nil
    }
    func newMap() {
        let style = TextStyle(size: 24, bold: true, background: Palette.papers[1].hex, alignment: 1), z = CGSize(width: 200, height: 50)
        guard let o = insert(.text("", style), size: z, name: String(localized: "Mappa mentale")) else { return }
        session.quiet { c in if let i = c.objects.firstIndex(where: { $0.id == o.id }) { c.objects[i].node = MapNode() } }
        show(o.id); beginEditing(o.id)
    }
    /// Nuovo ramo di testo sotto questo elemento, pronto da scrivere.
    func addBranch(to id: UUID) {
        endEditing()
        guard let p = object(id) else { return }
        let l = session.state.isEditable(p.layer) ? p.layer : session.content.activeLayer
        guard session.state.isEditable(l) else { session.error = Self.lockedLayer; return }
        var o = CanvasObject(layer: l, frame: CGRect(origin: .zero, size: CGSize(width: 60, height: 40)), kind: .text("", TextStyle()), node: MapNode(parent: id))
        o.fitHeight()
        session.edit(String(localized: "Ramo")) { s in
            MapLayout.makeNodes(Selection(objects: [id]), in: &s)
            let all = s.content.objects, up = MapLayout.parents(all), kids = MapLayout.children(id, all), above = up[id].flatMap { q in all.first { $0.id == q } }
            // Dalla radice si va dal lato con meno rami, più in là si continua nello stesso verso.
            let left = above.map { p.frame.midX < $0.frame.midX } ?? (kids.filter { $0.frame.midX < p.frame.midX }.count * 2 < kids.count)
            o.frame = CGRect(center: CGPoint(x: p.frame.midX + (left ? -1 : 1), y: (kids.map(\.frame.midY).max() ?? p.frame.midY) + 1), size: o.frame.size)
            s.content.objects.append(o)
            if let i = s.content.objects.firstIndex(where: { $0.id == id }) { s.content.objects[i].node?.collapsed = false }
            MapLayout.arrange(&s, around: id)
        }
        show(o.id); beginEditing(o.id)
    }
    /// Invio in un nodo: un altro accanto, o il primo ramo se è la radice.
    func addNext(after id: UUID) { addBranch(to: MapLayout.parents(session.content.objects)[id] ?? id) }
    /// Tiene il nodo nella parte alta dello schermo, fuori dalla tastiera.
    private func show(_ id: UUID) {
        guard let o = object(id) else { return }
        let v = stage.visibleRect, safe = CGRect(x: v.minX + v.width * 0.1, y: v.minY + v.height * 0.15, width: v.width * 0.75, height: v.height * 0.3)
        if !safe.contains(o.frame) { stage.go(to: CGPoint(x: safe.minX < o.frame.minX && o.frame.maxX < safe.maxX ? v.midX : o.frame.midX, y: o.frame.midY + v.height * 0.2), zoom: stage.zoom, animated: false) }
    }
    func toggleBranch(_ id: UUID) {
        select(Selection())
        session.edit(String(localized: "Ramo")) { s in
            if let i = s.content.objects.firstIndex(where: { $0.id == id }) { s.content.objects[i].node?.collapsed.toggle() }
            MapLayout.arrange(&s, around: id)
        }
    }
    func startLinking() { linking = selection; select(Selection()); if mode == .ink, fingerWrites { use(.lasso) } }
    func finishLinking(at p: CGPoint) {
        guard let sel = linking else { return }
        guard let o = hit(p), !o.isTape else { return }
        linking = nil
        if session.edit(String(localized: "Collega"), { MapLayout.link(sel, to: o.id, in: &$0) }) == false { session.error = String(localized: "Un ramo non può dipendere da sé stesso o da un suo ramo.") }
    }

    var mapMenu: UIMenu? {
        guard !session.readOnly, !session.content.objects.contains(where: { selection.objects.contains($0.id) && $0.isTape }) else { return nil }
        func act(_ t: String, _ s: String, _ f: @escaping (CanvasController) -> Void) -> UIAction { UIAction(title: t, image: UIImage(systemName: s)) { [weak self] _ in if let self { f(self) } } }
        var out: [UIMenuElement] = []
        let all = session.content.objects, one = singleNode, loose = selection.objects.isEmpty
        if one != nil || loose {
            out.append(act(String(localized: "Aggiungi un ramo"), "arrow.turn.down.right") { c in
                let sel = c.selection
                if let id = one?.id ?? c.session.edit(String(localized: "Nodo"), { MapLayout.makeNodes(sel, in: &$0) })?.first { c.addBranch(to: id) }
            })
        }
        out.append(act(String(localized: "Collega a…"), "point.topleft.down.to.point.bottomright.curvepath") { $0.startLinking() })
        if let o = one, let n = o.node {
            if n.parent != nil {
                out.append(act(String(localized: "Stacca"), "scissors") { c in c.session.edit(String(localized: "Stacca")) { s in if let i = s.content.objects.firstIndex(where: { $0.id == o.id }) { s.content.objects[i].node?.parent = nil } } })
            }
            if !MapLayout.children(o.id, all).isEmpty { out.append(act(n.collapsed ? String(localized: "Apri il ramo") : String(localized: "Chiudi il ramo"), n.collapsed ? "chevron.down.circle" : "chevron.up.circle") { $0.toggleBranch(o.id) }) }
            out.append(act(String(localized: "Riordina la mappa"), "rectangle.3.group") { c in c.session.edit(String(localized: "Riordina la mappa")) { MapLayout.arrange(&$0, around: o.id, reset: true) } })
        }
        return UIMenu(title: String(localized: "Mappa"), image: UIImage(systemName: "point.3.connected.trianglepath.dotted"), children: out)
    }
}
