import SwiftUI
import PencilKit

extension CanvasController {
    /// Righe della carta sotto un punto, se la carta ne ha.
    func rule(at p: CGPoint) -> (from: CGFloat, step: CGFloat)? {
        let paper = session.content.paper
        guard [.lines, .grid].contains(paper.style), let page = stage.pages.first(where: { $0.contains(p) }) ?? stage.pages.first else { return nil }
        return (page.minY, max(paper.spacing, 8))
    }
    /// Tratti scelti, nell'ordine dei livelli.
    var chosenInk: [PKStroke] { let p = selection.pick(session.state).strokes; return session.content.layers.flatMap { p[$0.id] ?? [] } }

    /// Dove comincia il testo nuovo e quanto è larga la riga.
    func place(size: CGFloat) -> (origin: CGPoint, width: CGFloat) {
        let v = stage.visibleRect, page = stage.pages.first { $0.contains(stage.middle) } ?? stage.pages.first ?? v
        let r = v.intersection(page.insetBy(dx: 32, dy: 32)), area = r.isNull || r.width < 60 ? page.insetBy(dx: 32, dy: 32) : r
        let w = min(area.width * 0.8, 700)
        var y = area.minY + area.height * 0.25
        if let l = rule(at: area.mid) { y = l.from + ((y - l.from) / l.step).rounded() * l.step + l.step - PersonalFont.baseline / PersonalFont.cell * size }
        return (CGPoint(x: area.midX - w / 2, y: y), w)
    }
    func insertInk(_ strokes: [PKStroke]) {
        let l = session.content.activeLayer
        guard session.state.isEditable(l) else { session.error = Self.lockedLayer; return }
        if let s = session.edit(String(localized: "Testo a mano"), { $0.paste(strokes: [l: strokes], objects: [], moved: .zero, to: l) }) { select(s) }
    }
    /// `same`: gli stessi tratti spostati; altrimenti tratti nuovi al posto dei vecchi.
    func replaceInk(chosen old: [PKStroke], with new: [PKStroke], same: Bool) {
        let ids = Set(old.map(\.id))
        let sel = session.edit(String(localized: "Sistema la scrittura")) { s -> Selection in
            var out = Selection(strokes: ids)
            if same {
                let by = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0) })
                for l in s.content.layers where s[l.id].strokes.contains(where: { ids.contains($0.id) }) { s[l.id] = PKDrawing(strokes: s[l.id].strokes.map { by[$0.id] ?? $0 }) }
            } else {
                let l = s.content.layers.first { l in s[l.id].strokes.contains { ids.contains($0.id) } }?.id ?? s.content.activeLayer
                out.delete(from: &s)
                out = s.paste(strokes: [l: new], objects: [], moved: .zero, to: l)
            }
            // Un nodo di scrittura segue i suoi tratti.
            let box = new.reduce(CGRect.null) { $0.union($1.renderBounds) }
            for i in s.content.objects.indices {
                guard case .strokes(let had) = s.content.objects[i].kind, !had.isDisjoint(with: ids) else { continue }
                s.content.objects[i].kind = .strokes(had.subtracting(ids).union(out.strokes)); s.content.objects[i].frame = box.insetBy(dx: -10, dy: -8)
            }
            return out.completed(in: s)
        }
        if let sel { select(sel) }
    }
}

/// Testo scritto con il proprio font, nuovo o al posto della scrittura scelta.
struct PersonalTextView: View {
    let c: CanvasController
    /// Scrittura da sistemare; vuota = testo nuovo.
    let old: [PKStroke]
    @State private var rewrite: Bool
    @State private var text = ""
    @State private var reading = false
    @State private var size: Double
    @State private var seed: UInt64 = .random(in: 0...UInt64.max)
    @State private var font: PersonalFont?
    @State private var problem: String?
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    init(c: CanvasController, tidy: Bool) {
        self.c = c; old = tidy ? c.chosenInk : []
        let line = c.session.content.paper.spacing, h = Tidy.letterHeight(old) / ((PersonalFont.baseline - PersonalFont.middle) / PersonalFont.cell)
        _rewrite = State(initialValue: old.isEmpty); _size = State(initialValue: min(max(old.isEmpty || h < 8 ? line : h, 16), 160))
    }
    private var box: CGRect { old.reduce(CGRect.null) { $0.union($1.renderBounds) } }
    private var result: [PKStroke] {
        guard rewrite else { return Tidy.align(old, rule: c.rule(at: box.mid)) }
        guard let font else { return [] }
        if old.isEmpty { let p = c.place(size: size), t = c.pen; return font.compose(text, origin: p.origin, width: p.width, size: size, ink: t.ink, seed: seed, pen: InkPen.size(t)) }
        let sizes = old.flatMap { s in s.path.map(\.size.width) }.sorted()
        return font.compose(text, origin: box.origin, width: max(box.width, size * 3), size: size, ink: old[0].ink, seed: seed, pen: sizes.isEmpty ? 3 : sizes[sizes.count / 2])
    }

