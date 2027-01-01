import SwiftUI

/// Modifiche a un documento di testo. Annulla, salvataggio e versioni sono quelli delle note.
@MainActor @Observable final class DocEditor {
    let session: NoteSession
    struct Focus: Equatable { var id: UUID, caret: Int, serial: Int }
    enum Sheet: Identifiable { case table(UUID?), equation(UUID?), link, versions, cards(String?), send, ask, export(URL); var id: String { "\(self)" } }
    /// Dove deve andare il cursore.
    private(set) var focus: Focus?
    /// Blocco in cui si sta scrivendo.
    var editing: UUID? { didSet { if let editing { last = editing } } }
    /// Dove si stava scrivendo: aprire un pannello chiude la tastiera.
    @ObservationIgnored private var last: UUID?
    var sheet: Sheet?
    @ObservationIgnored var selection = NSRange()
    var blocks: [Block] { session.content.blocks }

    init(session: NoteSession) {
        self.session = session
        if session.content.blocks.isEmpty { session.quiet { $0.blocks = [Block()] } }
    }
    func index(_ id: UUID) -> Int? { blocks.firstIndex { $0.id == id } }
    func block(_ id: UUID?) -> Block? { id.flatMap(index).map { blocks[$0] } }
    func go(to id: UUID, _ caret: Int = 0) { focus = Focus(id: id, caret: caret, serial: (focus?.serial ?? 0) + 1) }
    var selected: String? {
        guard selection.length > 0, let b = block(last), let r = Range(selection, in: b.text) else { return nil }
        return String(b.text[r])
    }
    private func edit(_ name: String, _ f: (inout [Block]) -> Void) {
        session.edit(name) { f(&$0.content.blocks); if $0.content.blocks.isEmpty { $0.content.blocks = [Block()] } }
    }

    // MARK: scrivere
    /// Scorciatoie all'inizio di un paragrafo: "# ", "- ", "1. ", "[ ] ", "> ".
    private static let marks: [(String, Block.Kind)] = [("### ", .heading(3)), ("## ", .heading(2)), ("# ", .heading(1)), ("- ", .bullet), ("* ", .bullet), ("1. ", .numbered), ("1) ", .numbered), ("[ ] ", .task(done: false)), ("[] ", .task(done: false)), ("> ", .quote), ("``` ", .code)]
    func setText(_ t: String, in id: UUID, typed: Bool = false) {
        guard let i = index(id), blocks[i].text != t else { return }
        let old = blocks[i]
        if typed, old.kind == .paragraph || old.kind == .bullet {
            if let (m, k) = Self.marks.first(where: { t.hasPrefix($0.0) && !old.text.hasPrefix($0.0) }), old.kind == .paragraph || k == .task(done: false) {
                edit(String(localized: "Stile")) { $0[i].kind = k; $0[i].text = String(t.dropFirst(m.count)) }
                return go(to: id)
            }
            if t == "---", old.kind == .paragraph {
                let next = Block()
                edit(String(localized: "Linea")) { $0[i].kind = .rule; $0[i].text = ""; $0.insert(next, at: i + 1) }
                return go(to: next.id)
            }
        }
        session.edit(String(localized: "Testo"), merging: id) { $0.content.blocks[i].text = t }
    }
    func split(_ id: UUID, at r: NSRange) {
        guard let i = index(id), let at = Range(r, in: blocks[i].text) else { return }
        let b = blocks[i]
        if b.text.isEmpty, b.kind != .paragraph { if b.indent > 0 { indent(id, -1) } else { setKind(.paragraph, of: id) }; return }
        var next = Block(text: String(b.text[at.upperBound...]))
        switch b.kind {
        case .bullet, .numbered, .quote: next.kind = b.kind; next.indent = b.indent
        case .task: next.kind = .task(done: false); next.indent = b.indent
        default: break
        }
        edit(String(localized: "Nuova riga")) { $0[i].text = String(b.text[..<at.lowerBound]); $0.insert(next, at: i + 1) }
        go(to: next.id)
    }
    /// Cancella premuto all'inizio del blocco.
    func mergeBack(_ id: UUID) {
        guard let i = index(id) else { return }
        let b = blocks[i]
        if case .image = b.kind { return }
        if b.indent > 0 { return indent(id, -1) }
        if b.kind != .paragraph { setKind(.paragraph, of: id); return go(to: id) }
        guard i > 0 else { return }
        let p = blocks[i - 1]
        switch p.kind {
        case .rule: edit(String(localized: "Elimina linea")) { $0.remove(at: i - 1) }
        case .table, .equation, .image: if b.text.isEmpty { edit(String(localized: "Elimina riga")) { $0.remove(at: i) } }
        default:
            let caret = p.text.utf16.count
            edit(String(localized: "Unisci")) { $0[i - 1].text += b.text; $0.remove(at: i) }
            go(to: p.id, caret)
        }
    }
    /// Testo incollato con più righe: si legge come Markdown.
    func paste(_ t: String, in id: UUID, at r: NSRange) {
        guard let i = index(id), let at = Range(r, in: blocks[i].text) else { return }
        let b = blocks[i], tail = String(b.text[at.upperBound...]); var new = Markdown.parse(t, image: { _ in nil })
        guard !new.isEmpty else { return }
        let head = String(b.text[..<at.lowerBound])
        if new[0].kind == .paragraph || !head.isEmpty { new[0].kind = b.kind; new[0].indent = b.indent; new[0].text = head + new[0].text }
        new[0].id = b.id
        let last = new[new.count - 1], caret = last.text.utf16.count
        switch last.kind { case .table, .rule, .equation: if !tail.isEmpty { new.append(Block(text: tail)) }; default: new[new.count - 1].text += tail }
        edit(String(localized: "Incolla")) { $0.replaceSubrange(i...i, with: new) }
        go(to: new[new.count - 1].id, new.last?.id == last.id ? caret : 0)
    }
    /// Mette o toglie un segno attorno alla selezione (grassetto, corsivo, codice).
    func wrap(_ mark: String) {
        guard let id = editing, let b = block(id), b.kind != .code, let r = Range(selection, in: b.text) else { return }
        let n = mark.utf16.count, s = String(b.text[r]), before = String(b.text[..<r.lowerBound]), after = String(b.text[r.upperBound...])
        // Un asterisco solo non deve disfare i due del grassetto.
        let stars = min(before.reversed().prefix { $0 == "*" }.count, after.prefix { $0 == "*" }.count)
        if before.hasSuffix(mark), after.hasPrefix(mark), mark != "*" || stars != 2 {
            setText(String(before.dropLast(mark.count)) + s + String(after.dropFirst(mark.count)), in: id); go(to: id, selection.location - n + selection.length)
        } else { setText(before + mark + s + mark + after, in: id); go(to: id, selection.location + n + selection.length) }
    }
    func addLink(_ u: URL) {
        let b: Block
        if let x = block(last) { b = x } else if let x = blocks.last, x.kind == .paragraph || x.isList { b = x; selection = NSRange(location: x.text.utf16.count, length: 0) }
        else { b = Block(); insert(b); selection = NSRange() }
        let id = b.id, r = Range(selection, in: b.text) ?? b.text.endIndex..<b.text.endIndex, s = b.text[r]
        // Le parentesi chiuderebbero il link prima del tempo.
        let to = u.absoluteString.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
        let l = "[\(s.isEmpty ? u.host() ?? "link" : String(s))](\(to))"
        setText(b.text.replacingCharacters(in: r, with: l), in: id)
        go(to: id, selection.location + l.utf16.count)
    }

