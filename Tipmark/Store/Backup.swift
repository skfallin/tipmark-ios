import Foundation
import Observation
import CryptoKit

/// Un backup è una cartella con la data nel nome: "Ripristino" serve a Tipmark, "Leggibili" si apre con qualsiasi app.
struct BackupJob: Sendable {
    struct Saved: Identifiable, Hashable, Sendable {
        let url: URL, date: Date
        var id: URL { url }
        var packages: URL { url.appending(path: "Ripristino") }
    }
    struct Report: Equatable, Sendable { var items = 0, damaged = 0 }
    struct Restored: Equatable, Sendable { var added = 0, copies = 0, same = 0, failed = 0 }
    private struct Readable: Codable { var content: String, path: String }

    let library: URL, folder: URL
    var copy: @Sendable (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }
    static let days = 7
    private var fm: FileManager { .default }

    private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "'Tipmark 'yyyy-MM-dd HH.mm.ss"; return f
    }()

    static func date(_ name: String) -> Date? { stamp.date(from: name).flatMap { stamp.string(from: $0) == name ? $0 : nil } }

    /// Dal più recente. Conta solo ciò che ha fatto Tipmark: il resto della cartella non si tocca.
    static func list(_ folder: URL) -> [Saved] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).compactMap { u in
            guard let d = date(u.lastPathComponent) else { return nil }
            let s = Saved(url: u, date: d)
            return FileManager.default.fileExists(atPath: s.packages.path) ? s : nil
        }.sorted { $0.date > $1.date }
    }

    // MARK: copia
    /// Prepara tutto da parte e lo mette al suo posto solo alla fine: se si interrompe, i backup di prima restano com'erano.
    func run(now: Date = .now) async throws -> Report {
        let work = URL.cachesDirectory.appending(path: "Backup-\(UUID().uuidString)"), draft = Saved(url: work, date: now)
        defer { try? fm.removeItem(at: work) }
        try fm.createDirectory(at: draft.packages, withIntermediateDirectories: true)
        let (items, bad) = try Library.scan(library)
        var r = Report(items: items.count, damaged: bad.count)
        for u in bad { try copy(u, draft.packages.appending(path: u.lastPathComponent)) }
        for id in items.keys {
            try Task.checkCancellation()
            let name = "\(id.uuidString).tipmark", from = Package(url: library.appending(path: name)), to = Package(url: draft.packages.appending(path: name))
            guard fm.fileExists(atPath: from.url.path) else { r.items -= 1; continue } // Eliminata nel frattempo.
            for attempt in 0..<3 {
                try? fm.removeItem(at: to.url)
                try copy(from.url, to.url)
                if to.isWhole { break }
                if !from.isWhole { r.damaged += 1; break }
                if attempt == 2 { throw PackageError.corrupt(name) } // Cambiava mentre copiavo.
            }
        }
        let font = PersonalFont.url(library)
        if fm.fileExists(atPath: font.path) { try copy(font, PersonalFont.url(draft.packages)) }
        try await readable(items, in: draft)

        let end = folder.appending(path: Self.stamp.string(from: now)), half = folder.appending(path: ".tipmark-\(UUID().uuidString)")
        do {
            try coordinate(folder) {
                try fm.moveItem(at: work, to: half)
                try fm.moveItem(at: half, to: end)
            }
        } catch { try? fm.removeItem(at: half); throw error }
        prune()
        return r
    }

    /// PDF per le note, Word per i documenti, i file come sono. Ciò che non è cambiato si riprende dal backup di prima.
    private func readable(_ items: [UUID: Item], in s: Saved) async throws {
        let root = s.url.appending(path: "Leggibili"), last = Self.list(folder).first
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let old = last.flatMap { try? JSONDecoder().decode([UUID: Readable].self, from: Data(contentsOf: $0.packages.appending(path: "indice.json"))) } ?? [:]
        var index: [UUID: Readable] = [:], used: [String: Set<String>] = [:]
        func chain(_ i: Item) -> [Item] {
            var out: [Item] = [], seen: Set<UUID> = [i.id], next = i.parent
            while let p = next, let f = items[p], seen.insert(p).inserted { out.insert(f, at: 0); next = f.parent }
            return out
        }
        for f in items.values where f.kind == .folder { used[chain(f).map { FileName.safe($0.name) }.joined(separator: "/").lowercased(), default: []].insert(FileName.safe(f.name)) }
        for i in items.values.sorted(by: { ($0.created, $0.id.uuidString) < ($1.created, $1.id.uuidString) }) where i.kind != .folder {
            try Task.checkCancellation()
            let up = chain(i), p = Package(url: s.packages.appending(path: "\(i.id.uuidString).tipmark"))
            guard i.trashed == nil, up.allSatisfy({ $0.trashed == nil }), let sign = try? p.signature().content else { continue }
            let ext = i.exportExtension
            let dir = up.map { FileName.safe($0.name) }.joined(separator: "/"), base = i.name.lowercased().hasSuffix("." + ext.lowercased()) ? String(i.name.dropLast(ext.count + 1)) : i.name
            let name = FileName.safe(base, ext: ext, avoiding: used[dir.lowercased(), default: []]), path = dir.isEmpty ? name : dir + "/" + name
            let to = root.appending(path: path)
            do {
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let o = old[i.id], o.content == sign, let last, let from = Self.inside(folder, last.url.appending(path: "Leggibili"), o.path), (try? fm.copyItem(at: from, to: to)) != nil {}
            else {
                // Una nota che non si disegna resta comunque in "Ripristino".
                guard let d = try? await Exporter.whole(i, p) else { continue }
                try d.write(to: to)
            }
            } catch CocoaError.fileWriteOutOfSpace { throw CocoaError(.fileWriteOutOfSpace) } catch { continue }
            used[dir.lowercased(), default: []].insert(name); index[i.id] = Readable(content: sign, path: path)
        }
        try JSONEncoder.tipmark.encode(index).write(to: s.packages.appending(path: "indice.json"))
    }
    /// L'indice sta in una cartella che altri possono scrivere: un percorso che esce, anche con un rimando, non vale.
    private static func inside(_ base: URL, _ root: URL, _ path: String) -> URL? {
        let b = base.resolvingSymlinksInPath().path, r = root.resolvingSymlinksInPath().path, u = root.appending(path: path).resolvingSymlinksInPath()
        let kind = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.type] as? FileAttributeType
        return r.hasPrefix(b + "/") && u.path.hasPrefix(r + "/") && kind == .typeRegular ? u : nil
    }
    /// Quelli da togliere: resta l'ultimo backup di ciascuno degli ultimi sette giorni in cui ne esiste uno. `all` va dal più recente.
    static func extra<T>(_ all: [T], _ date: (T) -> Date) -> [T] {
        var seen: [Date] = []
        return all.filter { let day = Calendar.current.startOfDay(for: date($0)); if seen.contains(day) || seen.count == days { return true }; seen.append(day); return false }
    }
    private func prune() { for s in Self.extra(Self.list(folder), \.date) { try? coordinate(s.url, .forDeleting) { try fm.removeItem(at: s.url) } } }
    private func coordinate(_ u: URL, _ o: NSFileCoordinator.WritingOptions = [], _ f: () throws -> Void) throws {
        var outer: NSError?, inner: Error?
        NSFileCoordinator().coordinate(writingItemAt: u, options: o, error: &outer) { _ in do { try f() } catch { inner = error } }
        if let e = inner ?? outer { throw e }
    }

    // MARK: un solo file
    /// Tutta la libreria in uno ZIP, riletto prima di darlo per buono. Sta da solo in una cartella temporanea che si svuota all'avvio.
    static func pack(_ library: URL) async throws -> (zip: URL, damaged: Int) {
        let dir = Exporter.folder.appending(path: UUID().uuidString), fm = FileManager.default
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let r = try await BackupJob(library: library, folder: dir).run()
            guard let s = list(dir).first else { throw CocoaError(.fileWriteUnknown) }
            let zip = dir.appending(path: s.url.lastPathComponent + ".zip"); var outer: NSError?, inner: Error?
            NSFileCoordinator().coordinate(readingItemAt: s.url, options: .forUploading, error: &outer) { u in do { try fm.copyItem(at: u, to: zip) } catch { inner = error } }
            if let e = inner ?? outer { throw e }
            try fm.removeItem(at: s.url); try Zip.unpack(zip, into: nil)
            return (zip, r.damaged)
        } catch { try? fm.removeItem(at: dir); throw error }
    }
    static func unpack(_ zip: URL, into library: URL) throws -> Restored {
        let dir = Exporter.folder.appending(path: UUID().uuidString); defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Il contenuto si scrive due volte, qui e poi nella libreria, e al telefono deve restare mezzo GB.
        let free = try dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? 0
        try Zip.unpack(zip, into: dir, room: (Int(free) - 500_000_000) / 2)
        guard let s = list(dir).first else { throw ZipError.broken }
        return try BackupJob(library: library, folder: dir).restore(s.url)
    }

    // MARK: ripristino
    /// Rimette ciò che manca. Se una nota è cambiata dopo il backup, la versione del backup arriva accanto, come copia.
    func restore(_ from: URL) throws -> Restored {
        let s = Saved(url: from, date: Self.stamp.date(from: from.lastPathComponent) ?? .now), (items, bad) = try Library.scan(s.packages)
        var r = Restored(failed: bad.count)
        func add(_ p: Package, _ i: Item) -> Bool {
            let to = Package(url: library.appending(path: "\(i.id.uuidString).tipmark"))
            do { try to.receive(p, as: i); return true } catch { try? fm.removeItem(at: to.url); r.failed += 1; return false }
        }
        for var i in items.values {
            let p = Package(url: s.packages.appending(path: "\(i.id.uuidString).tipmark")), here = Package(url: library.appending(path: p.url.lastPathComponent))
            if i.trashed != nil { i.trashed = .now }
            guard fm.fileExists(atPath: here.url.path) else { if add(p, i) { r.added += 1 }; continue }
            guard let old = try? p.signature() else { r.failed += 1; continue }
            // Le cartelle non hanno contenuto: se ci sono, bastano.
            if i.kind == .folder || (try? here.signature().content) == old.content { r.same += 1; continue }
            // Il nome della copia dipende dal contenuto: ripristinare due volte non la raddoppia.
            i.id = SHA256.hash(data: Data((i.id.uuidString + old.content).utf8)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
            guard !fm.fileExists(atPath: library.appending(path: "\(i.id.uuidString).tipmark").path) else { r.same += 1; continue }
            i.name += String(localized: " (dal backup del \(s.date.formatted(.dateTime.day().month())))")
            if add(p, i) { r.copies += 1 }
        }
        let font = PersonalFont.url(s.packages), mine = PersonalFont.url(library)
        if (try? fm.attributesOfItem(atPath: font.path)[.type] as? FileAttributeType) == .typeRegular, !fm.fileExists(atPath: mine.path), let f = try? PersonalFont.load(s.packages) { try f.save(library) }
        return r
    }
}

