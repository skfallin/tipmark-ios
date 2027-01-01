import SwiftUI
import PencilKit

/// Risposta a ciò che è cerchiato, scritta sul foglio.
enum QuickAnswer {
    /// Il risultato, se il testo è solo un calcolo: niente AI e niente rete.
    static func sum(_ text: String) -> String? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasSuffix("=") { t.removeLast() }
        t = t.replacing(#/([\d)%])\s*[xX]\s*(?=[\d(√])/#) { "\($0.1)×" }
        guard t.contains(where: \.isNumber), t.contains(where: { "+-−–×*·÷/:^√%".contains($0) }), let v = try? Calculator.value(t) else { return nil }
        return Calculator.text(v, digits: 10)
    }
    /// Oltre, la risposta si legge a parte: comporla a mano bloccherebbe lo schermo.
    static let longest = 2000
    /// Quello che si scrive sul foglio: senza caratteri invisibili e, dopo un «=» già scritto, senza ripeterlo. Nil se non resta niente.
    static func clean(_ a: String, equals: Bool) -> String? {
        let seen = a.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || $0 == "\u{200D}" || ![.control, .format].contains($0.properties.generalCategory) }
        var t = String(String.UnicodeScalarView(seen)).trimmingCharacters(in: .whitespacesAndNewlines)
        if equals, t.hasPrefix("=") { t = t.dropFirst().trimmingCharacters(in: .whitespaces) }
        return t.isEmpty ? nil : t
    }
    /// Il primo posto libero dalla posizione di partenza in giù.
    static func free(_ r: CGRect, among taken: [CGRect], step: CGFloat?) -> CGRect {
        var r = r
        for t in taken.sorted(by: { $0.minY < $1.minY }) where t.intersects(r) {
            let d = t.maxY + 4 - r.minY
            r.origin.y += step.map { (d / $0).rounded(.up) * $0 } ?? d
        }
        return r
    }
}

