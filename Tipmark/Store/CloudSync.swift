import Foundation
import Observation

/// Tiene allineate la libreria del telefono e la sua copia in iCloud. Si scrive sempre e solo nella libreria locale:
/// una sincronizzazione andata male non può toccare l'originale.
actor CloudMirror {
    struct Report: Equatable { var sent = 0, received = 0, removed = 0, conflicts = 0, arriving = 0, skipped = 0; var failure: String? }

    private let local: URL, cloud: URL, state: URL
    private let writer: @Sendable (Data, URL) throws -> Void
    /// Impronta di ogni elemento all'ultimo allineamento: dice chi dei due è cambiato.
    private var base: [String: String]
    private var cache: [String: (stamp: String, item: String, content: String)] = [:]
    private var report = Report()
    private let fm = FileManager.default

    init(local: URL, cloud: URL, state: URL, writer: @escaping @Sendable (Data, URL) throws -> Void) {
        self.local = local; self.cloud = cloud; self.state = state; self.writer = writer
        base = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: state))) ?? [:]
    }

    private var graves: URL { cloud.appending(path: "eliminati") }

    func run(busy: @Sendable (UUID) async -> Bool, changed: @Sendable (UUID) async -> Void) async throws -> Report {
        report = Report()
        try fm.createDirectory(at: graves, withIntermediateDirectories: true)
        let here = try names(local).present, there = try names(cloud), dead = try names(graves, ext: nil)
        let buried = Set((dead.present + dead.absent).compactMap(UUID.init(uuidString:)))
        // iCloud rinomina ("… 2.tipmark") quando due telefoni creano lo stesso pacchetto: è una copia in più, si tiene.
        for n in there.present where UUID(uuidString: n) == nil {
            let u = cloud.appending(path: n + ".tipmark")
            guard ready(u) else { report.arriving += 1; continue }
            if let id = keep(Package(url: u)) { try? remove(u); await changed(id) }
        }
        // Le note rimaste dentro una cartella bloccata eliminata altrove devono restare bloccate.
        let before = buried.isEmpty ? [:] : Dictionary(here.compactMap { try? Package(url: local.appending(path: $0 + ".tipmark")).item() }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func above(_ id: UUID) -> [UUID] {
            var out = [id]
            while let p = before[out.last!]?.parent, before[p] != nil, !out.contains(p) { out.append(p) }
            return out
        }
        var held: Set<UUID> = []
        for id in before.keys where await busy(id) { held.formUnion(above(id)) }
        let ids = Set((here + there.present + there.absent + base.keys).compactMap(UUID.init(uuidString:)))
        for id in ids.sorted(by: { $0.uuidString < $1.uuidString }) {
            try Task.checkCancellation()
            // Una cartella con dentro una nota aperta aspetta che si chiuda.
            var b = held.contains(id)
            if !b { b = await busy(id) }
            do { for i in try step(id, busy: b, absent: there.absent.contains(id.uuidString), buried: buried.contains(id)) { await changed(i) } }
            catch PackageError.newerFormat { report.skipped += 1 }
            catch is DecodingError { report.skipped += 1 }
            catch PackageError.missing { if b { continue }; report.arriving += 1 }
            catch { report.failure = error.localizedDescription }
        }
        for id in before.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            let p = Package(url: local.appending(path: id.uuidString + ".tipmark"))
            guard var i = try? p.item(), !i.locked, let up = i.parent, before[up] != nil, !fm.fileExists(atPath: local.appending(path: up.uuidString + ".tipmark").path),
                  above(up).contains(where: { before[$0]?.locked == true }) else { continue }
            i.locked = true
            do { try p.write(item: i); await changed(id); _ = try step(id, busy: false, absent: false, buried: false) } catch { report.failure = error.localizedDescription }
        }
        do { try font() } catch { report.failure = error.localizedDescription }
        try fm.createDirectory(at: state.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder.tipmark.encode(base).write(to: state, options: .atomic)
        return report
    }

    /// Restituisce gli elementi cambiati sul telefono.
    private func step(_ id: UUID, busy: Bool, absent: Bool, buried: Bool) throws -> [UUID] {
        let key = id.uuidString, l = Package(url: local.appending(path: key + ".tipmark")), grave = graves.appending(path: key)
        var c = Package(url: cloud.appending(path: key + ".tipmark")); c.writer = writer
        let here = fm.fileExists(atPath: l.url.path), there = fm.fileExists(atPath: c.url.path), known = base[key]
        let mine = here ? try signature(l) : nil
        if buried {
            guard here else { base[key] = nil; if there { try remove(c.url) }; return [] }
            if mine?.all == known {
                if busy { return [] }
                try fm.removeItem(at: l.url); if there { try remove(c.url) }
                base[key] = nil; report.removed += 1
                return [id]
            }
            try remove(grave) // Eliminato altrove, ma qui c'è lavoro nuovo: vince il lavoro.
        }
        func send() throws { try coordinate(c.url, writing: true) { _ in try c.receive(l, exact: true) }; base[key] = try signature(c).all; report.sent += 1 }
        func bury() throws { try coordinate(grave, writing: true) { try Data().write(to: $0) }; if there { try remove(c.url) }; base[key] = nil; report.removed += 1 }
        func take() throws -> [UUID] {
            if busy { return [] }
            var i = try c.item(); i.opened = try? l.item().opened
            do { try coordinate(c.url) { try l.receive(Package(url: $0), as: i) } }
            catch { if !here { try? fm.removeItem(at: l.url) }; throw error }
            base[key] = try signature(l).all; report.received += 1
            return [id]
        }
        guard there else {
            if absent { try? fm.startDownloadingUbiquitousItem(at: c.url); report.arriving += 1 }
            else if here { try send() }
            else if known != nil { try bury() }
            return []
        }
        guard ready(c.url) else { report.arriving += 1; return [] }
        var extra: [UUID] = []
        for v in NSFileVersion.unresolvedConflictVersionsOfItem(at: c.url) ?? [] { if let i = keep(Package(url: v.url)) { v.isResolved = true; extra.append(i) } }
        let theirs = try signature(c)
        guard let mine else {
            if known == theirs.all { try bury(); return extra }
            return try extra + take()
        }
        if mine.all == theirs.all { base[key] = mine.all; return extra }
        if mine.all == known { return try extra + take() }
        if theirs.all != known, mine.content != theirs.content {
            guard !busy, let i = keep(c) else { return extra }
            extra.append(i)
        }
        // Se differiscono solo nome, cartella o etichette non serve una seconda copia: vale il telefono che arriva dopo.
        try send()
        return extra
    }

    /// Mette sul telefono una seconda copia, con un nome che lo dice.
    private func keep(_ p: Package) -> UUID? {
        do {
            _ = try p.signature()
            var i = try p.item()
            i.id = UUID(); i.name += String(localized: " (copia in conflitto)"); i.opened = nil
            let n = Package(url: local.appending(path: i.id.uuidString + ".tipmark"))
            do { try coordinate(p.url) { try n.receive(Package(url: $0), as: i) } } catch { try? fm.removeItem(at: n.url); throw error }
            report.conflicts += 1
            return i.id
        } catch { report.failure = error.localizedDescription; return nil }
    }

    private func font() throws {
        let l = PersonalFont.url(local), c = PersonalFont.url(cloud), key = "font"
        func hash(_ u: URL) throws -> String? { fm.fileExists(atPath: u.path) ? Package.hash(try Data(contentsOf: u)) : nil }
        func copy(_ a: URL, _ b: URL) throws { let d = try Data(contentsOf: a); try coordinate(b, writing: true) { try d.write(to: $0, options: .atomic) }; base[key] = Package.hash(d) }
        guard ready(c) else { report.arriving += 1; return }
        let mine = try hash(l), theirs = try hash(c), known = base[key]
        guard mine != theirs else { return base[key] = mine }
        guard mine != nil else { return try copy(c, l) }
        if theirs == nil || theirs == known { return try copy(l, c) }
        if mine != known {
            // Cambiato da entrambi: resta quello del telefono, l'altro si conserva accanto.
            try fm.copyItem(at: c, to: local.appending(path: "calligrafia-\(Int(Date.now.timeIntervalSince1970)).json"))
            return try copy(l, c)
        }
        try copy(c, l)
    }

    // MARK: file
    /// Nomi senza estensione; `absent` sono i segnaposto di iCloud non ancora scaricati (".nome.tipmark.icloud").
    private func names(_ dir: URL, ext: String? = "tipmark") throws -> (present: [String], absent: [String]) {
        var here: [String] = [], away: [String] = []
        for var n in try fm.contentsOfDirectory(atPath: dir.path) {
            let hidden = n.hasPrefix(".") && n.hasSuffix(".icloud")
            if hidden { n = String(n.dropFirst().dropLast(7)) }
            if let ext { guard n.hasSuffix("." + ext) else { continue }; n = String(n.dropLast(ext.count + 1)) }
            if hidden { away.append(n) } else { here.append(n) }
        }
        return (here, away)
    }
    private func ready(_ u: URL) -> Bool {
        var u = u; u.removeAllCachedResourceValues()
        guard let s = try? u.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus, s != .current else { return true }
        try? fm.startDownloadingUbiquitousItem(at: u)
        return false
    }
    private func signature(_ p: Package) throws -> (all: String, content: String) {
        let stamp = ["meta.json", "content.json"].map { n in
            let a = try? fm.attributesOfItem(atPath: p.url.appending(path: n).path)
            return "\((a?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0)/\(a?[.size] ?? 0)/\(a?[.systemFileNumber] ?? 0)"
        }.joined(separator: "|")
        if let k = cache[p.url.path], k.stamp == stamp { return (k.item + k.content, k.content) }
        let s = try p.signature()
        cache[p.url.path] = (stamp, s.item, s.content)
        return (s.item + s.content, s.content)
    }
    private func remove(_ u: URL) throws { try coordinate(u, writing: true, deleting: true) { try fm.removeItem(at: $0) } }
    private func coordinate(_ u: URL, writing: Bool = false, deleting: Bool = false, _ f: (URL) throws -> Void) throws {
        var outer: NSError?, inner: Error?
        let c = NSFileCoordinator()
        if writing { c.coordinate(writingItemAt: u, options: deleting ? .forDeleting : [], error: &outer) { do { try f($0) } catch { inner = error } } }
        else { c.coordinate(readingItemAt: u, options: [], error: &outer) { do { try f($0) } catch { inner = error } } }
        if let e = inner ?? outer { throw e }
    }
}

