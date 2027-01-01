import SwiftUI
import WidgetKit

extension AppModel {
    /// Ciò che si può mostrare fuori dall'app. Con il blocco di tutta l'app: niente.
    var shareable: [Item] { lock.enabled ? [] : library.recent }

    func follow(_ l: DeepLink) {
        guard !lock.sealed else { waiting.append { $0.follow(l) }; return }
        switch l {
        case .new: sheet = nil; path = []; place = .all; newNote(in: nil)
        case .open(let id):
            guard let i = library.items[id], !library.isTrashed(i) else { return }
            sheet = nil
            if path.last != id { place = .all; path = [id] }
        }
    }

    /// Riscrive l'elenco dei widget solo se è cambiato; ciò che non c'è più sparisce anche come immagine.
    func refreshWidgets() async {
        guard let dir = Feed.folder else { return }
        let f = Feed(library, sealed: lock.enabled), fm = FileManager.default, items = Set((f.recent + f.favorite).map(\.id))
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let keep = Set(items.map { $0.uuidString + ".jpg" })
            for u in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) where u.pathExtension == "jpg" && !keep.contains(u.lastPathComponent) { try fm.removeItem(at: u) }
            let changed = f != Feed.read()
            // Prima l'elenco: se il tempo finisce a metà mancano le immagini, non le esclusioni.
            if changed { try JSONEncoder().encode(f).write(to: dir.appending(path: "elenco.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]); WidgetCenter.shared.reloadAllTimelines() }
            var drawn = false
            for id in items {
                guard let i = library.items[id], let to = Feed.image(id) else { continue }
                if let d = try? to.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d >= i.modified { continue }
                guard let d = await Thumbs.image(i, package: library.package(id))?.jpegData(compressionQuality: 0.8) else { continue }
                // Nel frattempo può essere stato bloccato.
                guard !lock.enabled, let now = library.items[id], !library.isLocked(now), !library.isTrashed(now) else { continue }
                try d.write(to: to, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]); drawn = true
            }
            if drawn { WidgetCenter.shared.reloadAllTimelines() }
            if changed { TipmarkShortcuts.updateAppShortcutParameters() }
        } catch { /* Il widget resta com'era; si riprova alla prossima uscita dall'app. */ }
    }
}

extension Library {
    var recent: [Item] { open.filter { $0.kind != .folder }.sorted { $0.seen > $1.seen } }
}
extension Item { var seen: Date { max(opened ?? modified, modified) } }

extension Feed {
    @MainActor init(_ l: Library, sealed: Bool) {
        guard !sealed else { return }
        func top(_ i: [Item]) -> [Entry] { i.prefix(6).map { Entry(id: $0.id, name: $0.name, symbol: $0.kind.symbol, date: $0.seen) } }
        let r = l.recent
        recent = top(r); favorite = top(r.filter(\.favorite))
    }
}