extension CanvasController {
    /// Risponde alla selezione senza chiedere altro. La prima volta che un servizio esterno riceve qualcosa serve il permesso.
    func answerSelection(to target: AITarget = AITarget(.chosen)) {
        guard thinking == nil, let box = selection.bounds(in: session.state) else { return }
        let chosen = selection, p = target.provider
        thinking = Thinking(name: String(localized: "Leggo…"), work: Task { [weak self] in
            guard let self else { return }
            defer { thinking = nil }
            do {
                let (text, image) = await askable(false); try Task.checkCancellation()
                if let v = QuickAnswer.sum(text) { await write(v, for: chosen, was: box, equals: text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("="), sum: true); return }
                let picture = p != .apple || AppleEngine.seesImages ? image : nil
                guard p.problem == nil, picture != nil || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    // Il modulo dice cosa manca e porta alle impostazioni.
                    if selection == chosen { sheet = .ask(whole: false) } else { session.error = p.problem ?? String(localized: "Nella selezione non c'è testo.") }
                    return
                }
                let engine: any AIEngine
                do { engine = try target.engine() } catch AIError.notAllowed { if selection == chosen { consent = target }; return }
                thinking?.name = String(localized: "\(target.title) sta rispondendo…")
                let a = try await engine.answer(AITask.ask.request(nil, text: text, image: picture)).trimmingCharacters(in: .whitespacesAndNewlines)
                try Task.checkCancellation()
                let equals = text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("=") && !a.contains("\n") && a.count < 25
                guard a.utf8.count < 200_000, let text = QuickAnswer.clean(a, equals: equals) else { throw AIError.badAnswer }
                await write(text, for: chosen, was: box, equals: equals, sum: false)
            } catch is CancellationError {} catch { session.error = error.localizedDescription }
        })
    }

    /// `equals`: la scrittura finisce con «=», quindi si continua sulla stessa riga.
    func write(_ answer: String, for chosen: Selection, was: CGRect, equals: Bool, sum: Bool) async {
        // Mentre arrivava la risposta si può aver ricominciato a scrivere: il tratto in corso non va interrotto.
        while [.began, .changed].contains(stage.canvas.drawingGestureRecognizer.state) { try? await Task.sleep(for: .milliseconds(100)); if Task.isCancelled { return } }
        let state = session.state, picked = chosen.pick(state).strokes
        let layer = state.content.layers.first { picked[$0.id]?.isEmpty == false }?.id ?? state.content.activeLayer
        guard !session.readOnly, state.isEditable(layer) else { sheet = .answer(answer, why: String(localized: "Qui non si può scrivere: la nota o il livello sono bloccati.")); return }
        guard answer.count <= QuickAnswer.longest else { sheet = .answer(answer, why: String(localized: "È troppo lunga per scriverla sul foglio.")); return }
        let old = state.content.layers.flatMap { picked[$0.id] ?? [] }, box = chosen.bounds(in: state) ?? was
        let font: PersonalFont
        do { font = try PersonalFont.load(session.library.root) } catch { sheet = .answer(answer, why: String(localized: "Il tuo font non si legge: \(error.localizedDescription)")); return }

        let page = stage.pages.first { $0.contains(box.mid) } ?? .infinite, rule = rule(at: box.mid)
        let ink = old.last?.ink ?? pen.ink, sizes = old.flatMap { $0.path.map(\.size.width) }.sorted(), nib = sizes.isEmpty ? InkPen.size(pen) : sizes[sizes.count / 2]
        // Ciò che contiene tutta la selezione (una foto, una pagina importata) è il foglio su cui si scrive, non un ostacolo.
        let taken = state.content.layers.flatMap { state[$0.id].strokes.map(\.renderBounds) } + state.content.objects.map(\.bounds).filter { !$0.insetBy(dx: -2, dy: -2).contains(box) }
        let beside = state.content.layers.flatMap { state[$0.id].strokes }.filter { !chosen.strokes.contains($0.id) }.map(\.renderBounds) + state.content.objects.map(\.bounds).filter { !$0.insetBy(dx: -2, dy: -2).contains(box) }
        let lacking = font.missing(answer)
        var strokes: [PKStroke] = [], area = CGRect.null
        func bounds(_ s: [PKStroke]) -> CGRect { s.reduce(.null) { $0.union($1.renderBounds) } }

        if lacking.isEmpty {
            // Numeri e parentesi si misurano per intero, le parole dall'altezza delle minuscole.
            let boxes = old.map { Tidy.shape($0).box }, most = boxes.map(\.height).max() ?? 0
            let big = boxes.filter { $0.height > most * 0.5 }.sorted { $0.maxX < $1.maxX }, tall = big.map(\.height).sorted()
            if equals, let digits = font.digitHeight, !tall.isEmpty {
                let size = min(max(tall[tall.count / 2] / digits * PersonalFont.cell, 16), 160), ends = big.suffix(3).map(\.maxY).sorted()
                let s = font.compose(answer, origin: CGPoint(x: box.maxX + size * 0.15, y: ends[ends.count / 2] - size * PersonalFont.baseline / PersonalFont.cell), width: .greatestFiniteMagnitude, size: size, ink: ink, seed: .random(in: 0...UInt64.max), pen: nib)
                let b = bounds(s)
                // Se accanto non c'è posto, si va sotto.
                if b.maxX < page.maxX - 4, !beside.contains(where: { $0.intersects(b) }) { strokes = s; area = b }
            }
            if strokes.isEmpty {
                let h = Tidy.letterHeight(old) / ((PersonalFont.baseline - PersonalFont.middle) / PersonalFont.cell)
                var size = min(max(h < 8 ? state.content.paper.spacing : h, 16), 160)
                if let r = rule, abs(r.step / size - 1) < 0.3 { size = r.step }   // così ogni riga cade sul rigo
                let room = page.isInfinite ? 700 : page.maxX - 16 - box.minX, left = room < size * 4 && !page.isInfinite ? max(page.minX + 16, page.maxX - 16 - size * 8) : box.minX
                let width = min(max(box.width, size * 14), page.isInfinite ? 700 : page.maxX - 16 - left)
                let up = size * PersonalFont.baseline / PersonalFont.cell
                var y = box.maxY + size * 0.1
                if let r = rule { y = r.from + ((y + up - r.from) / r.step).rounded(.up) * r.step - up }
                strokes = font.compose((equals || !sum || !font.missing("=").isEmpty ? "" : "= ") + answer, origin: CGPoint(x: left, y: y), width: width, size: size, ink: ink, seed: .random(in: 0...UInt64.max), pen: nib)
                let b = bounds(strokes); area = QuickAnswer.free(b, among: taken, step: rule?.step)
                let move = CGAffineTransform(translationX: 0, y: area.minY - b.minY)
                for i in strokes.indices { strokes[i].transform = strokes[i].transform.concatenating(move) }
            }
        }
        if !strokes.isEmpty {
            guard fits(area, page) else { sheet = .answer(answer, why: String(localized: "Sulla pagina non c'è posto per scriverla.")); return }
            finish(session.edit(String(localized: "Risposta")) { $0.paste(strokes: [layer: strokes], objects: [], moved: .zero, to: layer) }, chosen)
            return
        }
        let style = TextStyle(), width = min(420, page.isInfinite ? 420 : max(page.maxX - 16 - box.minX, 120)), size = ObjectRenderer.textSize(answer, style, width: width)
        area = QuickAnswer.free(CGRect(x: box.minX, y: box.maxY + 8, width: width, height: size.height), among: taken, step: nil)
        guard fits(area, page) else { sheet = .answer(answer, why: String(localized: "Sulla pagina non c'è posto per scriverla.")); return }
        let o = CanvasObject(layer: layer, frame: area, kind: .text(answer, style))
        finish(session.edit(String(localized: "Risposta")) { s -> Selection in s.content.objects.append(o); return Selection(objects: [o.id]) }, chosen)
        session.error = font.glyphs.isEmpty ? String(localized: "Non hai ancora scritto il tuo font: la risposta è un testo normale.") : String(localized: "Al tuo font mancano \(lacking.prefix(12).map(String.init).joined(separator: " "))\(lacking.count > 12 ? String(localized: " e altri") : ""): la risposta è un testo normale.")
    }
    /// Il foglio verticale si allunga da solo; le pagine no.
    private func fits(_ r: CGRect, _ page: CGRect) -> Bool { session.content.layout != .paged || r.maxY <= page.maxY }
    private func finish(_ new: Selection?, _ chosen: Selection) { if let new, selection == chosen { select(new) } }
}

/// Quello che l'AI sta facendo, con il modo di fermarla.
struct Thinking { var name: String; let work: Task<Void, Never> }

/// La risposta, quando sul foglio non si può scrivere.
struct AnswerView: View {
    let text: String, why: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section { Text(text).textSelection(.enabled) } footer: { Text(why) }
                Button("Copia", systemImage: "document.on.document") { UIPasteboard.general.string = text }
            }
            .navigationTitle("Risposta").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi", systemImage: "xmark") { dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
}
