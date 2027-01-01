import Foundation
import Observation

enum LibraryError: LocalizedError, Equatable {
    case intoItself, notFound, locked
    var errorDescription: String? {
        switch self {
        case .intoItself: String(localized: "Una cartella non può stare dentro sé stessa.")
        case .notFound: String(localized: "Questo elemento non esiste più.")
        case .locked: String(localized: "Questa cartella è bloccata.")
        }
    }
}

@MainActor @Observable final class Library {
    private(set) var root: URL
    private(set) var items: [UUID: Item] = [:]
    /// Pacchetti che non si leggono: si mostrano, non si nascondono.
    private(set) var unreadable: [URL] = []

    init(root: URL) throws { self.root = root; try reload() }

    func reload() throws { (items, unreadable) = try Self.scan(root) }

    /// Rilegge un solo elemento cambiato sul disco da altri (iCloud, ripristino).
    func refresh(_ id: UUID) { items[id] = (try? package(id).item()).flatMap { $0.id == id ? $0 : nil } }

    nonisolated static func scan(_ root: URL) throws -> ([UUID: Item], [URL]) {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var found: [UUID: Item] = [:], bad: [URL] = []
        for u in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) where u.pathExtension == "tipmark" {
            // Il nome della cartella comanda: una copia del pacchetto non può sostituire l'originale.
            if let i = try? Package(url: u).item(), u.deletingPathExtension().lastPathComponent == i.id.uuidString { found[i.id] = i } else { bad.append(u) }
        }
        return (found, bad)
    }

    func switchRoot(_ new: URL) throws { let r = try Self.scan(new); root = new; (items, unreadable) = r }

    func package(_ id: UUID) -> Package { Package(url: root.appending(path: "\(id.uuidString).tipmark")) }

    // MARK: albero
    /// Risale i genitori; si ferma su cicli o genitori assenti.
    func ancestors(of id: UUID) -> [Item] {
        var out: [Item] = [], seen: Set<UUID> = [id], next = items[id]?.parent
        while let p = next, let i = items[p], seen.insert(p).inserted { out.append(i); next = i.parent }
        return out
    }
    func isTrashed(_ i: Item) -> Bool { i.trashed != nil || ancestors(of: i.id).contains { $0.trashed != nil } }
    func isLocked(_ i: Item) -> Bool { i.locked || ancestors(of: i.id).contains(where: \.locked) }

    /// Orfani e cicli compaiono in cima, così niente sparisce.
    func parent(of i: Item) -> UUID? {
        guard let p = i.parent, let folder = items[p], folder.kind == .folder else { return nil }
        if ancestors(of: p).contains(where: { $0.id == i.id }) || p == i.id { return nil }
        if folder.trashed == nil && ancestors(of: p).allSatisfy({ $0.trashed == nil }) { return p }
        return i.trashed == nil ? p : nil
    }
    func children(of folder: UUID?) -> [Item] {
        items.values.filter { $0.trashed == nil && parent(of: $0) == folder && !isTrashed($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var trashed: [Item] { items.values.filter { $0.trashed != nil }.sorted { $0.trashed! > $1.trashed! } }
    var alive: [Item] { items.values.filter { !isTrashed($0) } }
    var allTags: [String] { Set(open.flatMap(\.tags)).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    func descendants(of id: UUID) -> [Item] { items.values.filter { $0.id != id && ancestors(of: $0.id).contains { $0.id == id } } }

    // MARK: modifiche
    @discardableResult
    func create(_ kind: ItemKind, name: String, in parent: UUID?, content: NoteContent? = nil, original: (Data, String)? = nil) throws -> Item {
        var i = Item(kind: kind, name: name, parent: parent)
        let p = package(i.id)
        do {
            if let original { i.original = try p.put(original.0, ext: original.1) }
            try p.create(i, content: content ?? (kind == .folder || kind == .file ? nil : NoteContent(layout: kind == .pdf ? .paged : .infinite)))
        } catch { try? FileManager.default.removeItem(at: p.url); throw error }
        items[i.id] = i
        return i
    }
    func update(_ id: UUID, _ change: (inout Item) -> Void) throws {
        guard var i = items[id] else { throw LibraryError.notFound }
        change(&i)
        guard i != items[id] else { return }
        try package(id).write(item: i)
        items[id] = i
    }
    func rename(_ id: UUID, _ name: String) throws {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { try update(id) { $0.name = n; $0.modified = .now } }
    }
    func move(_ id: UUID, to folder: UUID?) throws {
        if let f = folder {
            guard items[f]?.kind == .folder else { throw LibraryError.notFound }
            if f == id || ancestors(of: f).contains(where: { $0.id == id }) { throw LibraryError.intoItself }
        }
        try update(id) { $0.parent = folder }
    }
    @discardableResult func duplicate(_ id: UUID) throws -> Item {
        guard let source = items[id] else { throw LibraryError.notFound }
        return try copy(source, into: source.parent, name: source.name + String(localized: " copia"))
    }
    private func copy(_ s: Item, into parent: UUID?, name: String) throws -> Item {
        let kids = s.kind == .folder ? children(of: s.id) : []
        var n = s; n.id = UUID(); n.parent = parent; n.name = name; n.created = .now; n.modified = .now; n.opened = nil
        let p = package(n.id)
        do { try FileManager.default.copyItem(at: package(s.id).url, to: p.url); try p.write(item: n) }
        catch { try? FileManager.default.removeItem(at: p.url); throw error }
        items[n.id] = n
        for k in kids { _ = try copy(k, into: n.id, name: k.name) }
        return n
    }
    func trash(_ id: UUID) throws { try update(id) { $0.trashed = .now } }
    func restore(_ id: UUID) throws {
        try update(id) { i in
            i.trashed = nil
            // Fuori dalla sua cartella bloccata resta bloccato da solo.
            if let p = i.parent, items[p].map(isTrashed) ?? true { i.locked = isLocked(i); i.parent = nil }
        }
    }
    func deleteForever(_ id: UUID) throws {
        // I figli cestinati a parte hanno una loro scadenza: tornano in cima con ciò che contengono, e se erano bloccati lo restano.
        for i in descendants(of: id) where i.trashed != nil && isLocked(i) { try update(i.id) { $0.locked = true } }
        func gone(_ i: Item) -> Bool { i.id == id || i.trashed == nil && i.parent.flatMap { items[$0] }.map(gone) == true }
        for i in ([items[id]].compactMap({ $0 }) + descendants(of: id)).filter(gone) {
            try FileManager.default.removeItem(at: package(i.id).url); items[i.id] = nil
        }
    }
    func purge(now: Date = .now) throws {
        for i in trashed where now.timeIntervalSince(i.trashed!) > 30 * 86400 && items[i.id] != nil { try deleteForever(i.id) }
    }
}