@MainActor @Observable final class Backup {
    private(set) var place: String?
    private(set) var last: Date?
    private(set) var working = false
    private(set) var failure: String?
    private(set) var saved: [BackupJob.Saved] = []
    private(set) var damaged = 0
    @ObservationIgnored var changed: @MainActor () -> Void = {}
    private let library: Library, defaults: UserDefaults

    init(library: Library, defaults: UserDefaults = .standard) {
        self.library = library; self.defaults = defaults
        place = defaults.string(forKey: "backup.nome"); last = defaults.object(forKey: "backup.ultimo") as? Date
    }

    func choose(_ u: URL) {
        let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
        do {
            defaults.set(try u.bookmarkData(), forKey: "backup.cartella"); defaults.set(u.lastPathComponent, forKey: "backup.nome"); defaults.removeObject(forKey: "backup.ultimo")
            place = u.lastPathComponent; last = nil; failure = nil; saved = BackupJob.list(u)
        } catch { failure = error.localizedDescription }
    }
    /// I backup già fatti restano nella cartella.
    func stop() {
        for k in ["cartella", "nome", "ultimo"] { defaults.removeObject(forKey: "backup." + k) }
        place = nil; last = nil; failure = nil; saved = []; damaged = 0
    }
    func refresh() { _ = try? open { saved = BackupJob.list($0) } }

