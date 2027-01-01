import Foundation
import CryptoKit

enum PackageError: LocalizedError, Equatable {
    case newerFormat, missing(BlobID), corrupt(BlobID), noVersion
    var errorDescription: String? {
        switch self {
        case .newerFormat: String(localized: "Questa nota viene da una versione più recente di Tipmark. Puoi leggerla ma non modificarla.")
        case .missing: String(localized: "Una parte della nota non è ancora su questo telefono. Se usi iCloud, attendi lo scaricamento.")
        case .corrupt: String(localized: "Una parte della nota è rovinata. Prova a recuperarla da Versioni.")
        case .noVersion: String(localized: "Questa versione non esiste più.")
        }
    }
}

extension JSONEncoder {
    static var tipmark: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = .sortedKeys; return e }
}

/// Un elemento su disco. I blob sono immutabili e chiamati con il loro SHA-256; solo `meta.json` e
/// `content.json` cambiano, sempre con sostituzione atomica dopo rilettura.
struct Package: Sendable {
    let url: URL
    var writer: @Sendable (Data, URL) throws -> Void = Package.diskWrite

    init(url: URL) { self.url = url }
    private var metaURL: URL { url.appending(path: "meta.json") }
    var contentURL: URL { url.appending(path: "content.json") }
    private var blobsURL: URL { url.appending(path: "blobs") }
    private var versionsURL: URL { url.appending(path: "versions") }

    // MARK: lettura
    func item() throws -> Item { try JSONDecoder().decode(Item.self, from: Data(contentsOf: metaURL)) }
    func content() throws -> NoteContent { try JSONDecoder().decode(NoteContent.self, from: Data(contentsOf: contentURL)) }
    var hasContent: Bool { FileManager.default.fileExists(atPath: contentURL.path) }

    /// Inizia con uno SHA-256 e non contiene «/» né NUL. Si guardano i byte: «/» seguito da un accento per Swift è un altro carattere.
    static func isBlob(_ id: BlobID) -> Bool {
        let b = Array(id.utf8)
        return b.count >= 64 && b.prefix(64).allSatisfy { (48...57).contains($0) || (97...102).contains($0) } && !b.contains(47) && !b.contains(0)
    }
    func blobURL(_ id: BlobID) throws -> URL {
        guard Self.isBlob(id) else { throw PackageError.corrupt(id) }
        return blobsURL.appending(path: id)
    }
    func data(_ id: BlobID) throws -> Data {
        let u = try blobURL(id)
        guard FileManager.default.fileExists(atPath: u.path) else { throw PackageError.missing(id) }
        let d = try Data(contentsOf: u, options: .mappedIfSafe)
        guard id.hasPrefix(Self.hash(d)) else { throw PackageError.corrupt(id) }
        return d
    }

    // MARK: scrittura
    func create(_ item: Item, content: NoteContent?) throws {
        try FileManager.default.createDirectory(at: blobsURL, withIntermediateDirectories: true)
        // Il contenuto prima: un pacchetto senza meta.json non compare in libreria.
        if let content { try write(content: content) }
        try write(item: item)
    }
    func write(item: Item) throws { try checkWritable(); try replace(metaURL, with: item) }
    func write(content: NoteContent) throws { try checkWritable(); try replace(contentURL, with: content) }

    @discardableResult func put(_ data: Data, ext: String) throws -> BlobID {
        let id = Self.hash(data) + "." + ext, u = try blobURL(id), fm = FileManager.default
        if let size = try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize, size == data.count { return id }
        try fm.createDirectory(at: blobsURL, withIntermediateDirectories: true)
        try commit(data, to: u) { guard Self.hash($0) == Self.hash(data) else { throw PackageError.corrupt(id) } }
        return id
    }