/// L'interruttore di iCloud e il suo stato.
@MainActor @Observable final class CloudSync {
    private(set) var active: Bool
    private(set) var working = false
    private(set) var last: Date?
    private(set) var report = CloudMirror.Report()
    private(set) var failure: String?
    /// Note aperte: si possono inviare, non sostituire.
    @ObservationIgnored var busy: @MainActor (UUID) -> Bool = { _ in false }
    @ObservationIgnored var changed: @MainActor () -> Void = {}
    @ObservationIgnored private var mirror: CloudMirror?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var query: NSMetadataQuery?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    private let library: Library, state: URL, defaults: UserDefaults
    private let container: @Sendable () -> URL?
    private let writer: @Sendable (Data, URL) throws -> Void

    init(library: Library, state: URL = .applicationSupportDirectory.appending(path: "iCloud/stato.json"), defaults: UserDefaults = .standard,
         container: @escaping @Sendable () -> URL? = CloudSync.documents, writer: @escaping @Sendable (Data, URL) throws -> Void = Package.diskWrite) {
        self.library = library; self.state = state; self.defaults = defaults; self.container = container; self.writer = writer
        active = defaults.bool(forKey: "icloud")
    }

    nonisolated static let documents: @Sendable () -> URL? = { FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appending(path: "Documents") }

