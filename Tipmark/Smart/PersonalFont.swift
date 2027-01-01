import PencilKit

/// La calligrafia di chi scrive: per ogni carattere alcune versioni, fatte di tratti.
/// Misure: il quadretto è alto 100, il rigo sta a y = 0, il bordo sinistro a x = 0.
struct PersonalFont {
    static let cell: CGFloat = 100, baseline: CGFloat = 70, middle: CGFloat = 38, variants = 3
    static let groups: [(title: String, chars: [Character])] = [
        (String(localized: "Minuscole"), Array("abcdefghijklmnopqrstuvwxyz")), (String(localized: "Accentate"), Array("àèéìòùÈ")), (String(localized: "Maiuscole"), Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")),
        (String(localized: "Numeri"), Array("0123456789")), (String(localized: "Punteggiatura"), Array(".,;:!?'\"()-/")), (String(localized: "Segni"), Array("+×÷=<>%€@#&°√π[]*_")),
    ]
    static let all = groups.flatMap(\.chars)

    var glyphs: [Character: [PKDrawing]] = [:]

    /// Virgolette, trattini e puntini tipografici diventano quelli che si scrivono a mano.
    static func plain(_ t: String) -> String {
        var s = t.precomposedStringWithCanonicalMapping
        for (a, b) in [("’", "'"), ("‘", "'"), ("“", "\""), ("”", "\""), ("«", "\""), ("»", "\""), ("–", "-"), ("—", "-"), ("−", "-"), ("…", "..."), ("\t", " "), ("\r\n", "\n")] { s = s.replacingOccurrences(of: a, with: b) }
        return s
    }
    /// Altezza tipica delle cifre scritte, nelle misure del font.
    var digitHeight: CGFloat? {
        let h = "0123456789".compactMap { glyphs[$0]?.first { !$0.strokes.isEmpty } }.map { d in d.strokes.map { Tidy.shape($0).box }.reduce(CGRect.null) { $0.union($1) }.height }.filter { $0 > 4 }.sorted()
        return h.isEmpty ? nil : h[h.count / 2]
    }
    private func has(_ c: Character) -> Bool { glyphs[c]?.contains { !$0.strokes.isEmpty } == true }
    /// Caratteri del testo che non sono ancora stati scritti, nell'ordine in cui compaiono.
    func missing(_ text: String) -> [Character] {
        var out: [Character] = []
        for c in Self.plain(text) where !c.isWhitespace && !has(c) && !out.contains(c) { out.append(c) }
        return out
    }

    /// `size` è l'altezza della riga; `pen` la dimensione dei punti con cui si scrive.
    func compose(_ text: String, origin: CGPoint, width: CGFloat, size: CGFloat, ink: PKInk, seed: UInt64, pen: CGFloat = 3) -> [PKStroke] {
        var dice = Dice(state: seed), last: [Character: Int] = [:], out: [PKStroke] = []
        let k = size / Self.cell
        var x: CGFloat = 0, y = origin.y + Self.baseline * k
        struct Letter { var drawing: PKDrawing?; var width: CGFloat; var scale: CGFloat }
        func letter(_ c: Character) -> Letter {
            let list = (glyphs[c] ?? []).filter { !$0.strokes.isEmpty }
            guard !list.isEmpty else { return Letter(drawing: nil, width: 40 * k, scale: k) }
            var i = Int(dice.next() % UInt64(list.count))
            if list.count > 1, i == last[c] { i = (i + 1) % list.count }
            last[c] = i
            let s = k * (1 + dice.jitter(0.03))
            return Letter(drawing: list[i], width: Self.right(list[i]) * s, scale: s)
        }
        for line in Self.plain(text).split(separator: "\n", omittingEmptySubsequences: false) {
            for word in line.split(separator: " ") {
                let letters = word.map(letter), gaps = letters.map { _ in (9 + dice.jitter(2)) * k }
                let w = zip(letters, gaps).reduce(0) { $0 + $1.0.width + $1.1 } - (gaps.last ?? 0)
                if x > 0, x + w > width { x = 0; y += size }
                for (l, gap) in zip(letters, gaps) {
                    if x > 0, x + l.width > width { x = 0; y += size }
                    if let d = l.drawing {
                        let t = CGAffineTransform(scaleX: l.scale, y: l.scale).concatenating(CGAffineTransform(rotationAngle: dice.jitter(0.025)))
                            .concatenating(CGAffineTransform(translationX: origin.x + x, y: y + dice.jitter(1.5) * k))
                        out += Self.strokes(d, t, ink: ink, pen: pen)
                    }
                    x += l.width + gap
                }
                x += (24 + dice.jitter(5)) * k
            }
            x = 0; y += size
        }
        return out
    }
    /// I tratti nuovi tengono la pressione dell'originale, ma con la penna scelta.
    private static func strokes(_ d: PKDrawing, _ t: CGAffineTransform, ink: PKInk, pen: CGFloat) -> [PKStroke] {
        let sizes = d.strokes.flatMap { s in s.path.map { max($0.size.width, $0.size.height) } }.sorted()
        let typical = max(sizes.isEmpty ? 1 : sizes[sizes.count / 2], 0.01)
        return d.strokes.map { s in
            let m = s.transform.concatenating(t)
            let points = s.path.map { p -> PKStrokePoint in
                let z = pen * min(max(max(p.size.width, p.size.height) / typical, 0.6), 1.6)
                return PKStrokePoint(location: p.location.applying(m), timeOffset: p.timeOffset, size: CGSize(width: z, height: z), opacity: p.opacity, force: p.force, azimuth: p.azimuth, altitude: p.altitude)
            }
            return PKStroke(ink: ink, path: PKStrokePath(controlPoints: points, creationDate: .now))
        }
    }
    private static func span(_ d: PKDrawing) -> (CGFloat, CGFloat) {
        let x = d.strokes.flatMap { s in s.path.map { $0.location.applying(s.transform).x } }
        return (x.min() ?? 0, x.max() ?? 0)
    }
    private static func right(_ d: PKDrawing) -> CGFloat { max(span(d).1, 4) }

    // MARK: quadretto in cui si scrive
    /// Dal quadretto largo `side` alle misure del font.
    static func glyph(from d: PKDrawing, side: CGFloat) -> PKDrawing {
        let k = cell / side
        return d.transformed(using: CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: -span(d).0 * k, y: -baseline)))
    }
    /// Al contrario, al centro del quadretto.
    static func drawing(from g: PKDrawing, side: CGFloat) -> PKDrawing {
        let k = side / cell
        return g.transformed(using: CGAffineTransform(translationX: (cell - span(g).1) / 2, y: baseline).concatenating(CGAffineTransform(scaleX: k, y: k)))
    }

    // MARK: traccia da ricalcare
    /// Un carattere semplice, da quaderno, con le minuscole alte quanto lo spazio tra le due righe.
    private static let school: CTFont = {
        let f = CTFontCreateWithName("ChalkboardSE-Light" as CFString, 100, nil)
        return CTFontCreateCopyWithAttributes(f, 100 * (baseline - middle) / max(CTFontGetXHeight(f), 1), nil, nil)
    }()
    /// Contorno nelle misure del font: rigo a y = 0, bordo sinistro a x = 0.
    static func outline(_ c: Character) -> CGPath? {
        let s = String(c) as CFString, n = CFStringGetLength(s), f = CTFontCreateForString(school, s, CFRange(location: 0, length: n))
        var u = Array(String(c).utf16), g = [CGGlyph](repeating: 0, count: n)
        guard CTFontGetGlyphsForCharacters(f, &u, &g, n), let p = CTFontCreatePathForGlyph(f, g[0], nil) else { return nil }
        let b = p.boundingBoxOfPath
        var t = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -b.minX, ty: 0)
        return p.copy(using: &t)
    }
    /// Le quattro righe del quadretto: aste in alto, minuscole, rigo, aste in basso.
    static let lines: [CGFloat] = [baseline + (outline("d")?.boundingBoxOfPath.minY ?? -50), middle, baseline, baseline + (outline("p")?.boundingBoxOfPath.maxY ?? 16)]

    // MARK: archivio, dentro la libreria
    static func url(_ root: URL) -> URL { root.appending(path: "calligrafia.json") }
    static func load(_ root: URL) throws -> PersonalFont {
        guard FileManager.default.fileExists(atPath: url(root).path) else { return PersonalFont() }
        var f = PersonalFont()
        for (k, v) in try JSONDecoder().decode([String: [Data]].self, from: Data(contentsOf: url(root))) { if let c = k.first { f.glyphs[c] = try v.map { try PKDrawing(data: $0) } } }
        return f
    }
    func save(_ root: URL) throws {
        let d = Dictionary(uniqueKeysWithValues: glyphs.map { (String($0), $1.map { $0.dataRepresentation() }) })
        try JSONEncoder().encode(d).write(to: Self.url(root), options: .atomic)
    }
}

/// Caso ripetibile: lo stesso seme dà la stessa scrittura.
struct Dice {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// Da −r a r.
    mutating func jitter(_ r: CGFloat) -> CGFloat { (CGFloat(next() >> 11) / CGFloat(1 << 53) * 2 - 1) * r }
}
