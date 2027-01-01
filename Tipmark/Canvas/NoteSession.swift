import Foundation
import PencilKit
import Observation

/// Una nota aperta: stato, annulla e salvataggio. La scrittura non aspetta mai il disco.
@MainActor @Observable final class NoteSession {
    let library: Library
    let id: UUID
    @ObservationIgnored let package: Package
    @ObservationIgnored let assets: Assets
    private(set) var state: NoteState
    private(set) var readOnly = false
    /// Livelli con un disegno mancante o rovinato: si vedono vuoti, non si toccano e il riferimento resta.
    private(set) var broken: [UUID: String] = [:]
    var error: String?
    private(set) var canUndo = false
    private(set) var canRedo = false
    @ObservationIgnored let undo = UndoManager()
    @ObservationIgnored var viewport: Viewport? { didSet { if viewport != oldValue { touch(edit: false) } } }
    /// Avvisa la tela quando lo stato cambia da fuori della penna.
    @ObservationIgnored var onChange: (() -> Void)?
    /// Chiede alla tela i tratti finiti che non le ha ancora passato.
    @ObservationIgnored var catchUp: (() -> Void)?

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var savedGeneration = 0
    @ObservationIgnored private var blobs: [Int: BlobID] = [:]
    @ObservationIgnored private var running: Task<Void, Error>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var lastEdit = ContinuousClock.now
    @ObservationIgnored private var lastVersion = Date()
    /// Spostarsi nella nota si salva ma non la rende "modificata".
    @ObservationIgnored private var edited = false
    @ObservationIgnored private var touched = false
    /// Una nota chiusa può essere già riaperta altrove: da qui non si scrive più.
    @ObservationIgnored private(set) var closed = false
    @ObservationIgnored private var arriving: [UUID: Task<Void, Never>] = [:]

    var item: Item { library.items[id] ?? Item(kind: .note, name: "") }
    var content: NoteContent { state.content }
    var isDirty: Bool { generation != savedGeneration }

    init(library: Library, id: UUID, package custom: Package? = nil) async throws {
        self.library = library; self.id = id
        let p = custom ?? library.package(id)
        package = p; assets = Assets(package: p)
        let loaded = try await Task.detached(priority: .userInitiated) { try Self.load(p) }.value
        state = loaded.state; broken = loaded.broken; viewport = loaded.state.content.viewport
        readOnly = loaded.state.content.format > NoteContent.currentFormat || (library.items[id]?.format ?? 0) > Item.currentFormat
        for l in state.content.layers { if let b = l.drawing, broken[l.id] == nil, let r = state.revision[l.id] { blobs[r] = b } }
        undo.groupsByEvent = false; undo.levelsOfUndo = 200
        if !readOnly { Task.detached(priority: .utility) { try? p.snapshot() } }
    }

    nonisolated static func load(_ p: Package, version: Date? = nil) throws -> (state: NoteState, broken: [UUID: String]) {
        let c = try version.map(p.version) ?? p.content()
        var d: [UUID: PKDrawing] = [:], bad: [UUID: String] = [:]
        for l in c.layers { if let b = l.drawing { do { d[l.id] = try PKDrawing(data: p.data(b)) } catch { bad[l.id] = error.localizedDescription } } }
        return (NoteState(content: c, drawings: d), bad)
    }

    func canDraw(on layer: UUID) -> Bool { !readOnly && broken[layer] == nil && state.isEditable(layer) }

