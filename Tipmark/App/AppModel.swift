import SwiftUI
import PDFKit

enum Place: Hashable { case all, recent, favorites, tag(String), folder(UUID), trash, search, review }
enum LibrarySheet: Identifiable, Hashable { case edit(UUID), move(UUID), newNote(UUID?), tools, font, settings; var id: Self { self } }

@MainActor @Observable final class AppModel {
    let library: Library
    let index: SearchIndex
    let timer = StudyTimer()
    let cloud: CloudSync
    let backup: Backup
    let lock: AppLock
    @ObservationIgnored var waiting: [(AppModel) -> Void] = []
    let links: LinkHub
    var query = ""
    /// Punto da raggiungere appena la nota si apre.
    @ObservationIgnored private var target: (item: UUID, query: String, rect: CGRect?)?
    @ObservationIgnored private var indexing: Task<Void, Never>?
    var place: Place? = .all { didSet { if place != oldValue { path = [] } } }
    /// Cartelle e nota aperte, una sopra l'altra. Quando una nota esce da qui si salva e si chiude.
    var path: [UUID] = [] { didSet { closeGone() } }
    var sheet: LibrarySheet?
    var error: String?
    private(set) var canvas: CanvasController? { didSet { Presentation.shared.follow(canvas) } }
    private(set) var document: DocEditor?
    private var closing: [UUID: Task<Void, Never>] = [:]
    /// Note chiuse che il disco non ha ancora accettato: riaprendole si ritrova il lavoro.
    @ObservationIgnored private var unsaved: [UUID: NoteSession] = [:]

    private static var only: AppModel?
    /// La stessa libreria per l'app e per Siri, che può svegliarla in sottofondo.
    static func shared() throws -> AppModel {
        if let only { return only }
        Exporter.clear()
        let m = try AppModel(); only = m; return m
    }