    // MARK: blocchi
    func setKind(_ k: Block.Kind, of id: UUID) {
        guard let i = index(id) else { return }
        edit(String(localized: "Stile")) { $0[i].kind = k; if !$0[i].isList { $0[i].indent = 0 } }
    }
    func indent(_ id: UUID, _ by: Int) {
        guard let i = index(id), blocks[i].isList else { return }
        // Non più di un passo oltre la voce sopra.
        let top = i > 0 && blocks[i - 1].isList ? blocks[i - 1].indent + 1 : 0
        edit(String(localized: "Rientro")) { $0[i].indent = max(0, min($0[i].indent + by, max(top, by < 0 ? 8 : 0), 8)) }
    }
    func move(_ id: UUID, _ by: Int) {
        guard let i = index(id), blocks.indices.contains(i + by) else { return }
        edit(String(localized: "Sposta")) { $0.swapAt(i, i + by) }
    }
    func delete(_ id: UUID) {
        guard let i = index(id) else { return }
        edit(String(localized: "Elimina")) { $0.remove(at: i) }
        if editing == id { go(to: blocks[max(0, i - 1)].id, .max) }
    }
    /// Aggiunge sotto al blocco in cui si scrive, o in fondo; un paragrafo vuoto lascia il posto.
    func insert(_ b: Block) {
        let i = last.flatMap(index) ?? blocks.count - 1, empty = blocks[i].kind == .paragraph && blocks[i].text.isEmpty
        let next = Block(), text = b.kind == .paragraph, needs = i == blocks.count - 1 && !text
        edit(String(localized: "Inserisci")) { $0.replaceSubrange((empty ? i : i + 1)..<(i + 1), with: [b]); if needs { $0.append(next) } }
        if needs { go(to: next.id) } else if text { go(to: b.id, .max) }
    }
    /// Una riga, un paragrafo; tutto insieme si annulla in un colpo.
    func insert(paragraphs t: String) {
        let new = t.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { Block(text: $0) }
        guard let end = new.last else { return }
        let i = last.flatMap(index) ?? blocks.count - 1, empty = blocks[i].kind == .paragraph && blocks[i].text.isEmpty
        edit(String(localized: "Inserisci")) { $0.replaceSubrange((empty ? i : i + 1)..<(i + 1), with: new) }
        go(to: end.id, .max)
    }
    /// Un paragrafo nuovo in fondo.
    func append() { last = blocks.last?.id; insert(Block()) }
    func save(_ k: Block.Kind, text: String = "", in id: UUID?) {
        if let id, let i = index(id) { edit(String(localized: "Modifica")) { $0[i].kind = k; $0[i].text = text } } else { insert(Block(kind: k, text: text)) }
    }
    func insertImage(_ d: Data) async {
        guard Assets.size(of: d) != nil else { session.error = String(localized: "Questo file non è un'immagine leggibile."); return }
        do { insert(Block(kind: .image(try await session.put(d, ext: Assets.type(of: d))))) } catch { session.error = error.localizedDescription }
    }

    // MARK: esportare
    /// Con immagini il Markdown esce in uno ZIP insieme ai loro file.
    func export(word: Bool) {
        let p = session.package, name = session.item.name
        do {
            if word { sheet = .export(try Exporter.temp(Docx.write(blocks) { try? p.data($0) }, name: name, ext: "docx")); return }
            let text = Data(Markdown.write(blocks).utf8), images = Set(blocks.compactMap(\.blob)).sorted()
            if images.isEmpty { sheet = .export(try Exporter.temp(text, name: name, ext: "md")) }
            else { sheet = .export(try Exporter.temp(Zip.write([(FileName.safe(name, ext: "md"), text)] + images.map { ($0, try p.data($0)) }), name: name, ext: "zip")) }
        } catch { session.error = String(localized: "Esportazione non riuscita. ") + error.localizedDescription }
    }
}
