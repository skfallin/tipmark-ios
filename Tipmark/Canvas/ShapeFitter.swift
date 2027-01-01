import Foundation

enum FittedShape: Equatable {
    case line(CGPoint, CGPoint)
    case arc(center: CGPoint, radius: CGFloat, from: CGFloat, to: CGFloat)
    case circle(CGPoint, CGFloat)
    /// Semiassi e rotazione.
    case ellipse(CGPoint, CGSize, CGFloat)
    case polygon([CGPoint])
    case arrow(CGPoint, CGPoint)

    /// Punti da disegnare; gli angoli sono spigoli vivi.
    var points: [CGPoint] {
        switch self {
        case .line(let a, let b): Self.dense([a, b])
        case .arc(let c, let r, let a, let b): (0...64).map { let t = a + (b - a) * CGFloat($0) / 64; return CGPoint(x: c.x + r * cos(t), y: c.y + r * sin(t)) }
        case .circle(let c, let r): FittedShape.arc(center: c, radius: r, from: 0, to: 2 * .pi).points
        case .ellipse(let c, let s, let k): (0...96).map { let t = CGFloat($0) / 96 * 2 * .pi, x = s.width * cos(t), y = s.height * sin(t); return CGPoint(x: c.x + x * cos(k) - y * sin(k), y: c.y + x * sin(k) + y * cos(k)) }
        case .polygon(let p): Self.dense(p + [p[0]])
        case .arrow(let a, let b):
            Self.dense([a, b, Self.wing(a, b, 0.5), b, Self.wing(a, b, -0.5)])
        }
    }
    private static func wing(_ a: CGPoint, _ b: CGPoint, _ k: CGFloat) -> CGPoint {
        let l = min(max(a.distance(b) * 0.2, 12), 40), t = atan2(a.y - b.y, a.x - b.x) + k
        return CGPoint(x: b.x + l * cos(t), y: b.y + l * sin(t))
    }
    /// Le spline di PencilKit arrotondano: ripetere il vertice tre volte lo tiene appuntito.
    private static func dense(_ c: [CGPoint]) -> [CGPoint] {
        var out: [CGPoint] = [c[0], c[0]]
        for (a, b) in zip(c, c.dropFirst()) { let n = max(2, Int(a.distance(b) / 12)); out += (1..<n).map { a + (b - a) * (CGFloat($0) / CGFloat(n)) } + [b, b, b] }
        return out
    }
}

enum ShapeFitter {
    static func length(_ p: [CGPoint]) -> CGFloat { zip(p, p.dropFirst()).reduce(0) { $0 + $1.0.distance($1.1) } }
    static func fit(_ raw: [CGPoint]) -> (shape: FittedShape, points: [CGPoint])? {
        guard let p = resample(raw, 96) else { return nil }
        guard let s = shape(p) else { return nil }
        return (s, s.points)
    }