    private struct Lost: LocalizedError { var errorDescription: String? { String(localized: "Non riesco ad aprire la cartella del backup. Sceglila di nuovo.") } }
    private func open<T>(_ f: (URL) throws -> T) throws -> T {
        var stale = false
        guard let b = defaults.data(forKey: "backup.cartella"), let u = try? URL(resolvingBookmarkData: b, bookmarkDataIsStale: &stale) else { throw Lost() }
        let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: u.path) else { throw Lost() }
        // Il segnalibro si rinnova solo ad accesso aperto: prima iOS lo rifiuta. Se non riesce, ci riprova la volta dopo.
        if stale, let n = try? u.bookmarkData() { defaults.set(n, forKey: "backup.cartella") }
        return try f(u)
    }

    /// Una volta al giorno. Con la libreria vuota (telefono nuovo) non si fa: spingerebbe via i backup buoni.
    func daily() async {
        guard place != nil, !library.items.isEmpty, last.map({ !Calendar.current.isDateInToday($0) }) ?? true else { return }
        await now()
    }
    func now() async {
        _ = await use { u, root in
            let r = try await BackupJob(library: root, folder: u).run()
            await MainActor.run { self.damaged = r.damaged; self.last = .now; self.defaults.set(self.last, forKey: "backup.ultimo") }
        }
    }
    func restore(_ s: BackupJob.Saved) async -> BackupJob.Restored? {
        let r = await use { u, root in try BackupJob(library: root, folder: u).restore(s.url) }
        reload(); return r
    }
    func file() async -> URL? { await run { try await BackupJob.pack($0).zip } }
    func restore(file u: URL) async -> BackupJob.Restored? {
        let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
        let r = await run { try BackupJob.unpack(u, into: $0) }
        reload(); return r
    }
    private func reload() {
        do { try library.reload() } catch { failure = error.localizedDescription }
        changed()
    }
    private func use<T: Sendable>(_ work: @escaping @Sendable (URL, URL) async throws -> T) async -> T? {
        await run { root in
            let u = try await self.open { $0 }, ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
            return try await work(u, root)
        }
    }
    private func run<T: Sendable>(_ work: @escaping @Sendable (URL) async throws -> T) async -> T? {
        guard !working else { return nil }
        working = true; defer { working = false }
        do {
            let root = library.root, r = try await Task.detached(priority: .utility) { try await work(root) }.value
            failure = nil; refresh()
            return r
        } catch { failure = error.localizedDescription; return nil }
    }
}
