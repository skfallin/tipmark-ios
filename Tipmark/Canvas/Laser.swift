import UIKit

/// Scia del puntatore: vive solo sullo schermo, mai nella nota. Si consuma dalla coda.
@MainActor final class Laser {
    static let life: CFTimeInterval = 0.9
    var drawn: ((CGPath) -> Void)?
    private var points: [(p: CGPoint, t: CFTimeInterval, first: Bool)] = []
    private var down = false, link: CADisplayLink?

    func add(_ p: [CGPoint], first: Bool, now: CFTimeInterval = CACurrentMediaTime()) {
        points += p.enumerated().map { ($1, now, first && $0 == 0) }; down = true; run()
    }
    func lift(now: CFTimeInterval = CACurrentMediaTime()) { down = false; if !points.isEmpty { points[points.count - 1].t = now } }
    func trim(now: CFTimeInterval) {
        let old = points.prefix { now - $0.t > Self.life }.count
        points.removeFirst(down ? min(old, points.count - 1) : old)
    }
    var path: CGPath {
        let r = CGMutablePath()
        for (i, q) in points.enumerated() { if i == 0 || q.first { r.move(to: q.p); r.addLine(to: q.p) } else { r.addLine(to: q.p) } }
        return r
    }
    private func run() {
        guard link == nil else { return }
        link = CADisplayLink(target: self, selector: #selector(tick)); link?.add(to: .main, forMode: .common)
    }
    @objc private func tick() {
        trim(now: CACurrentMediaTime()); drawn?(path)
        if points.isEmpty { link?.invalidate(); link = nil }
    }
}
extension CAShapeLayer {
    static func laser() -> CAShapeLayer {
        let l = CAShapeLayer()
        l.fillColor = nil; l.lineCap = .round; l.lineJoin = .round; l.strokeColor = UIColor.systemRed.cgColor
        l.shadowColor = UIColor.red.cgColor; l.shadowOffset = .zero; l.shadowOpacity = 0.9
        return l
    }
    func showLaser(_ p: CGPath, zoom: CGFloat) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        path = p; lineWidth = 5 / zoom; shadowRadius = 6 / zoom
        CATransaction.commit()
    }
}