    // MARK: modifiche
    /// Cambiamento fatto dalla penna. `first` è falso per gli aggiornamenti dello stesso gesto.
    func ink(_ layer: UUID, _ d: PKDrawing, first: Bool = true) {
        guard !closed, canDraw(on: layer) else { onChange?(); return }
        if first { register(state, String(localized: "Tratto")) }
        let before = state[layer]
        state[layer] = d
        state.refreshInkNodes(layer, before: before)
        touch()
    }
    /// Con `merging` le modifiche ravvicinate allo stesso oggetto sono un solo passo di annulla, come quando si scrive.
    @ObservationIgnored private var burst: (key: UUID, at: ContinuousClock.Instant)?
    @discardableResult
    func edit<T>(_ name: String, merging key: UUID? = nil, _ change: (inout NoteState) -> T) -> T? {
        guard !closed else { return nil }
        guard !readOnly else { error = PackageError.newerFormat.localizedDescription; return nil }
        catchUp?()
        let old = state
        var new = state
        let r = change(&new)
        for l in broken.keys where new.revision[l] != old.revision[l] { error = String(localized: "Questo livello non si può modificare finché il suo contenuto manca."); return nil }
        guard new.content != old.content || new.revision != old.revision else { return r }
        state = new
        if let key, let b = burst, b.key == key, b.at + .seconds(1) > .now {} else { register(old, name) }
        burst = key.map { ($0, .now) }; touch(); onChange?()
        return r
    }
    /// Cambia livello di lavoro o visibilità senza riempire l'annulla.
    func quiet(_ change: (inout NoteContent) -> Void) {
        guard !readOnly, !closed else { return }
        catchUp?(); change(&state.content); touch(); onChange?()
    }
    /// Come `quiet`, quando serve toccare anche i tratti.
    func quiet(all change: (inout NoteState) -> Void) {
        guard !readOnly, !closed else { return }
        catchUp?(); change(&state); touch(); onChange?()
    }
    private func register(_ old: NoteState, _ name: String) {
        burst = nil
        undo.beginUndoGrouping()
        undo.registerUndo(withTarget: self) { s in
            MainActor.assumeIsolated { s.register(s.state, name); s.state = old; s.touch(); s.onChange?(); Task { s.refreshUndo() } }
        }
        undo.setActionName(name); undo.endUndoGrouping()
        refreshUndo()
    }
    private func refreshUndo() { canUndo = undo.canUndo; canRedo = undo.canRedo }
    func undoLast() { catchUp?(); if undo.canUndo { undo.undo() }; refreshUndo() }
    func redoLast() { catchUp?(); if undo.canRedo { undo.redo() }; refreshUndo() }

    func put(_ data: Data, ext: String) async throws -> BlobID {
        let p = package
        return try await Task.detached(priority: .userInitiated) { try p.put(data, ext: ext) }.value
    }