    /// Prima copia tutto, poi si accende: se qualcosa non va resta spento e la libreria è com'era.
    func enable() async {
        guard !active, !working else { return }
        await pass()
        guard failure == nil else { return }
        active = true; defaults.set(true, forKey: "icloud"); listen()
    }
    /// Le note restano sul telefono e la copia in iCloud resta dov'è.
    func disable() {
        active = false; defaults.set(false, forKey: "icloud")
        waiting?.cancel(); query?.stop(); query = nil; mirror = nil
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        try? FileManager.default.removeItem(at: state)
    }
    func now() async { if active { await pass(); listen() } }
    /// Tra poco: raccoglie i cambiamenti ravvicinati.
    func soon() {
        guard active else { return }
        waiting?.cancel()
        waiting = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            if working { soon() } else { Task { await now() } }
        }
    }

    /// La nota che si sta copiando adesso: chi la apre aspetta, o leggerebbe la versione vecchia.
    @ObservationIgnored private var copying: UUID?
    private func claim(_ id: UUID) -> Bool { let b = busy(id); copying = b ? nil : id; return b }
    func settled(_ id: UUID) async { while copying == id { try? await Task.sleep(for: .milliseconds(20)) } }
    private func pass() async {
        guard !working else { return }
        working = true; defer { working = false; copying = nil }
        do {
            if mirror == nil {
                let find = container
                guard let cloud = await Task.detached(operation: { find() }).value else { throw Problem.signedOut }
                mirror = CloudMirror(local: library.root, cloud: cloud, state: state, writer: writer)
            }
            guard let mirror else { return }
            let r = try await mirror.run(busy: { [weak self] id in await self?.claim(id) ?? true }, changed: { [weak self] id in await self?.library.refresh(id) })
            report = r; failure = r.failure; last = .now
            if r.received + r.removed + r.conflicts > 0 { changed() }
        } catch { failure = error.localizedDescription }
    }
    private func listen() {
        guard query == nil, active else { return }
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
        q.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
        observers = [.NSMetadataQueryDidUpdate, .NSMetadataQueryDidFinishGathering].map { n in
            NotificationCenter.default.addObserver(forName: n, object: q, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.soon() } }
        }
        q.start(); query = q
    }

    enum Problem: LocalizedError { case signedOut
        var errorDescription: String? { String(localized: "iCloud non è disponibile. Controlla in Impostazioni di aver effettuato l'accesso e che iCloud Drive sia attivo per Tipmark.") } }
}
