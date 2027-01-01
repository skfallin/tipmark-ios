import SwiftUI
import PencilKit

/// Aiuto alla penna: la linea segue la punta come tirata da un filo, quindi esce già ferma mentre si scrive.
enum PenGuide {
    static let inks: Set<PKInkingTool.InkType> = [.pen, .monoline, .fountainPen, .pencil]

    /// `level` va da 0 a 1. Il tremolio è della mano, quindi il filo si misura in punti dello schermo: per questo serve `zoom`.
    /// Conta la strada fatta, non il tempo: a parità di gesto la linea è la stessa, piano o veloce. Con `lift` raggiunge la punta.
    static func pull(_ hand: [CGPoint], level: CGFloat, zoom: CGFloat = 1, lift: Bool) -> [CGPoint] {
        // Due fili corti in fila: tolgono più tremolio di uno lungo e stringono meno le curve.
        let thread = 15 * pow(min(max(level, 0), 1), 1.5) / zoom
        guard thread > 0, let first = hand.first, let tip = hand.last else { return hand }
        let step = max(thread / 2, 1 / zoom)
        var a = first, b = first, out = [first]
        func move(to p: CGPoint, by d: CGFloat) {
            let k = 1 - exp(-d / thread)
            a = a + (p - a) * k; b = b + (a - b) * k
            if b.distance(out[out.count - 1]) > 0.7 / zoom { out.append(b) }
        }
        for (p, q) in zip(hand, hand.dropFirst()) {
            let d = p.distance(q); guard d > 0 else { continue }
            let n = max(1, (d / step).rounded(.up))
            for i in 1...Int(n) { move(to: p + (q - p) * (CGFloat(i) / n), by: d / n) }
        }
        guard lift else { return out + [b] }
        for _ in 0..<30 where b.distance(tip) > 0.7 / zoom { move(to: tip, by: thread / 2) }
        return out + [tip]
    }
}

struct PenHelpView: View {
    @Bindable var c: CanvasController
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SteadySample(level: c.penHelp).frame(height: 90).accessibilityHidden(true)
                    LabeledContent("Livello") { Text(c.penHelp == 0 ? "Spento" : "\(Int((c.penHelp * 10).rounded())) di 10").monospacedDigit() }
                    Slider(value: $c.penHelp, in: 0...1, step: 0.1) { Text("Aiuto alla scrittura") } minimumValueLabel: { Image(systemName: "scribble") } maximumValueLabel: { Image(systemName: "signature") }
                        .accessibilityValue(c.penHelp == 0 ? "Spento" : "\(Int((c.penHelp * 10).rounded())) di 10")
                } footer: { Text("La linea segue la penna come tirata da un filo: esce già ferma mentre scrivi e, quando stacchi, arriva alla punta. Più alzi, più il filo è lungo e il tratto è teso: i movimenti larghi si accorciano e si raddrizzano. Per scrivere vanno bene i livelli bassi e medi; a quelli alti le lettere piccole si chiudono. Qui sopra: in grigio la mano, a colori il risultato. Evidenziatore e righello restano come sono.") }
            }
            .navigationTitle("Aiuto alla scrittura").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fine", systemImage: "checkmark") { dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
}

/// Una scritta tremolante e come diventa, con lo stesso calcolo della penna.
private struct SteadySample: View {
    let level: Double
    var body: some View {
        Canvas { g, size in
            let hand = (0...240).map { i in
                let t = Double(i) / 240 * 5 * 2 * .pi, x = 0.09 + 0.82 * Double(i) / 240
                return CGPoint(x: size.width * x - 16 * sin(t) + 1.3 * sin(t * 7.3), y: size.height / 2 + 27 * cos(t) + 1.6 * sin(t * 5.9 + 1))
            }
            let line = PenGuide.pull(hand, level: level, lift: true)
            g.stroke(Path { $0.addLines(hand) }, with: .color(.secondary.opacity(level == 0 ? 1 : 0.45)), lineWidth: level == 0 ? 2.5 : 1.5)
            if level > 0 { g.stroke(Path { $0.addLines(line) }, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)) }
        }
    }
}
