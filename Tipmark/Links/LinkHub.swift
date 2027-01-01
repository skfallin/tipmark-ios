import SwiftUI

extension LinkDraft {
    /// Una nota diventa le sue immagini più il testo riconosciuto; un documento resta com'è.
    @MainActor static func make(_ s: NoteSession) async -> LinkDraft {
        let name = s.item.name, package = s.package
        if s.item.kind == .document { return LinkDraft(id: s.id, name: name, blocks: s.content.blocks) { try package.data($0) } }
        let shot = s.snapshot, rects = s.content.layout == .infinite ? [shot.wholeRect] : shot.pages
        var blocks = rects.indices.map { Block(kind: .image(String($0)), text: rects.count > 1 ? String(localized: "Pagina \($0 + 1)") : "") }
        let rows = await NoteText(shot, original: s.item.original).rows().map(\.text).filter { !$0.isEmpty }
        if !rows.isEmpty { blocks += [Block(kind: .heading(2), text: String(localized: "Testo riconosciuto"))] + rows.map { Block(text: Inline.escape($0)) } }
        return LinkDraft(id: s.id, name: name, blocks: blocks) { b in
            guard let i = Int(b), rects.indices.contains(i), let d = await NoteRenderer.image(shot, rect: rects[i], scale: 2)?.pngData() else { throw CocoaError(.fileWriteOutOfSpace) }
            return d
        }
    }
}

/// Esportazioni in Obsidian. Vive con l'app: chiudere il pannello non li interrompe e non ne fa partire due.
@MainActor @Observable final class LinkHub {
    enum State: Equatable { case working, done(String), failed(String) }
    private(set) var obsidian: [UUID: State] = [:]
    private(set) var vault: String?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults; vault = defaults.string(forKey: "obsidian.nome")
    }
    func choose(vault u: URL?) throws {
        guard let u else { for k in ["cartella", "nome", "file"] { defaults.removeObject(forKey: "obsidian." + k) }; vault = nil; return }
        let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
        defaults.set(try u.bookmarkData(), forKey: "obsidian.cartella"); defaults.set(u.lastPathComponent, forKey: "obsidian.nome"); defaults.removeObject(forKey: "obsidian.file")
        vault = u.lastPathComponent
    }

    func toObsidian(_ s: NoteSession) {
        guard obsidian[s.id] != .working else { return }
        obsidian[s.id] = .working
        finishInBackground { [self] in
            do {
                var stale = false
                guard let b = defaults.data(forKey: "obsidian.cartella"), let u = try? URL(resolvingBookmarkData: b, bookmarkDataIsStale: &stale) else { throw LinkError.noFolder }
                let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
                guard FileManager.default.fileExists(atPath: u.path) else { throw LinkError.noFolder }
                if stale, let n = try? u.bookmarkData() { defaults.set(n, forKey: "obsidian.cartella") }
                let last = (defaults.dictionary(forKey: "obsidian.file") as? [String: String])?[s.id.uuidString]
                let name = try await Obsidian.write(await .make(s), in: u, last: last)
                // Riletto adesso: intanto può essere finita l'esportazione di un'altra nota.
                var files = defaults.dictionary(forKey: "obsidian.file") as? [String: String] ?? [:]
                files[s.id.uuidString] = name; defaults.set(files, forKey: "obsidian.file")
                let kept = last != nil && last != name
                obsidian[s.id] = .done(kept ? String(localized: "Salvata come «\(name)». Il file di prima è stato modificato, spostato o cancellato in Obsidian: non l'ho toccato.") : last == nil ? String(localized: "Salvata come «\(name)»") : String(localized: "«\(name)» aggiornato"))
            } catch { obsidian[s.id] = .failed(error.localizedDescription) }
        }
    }
}
