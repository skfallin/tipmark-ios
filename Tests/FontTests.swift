import Testing
import PencilKit
@testable import Tipmark

/// Ogni lettera è un trattino verticale alto 40 che poggia sul rigo.
private func font(_ s: String = "abcdefgh", variants: Int = 3) -> PersonalFont {
    var f = PersonalFont()
    for ch in s { f.glyphs[ch] = (0..<variants).map { v in PKDrawing(strokes: [ink([CGPoint(x: 0, y: -40), CGPoint(x: 8 + CGFloat(v) * 4, y: -20), CGPoint(x: 20, y: 0)], width: 3)]) } }
    return f
}
/// Parola a zig-zag: punte in basso a `base`, alta `h`, inclinata di `slope`.
private func word(_ x: CGFloat, _ base: CGFloat, h: CGFloat = 20, slope: CGFloat = 0, w: CGFloat = 60) -> PKStroke {
    ink((0...60).map { i in
        let k = CGFloat(i) / 60, tooth = abs((k * 6).truncatingRemainder(dividingBy: 1) * 2 - 1)
        return CGPoint(x: x + k * w, y: base - h * tooth + slope * k * w)
    }, width: 3)
}
private func points(_ s: PKStroke) -> [CGPoint] { s.path.map { $0.location.applying(s.transform) } }
private func low(_ s: PKStroke) -> CGFloat { s.samples(1).map(\.y).max()! }

struct FontTests {
    let ink1 = PKInk(.pen, color: .blue)
    @Test func composeWrapsAtWidth() {
        let out = font().compose("abc def gh abc def gh", origin: CGPoint(x: 100, y: 50), width: 90, size: 40, ink: ink1, seed: 1)
        #expect(out.count == 16)
        let p = out.flatMap(points)
        #expect(p.map(\.x).max()! <= 192 && p.map(\.x).min()! >= 98)
        #expect(p.map(\.y).max()! > 50 + 40 * 1.6)
        #expect(out.allSatisfy { $0.ink.color == ink1.color })
        // Una parola più larga della riga va a capo da sola.
        let long = font().compose("abcdefghabcdefgh", origin: .zero, width: 60, size: 40, ink: ink1, seed: 1).flatMap(points)
        #expect(long.map(\.x).max()! <= 62)
    }
    @Test func missingGlyphIsReported() {
        #expect(font().missing("abz é a\nz’") == ["z", "é", "'"])
        #expect(font().missing("ab cd").isEmpty)
    }
    @Test func sameSeedSameStrokes() {
        let f = font()
        func go(_ seed: UInt64) -> [[CGPoint]] { f.compose("abc abc", origin: .zero, width: 400, size: 40, ink: ink1, seed: seed).map(points) }
        #expect(go(7) == go(7)); #expect(go(7) != go(8))
        // La stessa lettera ripetuta non è mai una copia.
        let s = go(7); #expect(s[0].map { $0.x - s[0][0].x } != s[3].map { $0.x - s[3][0].x })
    }
    @Test func savedFontComesBack() throws {
        let u = tempDir(); let f = font("aè")
        #expect(try PersonalFont.load(u).glyphs.isEmpty)
        try f.save(u)
        let g = try PersonalFont.load(u)
        #expect(Set(g.glyphs.keys) == ["a", "è"] && g.glyphs["è"]?.count == 3)
        try Data("rotto".utf8).write(to: PersonalFont.url(u))
        #expect(throws: (any Error).self) { try PersonalFont.load(u) }
    }
    @Test func alignPutsWordsOnBaseline() {
        // Due righe storte, con parole di altezza diversa e una in salita.
        let s = [word(0, 100), word(80, 108, h: 26), word(160, 94, slope: -0.12), word(4, 160), word(84, 151, h: 16)]
        let out = Tidy.align(s)
        let b = out.map(low)
        #expect(abs(b[0] - b[1]) < 1.5 && abs(b[1] - b[2]) < 2.5 && abs(b[3] - b[4]) < 1.5, "\(b)")
        #expect(b[3] - b[0] > 35)
        let h = out.map { $0.samples(1).map(\.y).max()! - $0.samples(1).map(\.y).min()! }
        #expect(h.max()! - h.min()! < 4, "\(h)")
        // Con le righe della carta, si scrive sulle righe.
        let r = Tidy.align(s, rule: (0, 32)).map(low)
        #expect(r.allSatisfy { abs($0 - ($0 / 32).rounded() * 32) < 3 }, "\(r)")
    }
    @Test func alignKeepsStrokeCount() {
        let dot = ink([CGPoint(x: 30, y: 70), CGPoint(x: 31, y: 70)], width: 3)
        let s = [word(0, 100), dot, word(80, 108), word(0, 160)]
        let out = Tidy.align(s)
        #expect(out.map(\.id) == s.map(\.id))
        // Il puntino resta con la sua parola.
        #expect(low(out[1]) < low(out[0]) - 15)
        #expect(Tidy.align([]).isEmpty && Tidy.align([dot]).count == 1)
    }
}
