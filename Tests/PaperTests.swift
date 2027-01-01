import Testing
import Foundation
import PencilKit
@testable import Tipmark

struct PaperTests {
    let page = CGRect(x: 0, y: 0, width: 794, height: 1123)
    @Test func marksOnlyInsideVisibleRect() {
        let v = CGRect(x: 100, y: 300, width: 200, height: 150)
        for style in PaperStyle.allCases {
            for m in PaperRenderer.marks(Paper(style: style), page: page, visible: v) {
                switch m {
                case .line(let a, let b, _): #expect(v.insetBy(dx: -0.1, dy: -0.1).contains(a) && v.insetBy(dx: -0.1, dy: -0.1).contains(b), "\(style)")
                case .dots(let y, let a, let b, _): #expect(y >= v.minY && y <= v.maxY && a >= v.minX && b <= v.maxX)
                case .text: break
                }
            }
        }
        #expect(PaperRenderer.marks(Paper(style: .grid), page: page, visible: CGRect(x: 2000, y: 0, width: 10, height: 10)).isEmpty)
        // Sulla tela infinita il lavoro dipende da ciò che si vede, non dalla tela.
        let huge = CGRect(x: 0, y: 0, width: NoteContent.side, height: NoteContent.side)
        #expect(PaperRenderer.marks(Paper(style: .grid), page: huge, visible: CGRect(x: 50_000, y: 50_000, width: 640, height: 640)).count < 45)
    }
    @Test func staffHasFiveLinesTablatureSix() {
        func groups(_ s: PaperStyle) -> [Int] {
            var ys: [CGFloat] = PaperRenderer.marks(Paper(style: s), page: page, visible: page).compactMap { if case .line(let a, _, _) = $0 { a.y } else { nil } }
            ys.sort(); var out = [1]
            for (a, b) in zip(ys, ys.dropFirst()) { if b - a > 20 { out.append(1) } else { out[out.count - 1] += 1 } }
            return out
        }
        #expect(groups(.staff).count > 5); #expect(Set(groups(.staff)) == [5]); #expect(Set(groups(.tablature)) == [6])
    }
    func paged(_ n: Int) -> NoteState {
        var c = NoteContent(layout: .paged); c.pages = (0..<n).map { _ in Page() }
        let r = PageLayout.rects(c.pages), l = c.activeLayer
        for (i, p) in r.enumerated() {
            c.objects.append(CanvasObject(layer: l, frame: CGRect(x: 50, y: p.minY + 200, width: 40, height: 40), kind: .text("\(i)", TextStyle())))
            c.pins.append(Pin(name: "\(i)", point: CGPoint(x: 5, y: p.minY + 5), zoom: 1))
        }
        return NoteState(content: c, drawings: [l: PKDrawing(strokes: r.map { hline(100, $0.minY + 100) })])
    }
    @Test func movingPageMovesStrokesAndObjects() {
        var s = paged(3); let l = s.content.activeLayer, ids = s[l].strokes.map(\.id), h: CGFloat = 1123 + 24
        var p = s.content.pages; p.append(p.removeFirst())
        PageLayout.arrange(&s, pages: p)
        let y = Dictionary(uniqueKeysWithValues: s[l].strokes.map { ($0.id, $0.renderBounds.midY) })
        #expect(abs(y[ids[0]]! - (2 * h + 100)) < 1); #expect(abs(y[ids[1]]! - 100) < 1); #expect(abs(y[ids[2]]! - (h + 100)) < 1)
        #expect(s.content.objects.map(\.frame.minY) == [2 * h + 200, 200, h + 200]); #expect(s.content.pins[0].point.y == 2 * h + 5)
    }
    @Test func deletingAndDuplicatingPages() {
        var s = paged(3); let l = s.content.activeLayer
        PageLayout.duplicate(&s, page: 1)
        #expect(s.content.pages.count == 4); #expect(s[l].strokes.count == 4); #expect(Set(s[l].strokes.map(\.id)).count == 4); #expect(s.content.objects.count == 4)
        let per = s[l].strokes.map { Int($0.renderBounds.midY / 1147) }.sorted(); #expect(per == [0, 1, 2, 3])
        PageLayout.arrange(&s, pages: Array(s.content.pages.dropFirst()))
        #expect(s[l].strokes.count == 3); #expect(s.content.objects.count == 3); #expect(s.content.pins.count == 2)
    }
    @Test func verticalGrowsPastLastStroke() {
        let c = NoteContent(layout: .vertical)
        #expect(PageLayout.rects(NoteState(content: c))[0].height == 1123)
        let s = NoteState(content: c, drawings: [c.activeLayer: PKDrawing(strokes: [hline(0, 5000)])])
        #expect(PageLayout.rects(s)[0].height > 5500)
    }
}