    private static func shape(_ p: [CGPoint]) -> FittedShape? {
        let n = p.count, len = zip(p, p.dropFirst()).reduce(0) { $0 + $1.0.distance($1.1) }
        let xs = p.map(\.x), ys = p.map(\.y), diag = hypot(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
        guard diag > 24 else { return nil }
        let a = p[0], b = p[n - 1], gap = a.distance(b), tol = max(4.5, diag * 0.045)

        if gap > diag * 0.85, p.allSatisfy({ off($0, a, b) < max(4, gap * 0.035) }), len < gap * 1.25 {
            // Quasi orizzontale o verticale: si raddrizza.
            var e = b; let t = atan2(b.y - a.y, b.x - a.x), q = (t / (.pi / 2)).rounded() * .pi / 2
            if abs(t - q) < 0.05 { e = abs(cos(q)) > 0.5 ? CGPoint(x: b.x, y: a.y) : CGPoint(x: a.x, y: b.y) }
            return .line(a, e)
        }
        if gap < max(diag * 0.22, 18) {
            let v = sharpen(corners(p, tol: tol * 1.6), p)
            let poly = v.count >= 3 && v.count <= 6 ? error(p, v) : .infinity
            let e = ellipse(p)
            if poly < tol, poly < (e?.error ?? .infinity) { return .polygon(clean(v)) }
            if let e, e.error < 0.075 * min(e.size.width, e.size.height) + 1.5, e.size.height > e.size.width * 0.15 {
                return e.size.height > e.size.width * 0.87 ? .circle(e.center, (e.size.width + e.size.height) / 2) : .ellipse(e.center, e.size, snap(e.angle))
            }
            return poly < tol * 1.3 ? .polygon(clean(v)) : nil
        }
        if let r = arrow(p, len: len) { return r }
        if let c = circle(p), c.radius < diag * 6 {
            let err = p.map { abs($0.distance(c.center) - c.radius) }.max()!
            if err < tol {
                var ang = p.map { atan2($0.y - c.center.y, $0.x - c.center.x) }
                for i in 1..<n { while ang[i] - ang[i - 1] > .pi { ang[i] -= 2 * .pi }; while ang[i] - ang[i - 1] < -.pi { ang[i] += 2 * .pi } }
                return .arc(center: c.center, radius: c.radius, from: ang[0], to: ang[n - 1])
            }
        }
        return nil
    }

    static func resample(_ p: [CGPoint], _ n: Int) -> [CGPoint]? {
        guard p.count > 2 else { return nil }
        // Una media leggera toglie il tremolio prima di misurare la lunghezza.
        let q = p.indices.map { i -> CGPoint in if i == 0 || i == p.count - 1 { return p[i] }; let s = p[max(0, i - 1)...min(p.count - 1, i + 1)]; return s.reduce(.zero, +) * (1 / CGFloat(s.count)) }
        var acc: [CGFloat] = [0]; for (a, b) in zip(q, q.dropFirst()) { acc.append(acc.last! + a.distance(b)) }
        guard let total = acc.last, total > 1 else { return nil }
        var j = 0
        return (0..<n).map { i in
            let d = total * CGFloat(i) / CGFloat(n - 1)
            while j < q.count - 2 && acc[j + 1] < d { j += 1 }
            let w = acc[j + 1] - acc[j]
            return w <= 0 ? q[j] : q[j] + (q[j + 1] - q[j]) * min(1, max(0, (d - acc[j]) / w))
        }
    }
    static func off(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let d = b - a, l = d.x * d.x + d.y * d.y; if l == 0 { return p.distance(a) }
        let t = min(1, max(0, ((p.x - a.x) * d.x + (p.y - a.y) * d.y) / l))
        return p.distance(a + d * t)
    }
    private static func simplify(_ p: ArraySlice<CGPoint>, _ tol: CGFloat) -> [Int] {
        guard p.count > 2, let a = p.first, let b = p.last else { return Array(p.indices) }
        let m = p.indices.max { off(p[$0], a, b) < off(p[$1], a, b) }!
        if off(p[m], a, b) <= tol { return [p.startIndex, p.endIndex - 1] }
        return simplify(p[p.startIndex...m], tol).dropLast() + simplify(p[m..<p.endIndex], tol)
    }
    /// Vertici di una linea chiusa, partendo dal punto più lontano dal centro così l'inizio non conta.
    private static func corners(_ p: [CGPoint], tol: CGFloat) -> [CGPoint] {
        let c = p.reduce(.zero, +) * (1 / CGFloat(p.count)), s = p.indices.max { p[$0].distance(c) < p[$1].distance(c) }!
        let r = Array(p[s...] + p[..<s]) + [p[s]]
        var v = simplify(r[...], tol).dropLast().map { r[$0] }
        let side = v.isEmpty ? 0 : zip(v, v.dropFirst() + [v[0]]).map { $0.distance($1) }.max()!
        // Vertici vicinissimi o quasi in linea non sono angoli.
        var i = 0
        while v.count > 3 && i < v.count {
            let a = v[(i + v.count - 1) % v.count], b = v[(i + 1) % v.count]
            let ang = abs(atan2((v[i].x - a.x) * (b.y - v[i].y) - (v[i].y - a.y) * (b.x - v[i].x), (v[i].x - a.x) * (b.x - v[i].x) + (v[i].y - a.y) * (b.y - v[i].y)))
            if v[i].distance(b) < side * 0.12 { v[i] = (v[i] + b) * 0.5; v.remove(at: (i + 1) % v.count); i = 0 }
            else if ang < 0.35 { v.remove(at: i); i = 0 } else { i += 1 }
        }
        return v
    }
    /// Il lisciamento taglia gli angoli: ogni vertice torna dove si incontrano le rette dei due lati vicini.
    private static func sharpen(_ v: [CGPoint], _ p: [CGPoint]) -> [CGPoint] {
        guard v.count >= 3 else { return v }
        let n = v.count
        let lines = (0..<n).map { i -> (CGPoint, CGPoint) in
            let a = v[i], b = v[(i + 1) % n], l = a.distance(b), u = (b - a) * (1 / max(l, 1))
            let q = p.filter { let t = ($0.x - a.x) * u.x + ($0.y - a.y) * u.y; return t > l * 0.15 && t < l * 0.85 && off($0, a, b) < l * 0.12 }
            guard q.count > 2 else { return (a, u) }
            let m = q.reduce(.zero, +) * (1 / CGFloat(q.count))
            var xx: CGFloat = 0, yy: CGFloat = 0, xy: CGFloat = 0
            for r in q { let d = r - m; xx += d.x * d.x; yy += d.y * d.y; xy += d.x * d.y }
            let t = 0.5 * atan2(2 * xy, xx - yy); return (m, CGPoint(x: cos(t), y: sin(t)))
        }
        return (0..<n).map { i in
            let (a, u) = lines[(i + n - 1) % n], (b, w) = lines[i], det = u.x * w.y - u.y * w.x
            guard abs(det) > 0.2 else { return v[i] }
            let x = a + u * (((b.x - a.x) * w.y - (b.y - a.y) * w.x) / det)
            return x.distance(v[i]) < v[i].distance(v[(i + 1) % n]) * 0.25 ? x : v[i]
        }
    }
    private static func error(_ p: [CGPoint], _ v: [CGPoint]) -> CGFloat {
        let e = Array(zip(v, v.dropFirst() + [v[0]]))
        let d = p.map { q in e.map { off(q, $0.0, $0.1) }.min()! }.sorted()
        return d[d.count * 95 / 100]
    }
    /// Quasi rettangolo → rettangolo; quasi dritto → dritto.
    private static func clean(_ v: [CGPoint]) -> [CGPoint] {
        guard v.count == 4 else { return v }
        for i in 0..<4 { let a = v[i] - v[(i + 1) % 4], b = v[(i + 2) % 4] - v[(i + 1) % 4]; if abs(a.x * b.x + a.y * b.y) / max(1, hypot(a.x, a.y) * hypot(b.x, b.y)) > 0.22 { return v } }
        let c = v.reduce(.zero, +) * 0.25, d1 = (v[1] - v[0]) + (v[2] - v[3]), t = snap(atan2(d1.y, d1.x))
        let w = (v[0].distance(v[1]) + v[2].distance(v[3])) / 4, d2 = (v[3] - v[0]) + (v[2] - v[1])
        let u = CGPoint(x: cos(t), y: sin(t)), n = CGPoint(x: -u.y, y: u.x), up: CGFloat = d2.x * n.x + d2.y * n.y > 0 ? 1 : -1
        var h = (v[1].distance(v[2]) + v[3].distance(v[0])) / 4, w2 = w
        if abs(h - w) < max(h, w) * 0.08 { h = (h + w) / 2; w2 = h }
        return [(-1, -1), (1, -1), (1, 1), (-1, 1)].map { (i: CGFloat, j: CGFloat) in c + u * (i * w2) + n * (j * h * up) }
    }
    private static func snap(_ t: CGFloat) -> CGFloat { let q = (t / (.pi / 2)).rounded() * .pi / 2; return abs(t - q) < 0.09 ? q : t }

    private static func ellipse(_ p: [CGPoint]) -> (center: CGPoint, size: CGSize, angle: CGFloat, error: CGFloat)? {
        // Momenti lungo il contorno per l'orientamento, estremi per i semiassi.
        let c0 = p.reduce(.zero, +) * (1 / CGFloat(p.count))
        var xx: CGFloat = 0, yy: CGFloat = 0, xy: CGFloat = 0
        for q in p { let d = q - c0; xx += d.x * d.x; yy += d.y * d.y; xy += d.x * d.y }
        let t = 0.5 * atan2(2 * xy, xx - yy), ct = cos(t), st = sin(t)
        let r = p.map { CGPoint(x: $0.x * ct + $0.y * st, y: -$0.x * st + $0.y * ct) }
        let x0 = r.map(\.x).min()!, x1 = r.map(\.x).max()!, y0 = r.map(\.y).min()!, y1 = r.map(\.y).max()!
        let a = (x1 - x0) / 2 - 1, b = (y1 - y0) / 2 - 1; guard a > 6, b > 3 else { return nil }
        let m = CGPoint(x: (x0 + x1) / 2, y: (y0 + y1) / 2)
        let d = r.map { q -> CGFloat in let u = (q.x - m.x) / a, v = (q.y - m.y) / b; return abs(hypot(u, v) - 1) * min(a, b) }.sorted()
        return (CGPoint(x: m.x * ct - m.y * st, y: m.x * st + m.y * ct), CGSize(width: a, height: b), t, d[d.count * 95 / 100])
    }
    /// Minimi quadrati (Kåsa).
    private static func circle(_ p: [CGPoint]) -> (center: CGPoint, radius: CGFloat)? {
        let n = CGFloat(p.count), m = p.reduce(.zero, +) * (1 / n)
        var uu: CGFloat = 0, vv: CGFloat = 0, uv: CGFloat = 0, a: CGFloat = 0, b: CGFloat = 0
        for q in p { let u = q.x - m.x, v = q.y - m.y, z = u * u + v * v; uu += u * u; vv += v * v; uv += u * v; a += u * z; b += v * z }
        let det = uu * vv - uv * uv; guard abs(det) > 1e-6 else { return nil }
        let x = (a * vv - b * uv) / (2 * det), y = (b * uu - a * uv) / (2 * det)
        return (CGPoint(x: m.x + x, y: m.y + y), sqrt(x * x + y * y + (uu + vv) / n))
    }
    /// Asta dritta e poi una punta disegnata senza staccare la penna.
    private static func arrow(_ p: [CGPoint], len: CGFloat) -> FittedShape? {
        let a = p[0], t = p.indices.max { p[$0].distance(a) < p[$1].distance(a) }!, tip = p[t], l = a.distance(tip), rest = len * CGFloat(p.count - 1 - t) / CGFloat(p.count - 1)
        guard l > 40, t < p.count - 4, rest > l * 0.12, rest < l * 1.6, p[0...t].allSatisfy({ off($0, a, tip) < max(5, l * 0.05) }) else { return nil }
        let u = (tip - a) * (1 / l)
        var left: CGFloat = 0, right: CGFloat = 0
        for q in p[t...] { let d = q - tip, along = d.x * u.x + d.y * u.y, side = d.x * -u.y + d.y * u.x
            if along > l * 0.1 || along < -l * 0.6 { return nil }; left = min(left, side); right = max(right, side) }
        return right > l * 0.04 && -left > l * 0.04 ? .arrow(a, tip) : nil
    }
}
