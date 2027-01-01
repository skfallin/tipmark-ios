import UIKit
import PencilKit

/// Contenuto degli appunti tra due note: tratti, oggetti e i loro file.
struct Clip: Codable {
    static let type = (Bundle.main.bundleIdentifier ?? "") + ".selection"
    var strokes: [UUID: Data], objects: [CanvasObject], blobs: [BlobID: Data], center: CGPoint
}

extension CanvasController {
    func copySelection() {
        let s = session.state, sel = selection
        guard let b = sel.bounds(in: s) else { return }
        let p = sel.pick(s)
        let clip = Clip(strokes: p.strokes.mapValues { PKDrawing(strokes: $0).dataRepresentation() }, objects: p.objects,
                        blobs: Dictionary(p.objects.flatMap(\.kind.blobs).compactMap { id in (try? session.package.data(id)).map { (id, $0) } }, uniquingKeysWith: { a, _ in a }), center: b.mid)
        var item: [String: Any] = [:]
        if let d = try? JSONEncoder().encode(clip) { item[Clip.type] = d }
        if let o = single, case .text(let t, _) = o.kind { item["public.utf8-plain-text"] = t }
        else if let im = picture(of: sel, scale: 3) { item["public.png"] = im.pngData() }
        UIPasteboard.general.setItems([item])
    }
    func copyText() async {
        let t = await selectedText()
        if t.isEmpty { session.error = String(localized: "In questa selezione non ho riconosciuto del testo.") } else { UIPasteboard.general.string = t }
    }
    var canPaste: Bool { let p = UIPasteboard.general; return !session.readOnly && (p.contains(pasteboardTypes: [Clip.type]) || p.hasImages || p.hasStrings || p.hasURLs) }
    func paste(at point: CGPoint? = nil) {
        let p = UIPasteboard.general, at = point ?? stage.middle
        guard session.state.isEditable(session.content.activeLayer) else { session.error = Self.lockedLayer; return }
        if let d = p.data(forPasteboardType: Clip.type), let c = try? JSONDecoder().decode(Clip.self, from: d) {
            Task {
                var names: [BlobID: BlobID] = [:]
                for (id, data) in c.blobs { names[id] = try? await session.put(data, ext: (id as NSString).pathExtension) }
                // Solo i file davvero arrivati: niente riquadri vuoti nella nota.
                let objects = c.objects.filter { $0.kind.blobs.allSatisfy { names[$0] != nil } }
                let ink = c.strokes.compactMapValues { try? PKDrawing(data: $0).strokes }
                if let s = session.edit(String(localized: "Incolla"), { $0.paste(strokes: ink, objects: objects, moved: at - c.center, to: $0.content.activeLayer) }) { select(s, menu: true) }
            }
        } else if let d = p.data(forPasteboardType: "public.png") ?? p.data(forPasteboardType: "public.jpeg") ?? p.data(forPasteboardType: "public.heic") ?? p.image?.pngData() {
            Task { await insertImage(d, at: at) }
        } else if let u = p.url, Links.isWeb(u) { insertLink(u, at: at)
        } else if let t = p.string, !t.isEmpty {
            if let u = Links.url(t) { insertLink(u, at: at) } else { insertText(t, at: at, edit: false) }
        }
    }
    /// La selezione come immagine trasparente, sempre con i colori chiari.
    func picture(of sel: Selection, scale: CGFloat) -> UIImage? {
        guard let r = sel.bounds(in: session.state)?.insetBy(dx: -8, dy: -8), r.width > 0, r.height > 0 else { return nil }
        return picture(of: sel, rect: r, scale: min(scale, 4096 / max(r.width, r.height)), dark: false)
    }
    func picture(of sel: Selection, rect r: CGRect, scale: CGFloat, dark: Bool) -> UIImage? {
        var picked = sel.pick(session.state); let assets = session.assets, all = session.content.objects
        picked.objects = MapLayout.visible(picked.objects, all: all)
        let f = UIGraphicsImageRendererFormat(); f.scale = scale; f.opaque = false
        var im: UIImage?
        UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent {
            im = UIGraphicsImageRenderer(size: r.size, format: f).image { ctx in
                let g = ctx.cgContext
                for l in session.content.layers {
                    g.saveGState(); g.translateBy(x: -r.minX, y: -r.minY); MapLayout.drawEdges(picked.objects, layer: l.id, in: g); g.restoreGState()
                    for o in picked.objects where o.layer == l.id {
                        g.saveGState(); g.translateBy(x: -r.minX, y: -r.minY); g.concatenate(o.transform); g.translateBy(x: o.frame.minX, y: o.frame.minY)
                        ObjectRenderer.draw(o, assets: assets, in: g, dark: dark, scale: scale); g.restoreGState()
                    }
                    if let s = picked.strokes[l.id] { MapLayout.visibleInk(PKDrawing(strokes: s), all).image(from: r, scale: scale).draw(in: CGRect(origin: .zero, size: r.size)) }
                }
            }
        }
        return im
    }
}

/// Solo indirizzi web: gli altri schemi potrebbero aprire o far leggere cose non volute.
enum Links {
    static func isWeb(_ u: URL) -> Bool { ["http", "https"].contains(u.scheme?.lowercased() ?? "") && u.host()?.isEmpty == false }
    static func url(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(where: \.isWhitespace) else { return nil }
        if let u = URL(string: t), isWeb(u) { return u }
        guard !t.contains(":"), t.contains("."), let u = URL(string: "https://" + t), isWeb(u), let h = u.host()?.split(separator: "."), h.count > 1, let end = h.last, end.count > 1, end.last?.isLetter == true else { return nil }
        return u
    }
}