    private struct Format: Decodable { var format: Int }
    private func checkWritable() throws {
        for (u, max) in [(metaURL, Item.currentFormat), (contentURL, NoteContent.currentFormat)] {
            if let d = try? Data(contentsOf: u), let f = try? JSONDecoder().decode(Format.self, from: d), f.format > max { throw PackageError.newerFormat }
        }
    }
    private func replace<T: Codable>(_ target: URL, with value: T) throws {
        try commit(try JSONEncoder.tipmark.encode(value), to: target) { _ = try JSONDecoder().decode(T.self, from: $0) }
    }
    private func commit(_ data: Data, to target: URL, verify: (Data) throws -> Void) throws {
        let fm = FileManager.default, tmp = target.deletingLastPathComponent().appending(path: ".tmp-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        try writer(data, tmp)
        try verify(Data(contentsOf: tmp))
        if fm.fileExists(atPath: target.path) { _ = try fm.replaceItemAt(target, withItemAt: tmp) } else { try fm.moveItem(at: tmp, to: target) }
    }
    static let diskWrite: @Sendable (Data, URL) throws -> Void = { data, url in
        try data.write(to: url)
        let h = try FileHandle(forWritingTo: url); defer { try? h.close() }
        try h.synchronize()
    }
    static func hash(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    // MARK: versioni
    private func versionURL(_ d: Date) -> URL { versionsURL.appending(path: "\(Int64((d.timeIntervalSince1970 * 1000).rounded())).json") }
    private func versionFiles() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: versionsURL.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: versionsURL, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
    }
    func versions() throws -> [Date] {
        try versionFiles().compactMap { Double($0.deletingPathExtension().lastPathComponent) }.map { Date(timeIntervalSince1970: $0 / 1000) }.sorted(by: >)
    }
    func version(_ d: Date) throws -> NoteContent {
        guard let data = try? Data(contentsOf: versionURL(d)) else { throw PackageError.noVersion }
        return try JSONDecoder().decode(NoteContent.self, from: data)
    }
    func snapshot(now: Date = .now) throws {
        try checkWritable()
        var c = try content(); c.viewport = nil
        if let last = try versions().first, var old = try? version(last) { old.viewport = nil; if old == c { return } }
        try FileManager.default.createDirectory(at: versionsURL, withIntermediateDirectories: true)
        try replace(versionURL(now), with: c)
        let all = try versions(), keep = VersionPolicy.keep(all, now: now)
        for d in all where !keep.contains(d) { try? FileManager.default.removeItem(at: versionURL(d)) }
    }
    /// Ripristinare aggiunge: prima fotografa lo stato attuale, poi la versione scelta diventa la più recente.
    func restore(_ d: Date, now: Date = .now) throws {
        try checkWritable()
        let old = try version(d)
        try snapshot(now: now.addingTimeInterval(-0.001))
        try write(content: old)
        try snapshot(now: now)
    }

    // MARK: copie
    private var bare: Set<BlobID> { get throws { Set([try item().original].compactMap { $0 }).union(hasContent ? try content().blobs : []) } }
    /// Si legge tutto e non manca nessun allegato.
    var isWhole: Bool {
        guard (try? signature()) != nil, let need = try? bare, let have = try? blobNames(), let i = try? item() else { return false }
        return need.isSubset(of: have) && (hasContent || i.kind == .folder || i.kind == .file)
    }
    /// Ciò che rende diverse due copie: non quando sono state aperte né dove si stava guardando.
    func signature() throws -> (item: String, content: String) {
        try checkWritable()
        var i = try item(); i.opened = nil
        guard hasContent else { return (Self.hash(try JSONEncoder.tipmark.encode(i)), i.original ?? "") }
        var c = try content(); c.viewport = nil
        return (Self.hash(try JSONEncoder.tipmark.encode(i)), Self.hash(try JSONEncoder.tipmark.encode(c)) + (i.original ?? ""))
    }
    /// Prende tutto da un'altra copia: prima gli allegati, i manifesti per ultimi, così a metà strada non manca mai niente.
    /// Con `exact` toglie anche ciò che l'altra copia non ha più.
    func receive(_ s: Package, as item: Item? = nil, exact: Bool = false) throws {
        let fm = FileManager.default, i = try item ?? s.item(), c = s.hasContent ? try s.content() : nil, names = try s.blobNames(), dates = try s.versions()
        if c == nil, i.kind != .folder, i.kind != .file { throw PackageError.missing("content.json") }
        if let gone = try s.bare.first(where: { !names.contains($0) }) { throw PackageError.missing(gone) }
        try checkWritable()
        try fm.createDirectory(at: blobsURL, withIntermediateDirectories: true)
        func size(_ u: URL) -> Int? { (try? fm.attributesOfItem(atPath: u.path))?[.size] as? Int }
        for b in names where try size(blobURL(b)) != size(s.blobURL(b)) { try put(s.data(b), ext: (b as NSString).pathExtension) }
        if !dates.isEmpty { try fm.createDirectory(at: versionsURL, withIntermediateDirectories: true) }
        for d in dates where !fm.fileExists(atPath: versionURL(d).path) { try replace(versionURL(d), with: s.version(d)) }
        if let c { try write(content: c) }
        try write(item: i)
        guard exact else { return }
        for b in try blobNames() where !names.contains(b) { try fm.removeItem(at: blobURL(b)) }
        for d in try versions() where !dates.contains(d) { try fm.removeItem(at: versionURL(d)) }
    }

    // MARK: pulizia
    func blobNames() throws -> [BlobID] {
        guard FileManager.default.fileExists(atPath: blobsURL.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: blobsURL.path).filter(Self.isBlob)
    }
    /// Se un manifesto non si legge non si cancella niente.
    func collectGarbage(now: Date = .now) throws {
        var used = try content().blobs
        if let o = try item().original { used.insert(o) }
        for f in try versionFiles() { used.formUnion(try JSONDecoder().decode(NoteContent.self, from: Data(contentsOf: f)).blobs) }
        for b in try blobNames() where !used.contains(b) {
            let u = try blobURL(b), made = try u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? now
            if now.timeIntervalSince(made) > 86400 { try FileManager.default.removeItem(at: u) }
        }
    }
}