    init(root: URL = .applicationSupportDirectory.appending(path: "Libreria"), index i: SearchIndex? = nil) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        library = try Library(root: root)
        index = try i ?? SearchIndex.open()
        cloud = CloudSync(library: library)
        backup = Backup(library: library)
        lock = AppLock(library: library)
        links = LinkHub()
        try? library.purge()
        cloud.busy = { [weak self] id in self.map { $0.path.contains(id) || $0.closing[id] != nil || $0.unsaved[id]?.isDirty == true } ?? true }
        // Una nota bloccata o cestinata altrove deve sparire subito anche dal widget.
        cloud.changed = { [weak self] in self?.refreshIndex(); Task { await self?.refreshWidgets() } }
        backup.changed = { [weak self] in self?.refreshIndex(); Task { await self?.refreshWidgets() } }
        lock.changed = { [weak self] in self?.refreshIndex(); Task { await self?.refreshWidgets() } }
        lock.here = { [weak self] in guard let self else { return [] }; if case .folder(let f) = place { return [f] + path }; return path }
        lock.left = { [weak self] in
            guard let self else { return }
            switch sheet { case .edit(let id), .move(let id): if lock.isClosed(id) { sheet = nil }; default: break }
        }
        lock.leaveHere = { [weak self] in self?.sheet = nil; self?.path = []; self?.place = .all }
    }

    func attempt(_ f: () throws -> Void) { do { try f() } catch { self.error = error.localizedDescription } }

    func dailyBackups() async { await backup.daily() }
    /// Il backup si legge senza sblocco: con cartelle chiuse, prima si chiede.
    func allow(_ why: String, _ f: @escaping () async -> Void) { Task { if await lock.allows(library.items.values.filter(\.locked).map(\.id), why) { await f() } } }

    // MARK: note aperte
    func open(_ id: UUID) async throws {
        await closing[id]?.value
        guard canvas?.session.id != id, document?.session.id != id else { return }
        await cloud.settled(id)
        let left = unsaved.removeValue(forKey: id), s: NoteSession
        if let left, left.isDirty { s = left } else { s = try await NoteSession(library: library, id: id) }
        guard path.contains(id) else { return await finish(s) }
        try? library.update(id) { $0.opened = .now }
        if s.item.kind == .document {
            let e = DocEditor(session: s); document = e
            if let t = target, t.item == id { target = nil; if let b = e.blocks.first(where: { b in t.query.words.contains { b.plain.matches($0) } }) { e.go(to: b.id) } }
            else if e.blocks.count == 1, let b = e.blocks.first, b.text.isEmpty, !s.readOnly { e.go(to: b.id) }
            return
        }
        canvas = CanvasController(session: s)
        Task { [canvas] in await canvas?.recoverRecordings() }
        if let t = target, t.item == id { target = nil; canvas?.startFinding(t.query, near: t.rect) }
    }
    private func finish(_ s: NoteSession) async {
        if await s.close() { return }
        unsaved[s.id] = s; error = String(localized: "«\(lock.title(s.item))» non è ancora salvata. ") + (s.error ?? "")
    }
    private func closeGone() {
        if let e = document, !path.contains(e.session.id) {
            document = nil; let id = e.session.id
            closing[id] = Task { await finish(e.session); closing[id] = nil; refreshIndex() }
        }
        guard let c = canvas, !path.contains(c.session.id) else { return }
        canvas = nil; c.thinking?.work.cancel(); c.endEditing(); c.showTools(false); c.stopPlayback()
        let id = c.session.id
        closing[id] = Task { await c.finishRecording(); await finish(c.session); closing[id] = nil; refreshIndex() }
    }

    // MARK: ripasso
    private(set) var decks: [Deck] = []
    var dueCards: Int { decks.reduce(0) { $0 + $1.due.count } }
    func refreshDecks() async { decks = await Deck.all(in: library) }
    /// Salva una carta ripassata fuori dalla sua nota.
    func save(_ c: Flashcard, in id: UUID) async {
        await closing[id]?.value
        attempt { try Deck.save(c, in: library.package(id)) }
    }

    // MARK: ricerca
    func search(_ q: String) async throws -> [Hit] { try await index.search(q, titles: library.searchable) }
    func open(_ h: Hit, query q: String) {
        guard library.items[h.item] != nil else { return }
        target = h.source == .title ? nil : (h.item, q, h.rect)
        path.append(h.item)
    }
    /// Rilegge in sottofondo le note cambiate; una alla volta e senza doppioni.
    func refreshIndex() {
        let before = indexing; before?.cancel()
        Task { await refreshDecks() }
        indexing = Task(priority: .utility) { [index, library] in
            await before?.value
            guard !Task.isCancelled else { return }
            try? await index.refresh(library.indexable)
        }
    }

    // MARK: creare e importare
    /// Dove finiscono le cose nuove: la cartella che si sta guardando.
    var folder: UUID? {
        if let f = path.last(where: { library.items[$0]?.kind == .folder }) { return f }
        if case .folder(let f) = place { return f }
        return nil
    }
    func newNote(_ name: String = "", layout: NoteLayout = .infinite, paper: Paper = Paper(), in parent: UUID?) {
        attempt {
            let n = name.trimmingCharacters(in: .whitespaces)
            let i = try library.create(.note, name: n.isEmpty ? String(localized: "Nota del ") + Date.now.formatted(.dateTime.day().month(.wide)) : n, in: parent, content: NoteContent(layout: layout, paper: paper))
            path.append(i.id)
        }
    }
    func newDocument(in parent: UUID?) {
        attempt { path.append(try addDocument(in: parent).id) }
    }
    func addDocument(name: String = "", text: String = "", in parent: UUID? = nil) throws -> Item {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines), b = Markdown.parse(text, image: { _ in nil })
        return try library.create(.document, name: n.isEmpty ? String(localized: "Documento del ") + Date.now.formatted(.dateTime.day().month(.wide)) : n, in: parent, content: NoteContent(blocks: b.isEmpty ? [Block()] : b))
    }
    /// PDF che aspettano la password.
    var closed: [(data: Data, name: String, parent: UUID?)] = []
    /// Ciò che arriva da fuori con lo schermo bloccato aspetta lo sblocco.
    func receive(_ file: URL) {
        guard !lock.sealed else { waiting.append { $0.receive(file) }; return }
        Task { await importFiles([file], in: nil) }
    }
    func resume() { let w = waiting; waiting = []; for f in w { f(self) } }
    func guarded(_ ids: [UUID], _ why: String, _ f: @escaping () throws -> Void) { Task { if await lock.allows(ids, why) { attempt(f) } } }
    func unlockPDF(_ password: String) {
        guard let p = closed.first else { return }
        guard let d = PDFImport.unlock(p.data, password) else { error = String(localized: "La password di «\(p.name)» non è giusta."); return }
        closed.removeFirst(); attempt { try addPDF(d, p.name, p.parent) }
    }
    private func addPDF(_ d: Data, _ name: String, _ parent: UUID?) throws { _ = try library.create(.pdf, name: name, in: parent, content: try PDFImport.content(d), original: (d, "pdf")) }
    func newFolder(in parent: UUID?) { attempt { sheet = .edit(try library.create(.folder, name: String(localized: "Nuova cartella"), in: parent).id) } }
    func importFiles(_ urls: [URL], in parent: UUID?) async {
        for u in urls {
            let scoped = u.startAccessingSecurityScopedResource(); defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            do {
                let d = try await Task.detached { try Data(contentsOf: u, options: .mappedIfSafe) }.value
                let name = u.deletingPathExtension().lastPathComponent, ext = u.pathExtension.lowercased()
                if ext == "pdf" {
                    do { try addPDF(d, name, parent) } catch PDFImport.Problem.protected { closed.append((d, name, parent)) }
                }
                // Oltre 2 MB non è un testo da scrivere a mano: resta un file.
                else if ["md", "markdown", "txt"].contains(ext), d.count < 2_000_000, let t = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) {
                    let b = Markdown.parse(t.hasPrefix("\u{FEFF}") ? String(t.dropFirst()) : t, image: { _ in nil })
                    _ = try library.create(.document, name: name, in: parent, content: NoteContent(blocks: b.isEmpty ? [Block()] : b))
                }
                else { _ = try library.create(.file, name: name, in: parent, original: (d, ext.isEmpty ? "dat" : ext)) }
            } catch { self.error = String(localized: "«\(u.lastPathComponent)» non importato. ") + error.localizedDescription }
        }
        refreshIndex()
    }
}

