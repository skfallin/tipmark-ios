import PencilKit

/// Mette in ordine la scrittura senza cambiare le lettere: rigo, pendenza, inclinazione, grandezza e spazi.
enum Tidy {
    private struct Word {
        var items: [Int], box: CGRect, points: [[CGPoint]]
        var base: CGFloat = 0, height: CGFloat = 0, angle: CGFloat = 0, slant: CGFloat = 0
    }
    private static func median(_ v: [CGFloat]) -> CGFloat { v.isEmpty ? 0 : v.sorted()[v.count / 2] }

    /// Stessi tratti, stesso ordine, stessi id. `rule`: prima riga della carta e distanza tra le righe.
    static func align(_ strokes: [PKStroke], rule: (from: CGFloat, step: CGFloat)? = nil) -> [PKStroke] {
        var words = group(strokes)
        guard !words.isEmpty else { return strokes }
        for i in words.indices { measure(&words[i]) }
        let tall = median(words.map(\.height)), slant = median(words.map(\.slant))
        guard tall > 0 else { return strokes }

        // Righe: ogni parola va in quella la cui ultima parola è più vicina in altezza.
        var lines: [[Int]] = []
        for i in words.indices.sorted(by: { words[$0].box.minX < words[$1].box.minX }) {
            let near = lines.indices.min { abs(words[lines[$0].last!].base - words[i].base) < abs(words[lines[$1].last!].base - words[i].base) }
            if let n = near, abs(words[lines[n].last!].base - words[i].base) < tall * 1.1 { lines[n].append(i) } else { lines.append([i]) }
        }
        var bases = lines.map { l in median(l.map { words[$0].base }) }
        let order = lines.indices.sorted { bases[$0] < bases[$1] }
        lines = order.map { lines[$0] }; bases = order.map { bases[$0] }

        // Interlinea uguale; un salto più grande (un paragrafo) resta un multiplo.
        let measured = bases
        var step = median(zip(bases.dropFirst(), bases).map { $0 - $1 })
        if let r = rule, r.step > 0 {
            step = max((step / r.step).rounded(), 1) * r.step
            bases[0] = r.from + ((bases[0] - r.from) / r.step).rounded() * r.step
        }
        for i in bases.indices.dropFirst() where step > 0 { bases[i] = bases[i - 1] + max(((measured[i] - measured[i - 1]) / step).rounded(), 1) * step }

        let gaps = lines.flatMap { l in zip(l.dropFirst(), l).map { words[$0].box.minX - words[$1].box.maxX } }
        let gap = min(max(median(gaps), tall * 0.6), tall * 1.6)
        let margin = lines.map { words[$0[0]].box.minX }.min()!

        var out = strokes
        for (l, base) in zip(lines, bases) {
            let start = words[l[0]].box.minX
            var x = start - margin < tall * 2 ? margin : start
            for (n, i) in l.enumerated() {
                let w = words[i]
                if n > 0 {
                    let old = w.box.minX - words[l[n - 1]].box.maxX
                    x += old > gap * 3 ? old : gap   // colonne e rientri voluti restano larghi
                }
                let k = w.height > 0 ? min(max(tall / w.height, 0.7), 1.4) : 1, lean = min(max(slant - w.slant, -0.35), 0.35)
                let t = CGAffineTransform(translationX: -w.box.minX, y: -w.base)
                    .concatenating(CGAffineTransform(rotationAngle: -w.angle))
                    .concatenating(CGAffineTransform(a: 1, b: 0, c: lean, d: 1, tx: 0, ty: 0))
                    .concatenating(CGAffineTransform(scaleX: k, y: k))
                let xs = w.points.joined().map { $0.applying(t).x }, left = xs.min() ?? 0
                let place = t.concatenating(CGAffineTransform(translationX: x - left, y: base))
                for j in w.items { out[j].transform = strokes[j].transform.concatenating(place) }
                x += (xs.max() ?? 0) - left
            }
        }
        return out
    }

    /// Altezza stimata delle minuscole, per riscrivere della stessa grandezza.
    static func letterHeight(_ strokes: [PKStroke]) -> CGFloat {
        var w = group(strokes); for i in w.indices { measure(&w[i]) }
        return median(w.map(\.height))
    }

