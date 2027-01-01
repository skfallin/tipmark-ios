import SwiftUI

extension LinkDraft {
    /// Una nota diventa le sue immagini più il testo riconosciuto; un documento resta com'è.
    @MainActor static func make(_ s: NoteSession) async -> LinkDraft {
        let name = s.item.name, package = s.package
        if s.item.kind == .document { return LinkDraft(id: s.id, name: name, blocks: s.content.blocks) { try package.data($0) } }
        let shot = s.snapshot, rects = s.content.layout == .infinite ? [shot.wholeRect] : shot.pages
        var blocks = rects.indices.map { Block(kind: .image(String($0)), text: rects.count > 1 ? "Pagina \($0 + 1)" : "") }
        let rows = await NoteText(shot, original: s.item.original).rows().map(\.text).filter { !$0.isEmpty }
        if !rows.isEmpty { blocks += [Block(kind: .heading(2), text: "Testo riconosciuto")] + rows.map { Block(text: Inline.escape($0)) } }
        return LinkDraft(id: s.id, name: name, blocks: blocks) { b in
            guard let i = Int(b), rects.indices.contains(i), let d = await NoteRenderer.image(shot, rect: rects[i], scale: 2)?.pngData() else { throw CocoaError(.fileWriteOutOfSpace) }
            return d
        }
    }
}

/// Invii verso altre app. Vive con l'app: chiudere il pannello non li interrompe e non ne fa partire due.
@MainActor @Observable final class LinkHub {
    enum State: Equatable { case working, done(String), failed(String), gone }
    private(set) var notion: [UUID: State] = [:]
    private(set) var obsidian: [UUID: State] = [:]
    private(set) var page: String?
    private(set) var vault: String?
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let defaults: UserDefaults

    init(library: Library, defaults: UserDefaults = .standard) {
        self.library = library; self.defaults = defaults
        page = defaults.string(forKey: "notion.titolo"); vault = defaults.string(forKey: "obsidian.nome")
    }
    static var hasNotion: Bool { Keychain.has("notion") }
    static var hasTodoist: Bool { Keychain.has("todoist") }

    func choose(page id: String?, title: String?) { defaults.set(id, forKey: "notion.pagina"); defaults.set(title, forKey: "notion.titolo"); page = title }
    func choose(vault u: URL?) throws {
        guard let u else { for k in ["cartella", "nome", "file"] { defaults.removeObject(forKey: "obsidian." + k) }; vault = nil; return }
        let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
        defaults.set(try u.bookmarkData(), forKey: "obsidian.cartella"); defaults.set(u.lastPathComponent, forKey: "obsidian.nome"); defaults.removeObject(forKey: "obsidian.file")
        vault = u.lastPathComponent
    }

    /// `anew`: la pagina di prima non c'è più e la persona ha chiesto di crearne un'altra.
    func toNotion(_ s: NoteSession, anew: Bool = false) {
        guard notion[s.id] != .working else { return }
        notion[s.id] = .working
        finishInBackground { [self] in
            do {
                let old = anew ? nil : s.item.notion
                guard let token = Keychain.get("notion") else { throw LinkError.badKey }
                let parent = defaults.string(forKey: "notion.pagina")
                guard old != nil || parent != nil else { throw LinkError.notFound }
                try await Notion(token: token).send(await .make(s), to: old, under: parent ?? "") { l in try library.update(s.id) { $0.notion = l } }
                notion[s.id] = .done(old == nil ? "Pagina creata" : "Pagina aggiornata")
            } catch LinkError.gone { notion[s.id] = .gone } catch { notion[s.id] = .failed(error.localizedDescription) }
        }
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
                obsidian[s.id] = .done(kept ? "Salvata come «\(name)». Il file di prima è stato modificato, spostato o cancellato in Obsidian: non l'ho toccato." : last == nil ? "Salvata come «\(name)»" : "«\(name)» aggiornato")
            } catch { obsidian[s.id] = .failed(error.localizedDescription) }
        }
    }
}