    var body: some View {
        let strokes = result, missing = font?.missing(text) ?? []
        NavigationStack {
            Form {
                if !old.isEmpty { Picker("Come", selection: $rewrite) { Text("Allinea").tag(false); Text("Riscrivi col mio font").tag(true) }.pickerStyle(.segmented).listRowBackground(Color.clear).listRowInsets(EdgeInsets()) }
                if rewrite, font?.glyphs.isEmpty != false {
                    Section {
                        Text(problem ?? String(localized: "Per scrivere con la tua calligrafia, prima scrivi una volta le lettere."))
                        Button("Crea il mio font", systemImage: "signature") { c.sheet = .font }
                    }
                } else {
                    if rewrite {
                        Section {
                            TextField(reading ? "Leggo la scrittura…" : "Testo", text: $text, axis: .vertical).lineLimit(2...8).focused($typing)
                        } footer: {
                            if !missing.isEmpty { Text("Nel tuo font mancano: \(missing.map(String.init).joined(separator: " ")). Al loro posto resta uno spazio.").foregroundStyle(.orange) }
                            else if !old.isEmpty { Text(!reading && text.isEmpty ? "La scrittura non è stata letta: scrivi tu il testo." : "Correggi qui quello che non è stato letto bene.") }
                        }
                    }
                    Section("Anteprima") { InkPreview(strokes: strokes, dark: c.stage.traitCollection.userInterfaceStyle == .dark, paper: c.session.content.paper) }
                    if rewrite {
                        Section {
                            LabeledContent("Grandezza") { Slider(value: $size, in: 16...160, step: 2).accessibilityValue("\(Int(size)) punti") }
                            Button("Cambia le lettere", systemImage: "dice") { seed = .random(in: 0...UInt64.max) }
                        }
                    }
                }
            }
            .navigationTitle(old.isEmpty ? "Testo a mano" : "Sistema la scrittura").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(old.isEmpty ? "Inserisci" : "Applica") {
                        if old.isEmpty { c.insertInk(strokes) } else { c.replaceInk(chosen: old, with: strokes, same: !rewrite) }
                        dismiss()
                    }.disabled(strokes.isEmpty)
                }
            }
        }
        .interactiveDismissDisabled(rewrite && !text.isEmpty)
        .task {
            do { font = try PersonalFont.load(c.session.library.root) } catch { problem = String(localized: "Il tuo font non si legge: \(error.localizedDescription)") }
            guard !old.isEmpty else { typing = true; return }
            reading = true; let t = await Handwriting.text(PKDrawing(strokes: old)); reading = false
            if text.isEmpty { text = t }
        }
    }
}

private struct InkPreview: View {
    let strokes: [PKStroke], dark: Bool, paper: Paper
    var body: some View {
        let box = strokes.reduce(CGRect.null) { $0.union($1.renderBounds) }
        Group {
            if box.isNull || box.isEmpty { Text("Qui vedi come viene").foregroundStyle(.secondary) }
            else { Image(uiImage: image(box.insetBy(dx: -6, dy: -6))).resizable().scaledToFit() }
        }
        .frame(maxWidth: .infinity, minHeight: 110, maxHeight: 220)
        .listRowBackground(Color(hex: paper.color) ?? (dark ? Color.black : Color.white))
        .accessibilityLabel("Anteprima della scrittura")
    }
    private func image(_ r: CGRect) -> UIImage {
        var im = UIImage()
        UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent { im = PKDrawing(strokes: strokes).image(from: r, scale: min(3, 2400 / max(r.width, r.height))) }
        return im
    }
}