    /// Un tratto da solo: quanto occupa, dove poggia, quanto è alto e quanto pende se è una parola in corsivo.
    static func shape(_ s: PKStroke) -> (box: CGRect, base: CGFloat, height: CGFloat, angle: CGFloat) {
        let p = s.samples(2), b = p.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        guard b.height > 3, b.width > b.height * 1.5 else { return (b, b.maxY, b.height, 0) }
        var w = Word(items: [0], box: b, points: [p]); measure(&w)
        return (b, w.base, w.height, w.angle)
    }

    /// Tratti vicini formano una parola; puntini e accenti vanno con la parola che hanno sotto.
    private static func group(_ strokes: [PKStroke]) -> [Word] {
        let pts = strokes.map { $0.samples(2) }
        let boxes = pts.map { p in p.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) } }
        let big = boxes.map(\.height).filter { $0 > 3 }
        let unit = big.isEmpty ? 10 : median(big)
        var words: [Word] = []
        func add(_ i: Int, to n: Int) { words[n].items.append(i); words[n].box = words[n].box.union(boxes[i]); words[n].points.append(pts[i]) }
        let small = strokes.indices.filter { boxes[$0].height < unit * 0.4 && boxes[$0].width < unit * 1.2 }, marks = Set(small)
        for i in strokes.indices.filter({ !marks.contains($0) && !boxes[$0].isNull }).sorted(by: { boxes[$0].minX < boxes[$1].minX }) {
            let b = boxes[i]
            let n = words.indices.last { n in
                let w = words[n].box, over = min(w.maxY, b.maxY) - max(w.minY, b.minY)
                return b.minX - w.maxX < unit * 0.45 && over > min(w.height, b.height) * 0.35
            }
            if let n { add(i, to: n) } else { words.append(Word(items: [i], box: b, points: [pts[i]])) }
        }
        for i in small {
            let b = boxes[i]
            func far(_ w: CGRect) -> CGFloat { max(w.minX - b.midX, b.midX - w.maxX, 0) + max(w.minY - b.midY, b.midY - w.maxY, 0) }
            if let n = words.indices.min(by: { far(words[$0].box) < far(words[$1].box) }), far(words[n].box) < unit * 1.5 { add(i, to: n) }
            else { words.append(Word(items: [i], box: b, points: [pts[i]])) }
        }
        return words
    }

    /// Rigo, altezza delle minuscole, pendenza e inclinazione, dai punti in cui la penna torna indietro.
    private static func measure(_ w: inout Word) {
        var lows: [CGPoint] = [], highs: [CGPoint] = [], dx: CGFloat = 0, dy: CGFloat = 0
        for p in w.points where p.count > 2 {
            for i in p.indices {
                let a = i > 0 ? p[i - 1].y : nil, b = i < p.count - 1 ? p[i + 1].y : nil, y = p[i].y
                if (a ?? -.infinity) < y, (b ?? -.infinity) <= y { lows.append(p[i]) }
                if (a ?? .infinity) > y, (b ?? .infinity) >= y { highs.append(p[i]) }
                if i > 0, y - p[i - 1].y > abs(p[i].x - p[i - 1].x) * 0.6 { dx += p[i].x - p[i - 1].x; dy += y - p[i - 1].y }
            }
        }
        // I ricci piccoli in mezzo alla parola non sono né sul rigo né in cima.
        let mid = w.box.midY
        let l = lows.filter { $0.y > mid }, h = highs.filter { $0.y < w.box.maxY - w.box.height * 0.25 }
        if l.count > 2, w.box.width > w.box.height * 1.5 {
            // Theil–Sen: la pendenza mediana non si fa ingannare da «g» e «p».
            var s: [CGFloat] = []
            for i in l.indices { for j in l.indices where j > i && abs(l[j].x - l[i].x) > w.box.width * 0.25 { s.append((l[j].y - l[i].y) / (l[j].x - l[i].x)) } }
            w.angle = atan(min(max(median(s), -0.3), 0.3))
        }
        let back = CGAffineTransform(translationX: -w.box.minX, y: 0).concatenating(CGAffineTransform(a: 1, b: -tan(w.angle), c: 0, d: 1, tx: 0, ty: 0))
        w.base = l.isEmpty ? w.box.maxY : median(l.map { $0.applying(back).y })
        w.height = max(w.base - (h.isEmpty ? w.box.minY : median(h.map { $0.applying(back).y })), 0)
        w.slant = dy > 0 ? dx / dy : 0
    }
}