enum PDFImport {
    enum Problem: LocalizedError { case unreadable, protected
        var errorDescription: String? { self == .protected ? String(localized: "Il PDF è protetto da password.") : String(localized: "Il PDF non si legge.") } }
    /// Copia senza password, uguale nelle pagine. Nil se la password è sbagliata.
    static func unlock(_ d: Data, _ password: String) -> Data? {
        guard let doc = PDFDocument(data: d), doc.unlock(withPassword: password) else { return nil }
        let out = PDFDocument()
        for i in 0..<doc.pageCount { if let p = doc.page(at: i) { out.insert(p, at: i) } }
        return out.dataRepresentation()
    }
    /// Una pagina della nota per ogni pagina del PDF, con le stesse misure.
    static func content(_ d: Data) throws -> NoteContent {
        guard let doc = PDFDocument(data: d) else { throw Problem.unreadable }
        if doc.isLocked { throw Problem.protected }
        guard doc.pageCount > 0 else { throw Problem.unreadable }
        var c = NoteContent(layout: .paged, paper: Paper())
        c.pages = (0..<doc.pageCount).map { i in
            let p = doc.page(at: i)!, b = p.bounds(for: .cropBox).size
            return Page(size: p.rotation % 180 == 0 ? b : CGSize(width: b.height, height: b.width), pdfPage: i)
        }
        return c
    }
}
