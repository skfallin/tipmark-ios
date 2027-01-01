import Testing
import Foundation
@testable import Tipmark

struct ShapeFitterTests {
    /// Rumore di 2 punti sempre uguale a ogni esecuzione.
    func noisy(_ p: [CGPoint]) -> [CGPoint] {
        var s: UInt64 = 42
        func r() -> CGFloat { s = s &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(s >> 40) / CGFloat(1 << 24) * 4 - 2 }
        return p.map { CGPoint(x: $0.x + r(), y: $0.y + r()) }
    }
    func path(_ c: [CGPoint]) -> [CGPoint] { zip(c, c.dropFirst()).flatMap { a, b in let n = max(2, Int(a.distance(b) / 4)); return (0..<n).map { a + (b - a) * (CGFloat($0) / CGFloat(n)) } } + [c.last!] }
    func arc(_ rx: CGFloat, _ ry: CGFloat, _ a: CGFloat, _ b: CGFloat, turn: CGFloat = 0) -> [CGPoint] {
        (0...80).map { let t = a + (b - a) * CGFloat($0) / 80, x = rx * cos(t), y = ry * sin(t); return CGPoint(x: 300 + x * cos(turn) - y * sin(turn), y: 300 + x * sin(turn) + y * cos(turn)) }
    }
    func fit(_ p: [CGPoint]) -> FittedShape? { ShapeFitter.fit(noisy(p))?.shape }

    @Test func line() { guard case .line = fit(path([CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 70)])) else { Issue.record(); return } }
    @Test func arcShape() { guard case .arc = fit(arc(120, 120, 0, 2)) else { Issue.record(); return } }
    @Test func circle() { guard case .circle(let c, let r) = fit(arc(80, 80, 0.3, 6.5)) else { Issue.record(); return }; #expect(abs(r - 80) < 2); #expect(c.distance(CGPoint(x: 300, y: 300)) < 2) }
    @Test func ellipse() { guard case .ellipse(_, let s, _) = fit(arc(140, 70, 0, 6.2, turn: 0.5)) else { Issue.record(); return }; #expect(abs(s.width - 140) < 6 && abs(s.height - 70) < 6) }
    func corners(_ c: [CGPoint], _ n: Int) {
        guard case .polygon(let p) = fit(path(c + [c[0]])) else { Issue.record("\(n)"); return }
        #expect(p.count == n); for q in c { #expect(p.map { $0.distance(q) }.min()! < 9) }
    }
    @Test func triangle() { corners([CGPoint(x: 0, y: 0), CGPoint(x: 180, y: 20), CGPoint(x: 80, y: 150)], 3) }
    @Test func rectangle() {
        corners([CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 110), CGPoint(x: 0, y: 110)], 4)
        // Disegnato storto di poco: torna con angoli retti.
        guard case .polygon(let p) = fit(path([CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 6), CGPoint(x: 196, y: 112), CGPoint(x: 2, y: 108), CGPoint(x: 0, y: 0)])) else { Issue.record(); return }
        for i in 0..<4 { let a = p[i] - p[(i + 1) % 4], b = p[(i + 2) % 4] - p[(i + 1) % 4]; #expect(abs(a.x * b.x + a.y * b.y) / (hypot(a.x, a.y) * hypot(b.x, b.y)) < 0.01) }
    }
    @Test func pentagon() { corners((0..<5).map { let a = CGFloat($0) * 2 * .pi / 5 - .pi / 2; return CGPoint(x: 100 * cos(a), y: 100 * sin(a)) }, 5) }
    @Test func arrow() {
        guard case .arrow(let a, let b) = fit(path([CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 165, y: -25), CGPoint(x: 200, y: 0), CGPoint(x: 165, y: 25)])) else { Issue.record(); return }
        #expect(a.distance(.zero) < 8); #expect(b.distance(CGPoint(x: 200, y: 0)) < 10)
    }
    @Test func scribbleIsNotAShape() {
        #expect(fit((0...200).map { let t = CGFloat($0) / 200 * 30; return CGPoint(x: t * 6 + 20 * sin(t * 2.3), y: 40 * sin(t * 1.7) + 15 * cos(t * 3.1)) }) == nil)
        #expect(fit(path([CGPoint(x: 0, y: 0), CGPoint(x: 60, y: 80), CGPoint(x: 90, y: 5), CGPoint(x: 130, y: 90), CGPoint(x: 160, y: 0)])) == nil)
        #expect(fit([.zero]) == nil)
    }
}