    // MARK: salvataggio
    static let quietDelay = Duration.milliseconds(600), maxDelay = Duration.milliseconds(1500)
    private func touch(edit: Bool = true) {
        guard !readOnly, !closed else { return }
        if edit { edited = true }
        generation += 1; lastEdit = .now
        guard timer == nil else { return }
        let start = ContinuousClock.now
        timer = Task { [weak self] in
            while let s = self, !Task.isCancelled {
                let due = min(s.lastEdit + Self.quietDelay, start + Self.maxDelay)
                if due <= .now { break }
                try? await Task.sleep(until: due, clock: .continuous)
            }
            guard let s = self else { return }
            s.timer = nil
            do { try await s.flush() } catch {
                // Il lavoro resta in memoria: si riprova da soli finché il disco non torna disponibile.
                try? await Task.sleep(for: .seconds(5)); if s.isDirty, s.timer == nil { s.touch(edit: false) }
            }
        }
    }
    func flush() async throws {
        while let r = running { _ = await r.result }
        guard isDirty, !readOnly else { return }
        let t = Task { try await save() }
        running = t
        defer { running = nil }
        do { try await t.value; if error?.hasPrefix(Self.saveFailed) == true { error = nil } }
        catch { self.error = Self.saveFailed + error.localizedDescription; throw error }
    }
    static let saveFailed = String(localized: "Salvataggio non riuscito, le modifiche restano qui e riprovo. ")
    private func save() async throws {
        let s = state, g = generation, p = package, known = blobs, view = viewport, missing = Set(broken.keys)
        let version = Date().timeIntervalSince(lastVersion) > 300
        let new = try await Task.detached(priority: .userInitiated) { () -> [Int: BlobID] in
            var made: [Int: BlobID] = [:], c = s.content
            for i in c.layers.indices where !missing.contains(c.layers[i].id) {
                guard let r = s.revision[c.layers[i].id] else { continue }
                let d = s[c.layers[i].id]
                if let b = known[r] { c.layers[i].drawing = b }
                else if d.bounds.isNull || d.bounds.isEmpty && d.strokes.isEmpty { c.layers[i].drawing = nil }
                else { let b = try p.put(d.dataRepresentation(), ext: "drawing"); made[r] = b; c.layers[i].drawing = b }
            }
            c.viewport = view
            try p.write(content: c)
            if version { try? p.snapshot() }
            return made
        }.value
        blobs.merge(new) { a, _ in a }
        savedGeneration = g
        if version { lastVersion = .now }
        // Al massimo una volta al minuto: ogni cambio di data ridisegna la libreria.
        if edited, !touched || -(library.items[id]?.modified.timeIntervalSinceNow ?? 0) > 60 { touched = true; try? library.update(id) { $0.modified = .now } }
    }
    /// Foto e file che stanno entrando: la nota li aspetta prima di chiudersi.
    func hold(_ work: @escaping @MainActor () async -> Void) {
        let k = UUID()
        arriving[k] = Task { await work(); arriving[k] = nil }
    }
    /// Cambia le pagine. Con un livello mancante no: al suo arrivo i tratti finirebbero sulla pagina sbagliata.
    func arrange(_ name: String, _ change: (inout [Page]) -> Void) {
        guard broken.isEmpty else { error = String(localized: "Le pagine non si possono cambiare finché manca il contenuto di un livello."); return }
        edit(name) { s in var n = s.content.pages; change(&n); PageLayout.arrange(&s, pages: n) }
    }
    /// Falso se il disco non accetta il lavoro: la nota resta aperta in memoria e continua a provare.
    @discardableResult func close() async -> Bool {
        while let t = arriving.values.first { await t.value }
        catchUp?(); closed = true; timer?.cancel(); timer = nil
        do { try await flush() } catch where library.items[id] != nil { closed = false; touch(edit: false); return false } catch { return true }
        guard !readOnly else { return true }
        if touched { try? library.update(id) { $0.modified = .now } }
        let p = package
        await Task.detached(priority: .utility) { try? p.snapshot(); try? p.collectGarbage() }.value
        return true
    }
    /// Riporta la nota a una versione precedente; lo stato attuale resta nell'elenco.
    func restore(_ date: Date) async throws {
        catchUp?(); try await flush()
        let p = package
        let l = try await Task.detached { try p.restore(date); return try Self.load(p) }.value
        broken = l.broken; state = l.state; blobs = [:]
        for y in state.content.layers { if let b = y.drawing, let r = state.revision[y.id] { blobs[r] = b } }
        undo.removeAllActions(); refreshUndo(); touch(); onChange?()
    }
}

extension NoteSession {
    var pdf: CGPDFDocument? { NoteSnapshot.pdf(content, item, package) }
    var snapshot: NoteSnapshot { NoteSnapshot(state: state, assets: assets, pdf: pdf) }
}
extension NoteSnapshot {
    static func pdf(_ c: NoteContent, _ i: Item, _ p: Package) -> CGPDFDocument? {
        guard c.pages.contains(where: { $0.pdfPage != nil }), let o = i.original, let u = try? p.blobURL(o) else { return nil }
        return CGPDFDocument(u as CFURL)
    }
    init(package p: Package, item: Item) throws { let s = try NoteSession.load(p).state; self.init(state: s, assets: Assets(package: p), pdf: Self.pdf(s.content, item, p)) }
}
