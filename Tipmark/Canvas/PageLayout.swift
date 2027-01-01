import Foundation
import PencilKit

/// Dove stanno le pagine nello spazio unico della nota.
enum PageLayout {
    static let gap: CGFloat = 24
    static let verticalWidth: CGFloat = 794

    static func rects(_ pages: [Page]) -> [CGRect] {
        let w = pages.map(\.size.width).max() ?? 0
        var y: CGFloat = 0
        return pages.map { p in defer { y += p.size.height + gap }; return CGRect(x: (w - p.size.width) / 2, y: y, width: p.size.width, height: p.size.height) }
    }
    /// Il foglio verticale resta sempre mezza pagina più lungo di ciò che contiene.
    static func verticalHeight(contentBottom: CGFloat) -> CGFloat { max(1123, contentBottom + 560) }

    static func rects(_ s: NoteState) -> [CGRect] {
        switch s.content.layout {
        case .infinite: [CGRect(x: 0, y: 0, width: NoteContent.side, height: NoteContent.side)]
        case .paged: rects(s.content.pages)
        case .vertical:
            [CGRect(x: 0, y: 0, width: verticalWidth, height: verticalHeight(contentBottom: s.contentBounds?.maxY ?? 0))]
        }
    }

    static func index(of p: CGPoint, in rects: [CGRect]) -> Int? {
        rects.indices.min { abs(rects[$0].midY - p.y) - rects[$0].height / 2 < abs(rects[$1].midY - p.y) - rects[$1].height / 2 }
    }

    /// Applica un nuovo elenco di pagine: tratti, oggetti e puntine seguono la loro pagina; quelli delle pagine tolte spariscono.
    static func arrange(_ s: inout NoteState, pages new: [Page]) {
        let old = s.content.pages, from = rects(old), to = rects(new)
        func shift(_ p: CGPoint) -> CGPoint? {
            guard let i = index(of: p, in: from) else { return .zero }
            guard let j = new.firstIndex(where: { $0.id == old[i].id }) else { return nil }
            return to[j].origin - from[i].origin
        }
        for l in s.content.layers {
            var changed = false
            let strokes = s[l.id].strokes.compactMap { st -> PKStroke? in
                guard let d = shift(st.renderBounds.mid) else { changed = true; return nil }
                if d == .zero { return st }
                changed = true
                var n = st; n.transform = st.transform.concatenating(CGAffineTransform(translationX: d.x, y: d.y)); return n
            }
            if changed { s[l.id] = PKDrawing(strokes: strokes) }
        }
        s.content.objects = s.content.objects.compactMap { o in guard let d = shift(o.frame.mid) else { return nil }; var n = o; n.frame.origin = o.frame.origin + d; return n }
        s.content.pins = s.content.pins.compactMap { p in guard let d = shift(p.point) else { return nil }; var n = p; n.point = p.point + d; return n }
        s.content.frames = s.content.frames.compactMap { f in guard let d = shift(f.rect.mid) else { return nil }; var n = f; n.rect.origin = f.rect.origin + d; return n }
        s.content.pages = new
    }

    static func duplicate(_ s: inout NoteState, page i: Int) {
        let rs = rects(s.content.pages)
        guard rs.indices.contains(i) else { return }
        let source = s.content.pages[i]
        var copy = source; copy.id = UUID()
        var strokes: [UUID: [PKStroke]] = [:]
        for l in s.content.layers { strokes[l.id] = s[l.id].strokes.filter { index(of: $0.renderBounds.mid, in: rs) == i } }
        let objects = s.content.objects.filter { index(of: $0.frame.mid, in: rs) == i }
        var pages = s.content.pages; pages.insert(copy, at: i + 1)
        arrange(&s, pages: pages)
        let now = rects(pages), d = now[i + 1].origin - now[i].origin, back = now[i].origin - rs[i].origin
        s.paste(strokes: strokes, objects: objects, moved: d + back)
    }
}
