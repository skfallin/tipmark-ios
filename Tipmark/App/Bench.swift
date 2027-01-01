#if MISURA
import SwiftUI
import PencilKit

/// Misure sull'app vera, in una libreria a parte. Si compila solo con la condizione MISURA.
struct BenchView: View {
    @State private var c: CanvasController?
    @State private var bench = Bench()
    var body: some View {
        NavigationStack { if let c { NoteView(c: c) } else { ProgressView() } }
            .task { do { try await bench.start { c = $0 } } catch { print("ERRORE \(error)"); exit(1) } }
    }
}
@MainActor final class Bench: NSObject {
    private var link: CADisplayLink?, last = 0.0, gaps: [Double] = [], step: ((Double) -> Void)?, t0 = 0.0
    private let root = URL.cachesDirectory.appending(path: "Misura")
    private func stroke(_ i: Int, _ n: Int) -> PKStroke {
        let k = Int(Double(n).squareRoot()), o = CGPoint(x: CGFloat(i % k) * 40, y: CGFloat(i / k) * 40)
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: (0..<14).map { j in
            PKStrokePoint(location: CGPoint(x: o.x + CGFloat(j) * 2.4, y: o.y + 12 * sin(CGFloat(j + i))), timeOffset: Double(j) * 0.01, size: CGSize(width: 3.4, height: 3.4), opacity: 1, force: 1, azimuth: 0, altitude: 1.2)
        }, creationDate: .now))
    }
    private func ms(_ f: () async throws -> Void) async rethrows -> Double { let a = CACurrentMediaTime(); try await f(); return (CACurrentMediaTime() - a) * 1000 }

    func start(_ show: (CanvasController) -> Void) async throws {
        let e = ProcessInfo.processInfo.environment["FASE"] ?? "misura", l = try Library(root: root)
        if e != "chiusura" {
            for i in l.items.keys { try? l.deleteForever(i) }
            var n = NoteContent(); while n.layers.count < 6 { n.layers.append(NoteLayer(name: "L\(n.layers.count)")) }
            let id = try l.create(.note, name: "misura", in: nil, content: n).id
            let s = try await NoteSession(library: l, id: id)
            for (k, y) in s.content.layers.enumerated() { s.ink(y.id, PKDrawing(strokes: stride(from: k, to: 50_000, by: 6).map { stroke($0, 50_000) })) }
            print("salva 50k: \(Int(try await ms { try await s.flush() })) ms"); await s.close()
            var o: NoteSession!; print("apri 50k: \(Int(try await ms { o = try await NoteSession(library: l, id: id) })) ms")
            let c = CanvasController(session: o); show(c); try await Task.sleep(for: .seconds(3))
            let m = CGPoint(x: 4400, y: 4400)
            c.stage.place(m, 1); try await Task.sleep(for: .seconds(1))
            if e == "misura" {
            await run("scorrimento", 8) { t in c.stage.place(CGPoint(x: m.x + 2500 * sin(t * 1.3), y: m.y + 2500 * cos(t)), 1) }
            await run("zoom", 8) { t in c.stage.place(m, exp(sin(t * 1.5)) * 0.9) }
            await run("zoom largo", 6) { t in c.stage.place(m, 0.35 + 0.25 * sin(t * 1.5)) }
            }
            let y = o.content.layers[0].id; var w = 0.0
            for i in 0..<20 { var d = o.state[y]; d.strokes.append(stroke(i, 50_000)); w = max(w, await ms { o.ink(y, d) }) }
            print(String(format: "nuovo tratto, peggiore: %.1f ms", w))
            print(String(format: "annulla: %.1f ms", await ms { o.undoLast() }))
            print(String(format: "salva dopo un tratto: %.0f ms", try await ms { try await o.flush() }))
            // Aiuto alla penna: scrive come una penna vera, su un livello normale e su uno con tutti i 50.000 tratti.
            print("chiavi presenti: \(["anthropic", AIProvider.openai.account].map { Keychain.has($0) }) motore \(AIProvider.chosen.rawValue)")
            let v = c.stage.canvas, help = c.penHelp
            for all in [false, true] {
                if all { c.stage.replaceInk(PKDrawing(strokes: (0..<50_000).map { stroke($0, 50_000) })); try await Task.sleep(for: .seconds(2)) }
                for level in [0.1, 1] {
                    c.penHelp = level; var pts: [CGPoint] = [], live = 0.0, end = 0.0
                    // Una lettera ogni 0,4 s, con i punti di una penna a 240 al secondo.
                    await run("aiuto \(level), tratti \(v.drawing.strokes.count)", 6) { now in
                        let k = now.truncatingRemainder(dividingBy: 0.4), o = CGPoint(x: m.x - 150 + (now / 0.4).rounded(.down) * 20, y: m.y)
                        let a = CACurrentMediaTime()
                        if k < 0.3 {
                            if pts.isEmpty { guard c.claims(.zero, pen: true) else { print("aiuto spento"); return }; c.dragBegan(at: o) }
                            for i in 0..<4 { let t = (k + Double(i) / 480) * 20; pts.append(CGPoint(x: o.x + 8 * cos(t) + t, y: o.y + 12 * sin(t))) }
                            c.dragMoved(pts); live = max(live, (CACurrentMediaTime() - a) * 1000)
                        } else if !pts.isEmpty { c.dragEnded(pts, cancelled: false); pts = []; end = max(end, (CACurrentMediaTime() - a) * 1000) }
                    }
                    c.dragEnded([], cancelled: true)
                    print(String(format: "  mentre scrivi, peggiore: %.1f ms; stacco, peggiore: %.1f ms", live, end))
                }
            }
            c.penHelp = help
        } else {
            guard let id = l.items.keys.first else { print("manca la nota"); exit(1) }
            let s = try await NoteSession(library: l, id: id), y = s.content.layers[0].id
            print("riaperta: \(s.content.layers.map { s.state[$0.id].strokes.count }) rotti \(s.broken.count) illeggibili \(l.unreadable.count)")
            let wait = Double.random(in: 0.4...2)
            Thread.detachNewThread { Thread.sleep(forTimeInterval: wait); kill(getpid(), SIGKILL) }
            for i in 0..<10_000 { var d = s.state[y]; d.strokes.append(stroke(i, 50_000)); s.ink(y, d); try await s.flush() }
        }
        print("FINE"); fflush(stdout); exit(0)
    }
    private func run(_ name: String, _ secs: Double, _ f: @escaping (Double) -> Void) async {
        gaps = []; last = 0; t0 = CACurrentMediaTime(); step = f
        link = CADisplayLink(target: self, selector: #selector(tick)); link!.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120); link!.add(to: .main, forMode: .common)
        try? await Task.sleep(for: .seconds(secs)); link?.invalidate()
        let g = gaps.sorted(); guard !g.isEmpty else { return }
        print(String(format: "%@: %d fps, 99%% %.1f ms, peggiore %.1f ms, oltre 35 ms %d", name, Int(Double(g.count) / g.reduce(0, +) * 1000), g[g.count * 99 / 100], g.last!, g.count { $0 > 35 })); fflush(stdout)
    }
    @objc private func tick(_ l: CADisplayLink) { if last > 0 { gaps.append((l.timestamp - last) * 1000) }; last = l.timestamp; step?(CACurrentMediaTime() - t0) }
}
#endif
