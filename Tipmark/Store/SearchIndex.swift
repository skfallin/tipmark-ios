import Foundation
import SwiftData
import PencilKit

enum Source: String, Codable, Sendable { case title, ink, text, pdf, ocr, audio }
struct IndexRow: Equatable, Sendable { var source: Source; var text: String; var rect: CGRect? }
struct Hit: Identifiable, Hashable, Sendable { var id = UUID(); var item: UUID; var source: Source; var text: String; var rect: CGRect? }

@Model final class IndexEntry {
    #Index<IndexEntry>([\.item])
    var item: UUID
    var source: String
    var text: String
    var rect: String?
    init(_ i: UUID, _ r: IndexRow) { item = i; source = r.source.rawValue; text = r.text; rect = r.rect.map(NSCoder.string(for:)) }
}
@Model final class IndexStamp {
    @Attribute(.unique) var item: UUID
    var stamp: String
    init(_ i: UUID, _ s: String) { item = i; stamp = s }
}

/// Indice di ricerca: si può buttare e rifare, la verità sta nei pacchetti.
@ModelActor actor SearchIndex {
    static func open(_ url: URL = .applicationSupportDirectory.appending(path: "Ricerca/indice.store")) throws -> SearchIndex {
        var dir = url.deletingLastPathComponent()
        func make() throws -> ModelContainer {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var v = URLResourceValues(); v.isExcludedFromBackup = true; try? dir.setResourceValues(v)
            return try ModelContainer(for: IndexEntry.self, IndexStamp.self, configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        }
        do { return SearchIndex(modelContainer: try make()) }
        catch { try? FileManager.default.removeItem(at: dir); return SearchIndex(modelContainer: try make()) }
    }

    func replace(item: UUID, rows: [IndexRow], stamp: String = "") throws {
        try remove(item)
        for r in rows { modelContext.insert(IndexEntry(item, r)) }
        modelContext.insert(IndexStamp(item, stamp))
        try modelContext.save()
    }
    private func remove(_ item: UUID) throws {
        for e in try modelContext.fetch(FetchDescriptor<IndexEntry>(predicate: #Predicate { $0.item == item })) { modelContext.delete(e) }
        for s in try modelContext.fetch(FetchDescriptor<IndexStamp>(predicate: #Predicate { $0.item == item })) { modelContext.delete(s) }
        try modelContext.save()
    }

    /// Cerca solo tra gli elementi in `titles` (nome ed etichette): ciò che è bloccato o nel cestino non va passato.
    /// Ogni parola deve comparire da qualche parte nell'elemento.
    func search(_ q: String, titles: [UUID: String]) throws -> [Hit] {
        let words = q.words
        guard !words.isEmpty else { return [] }
        var found = Set(titles.keys), hits: [Hit] = []
        for w in words {
            let named = titles.filter { $0.value.matches(w) }
            let rows = try modelContext.fetch(FetchDescriptor<IndexEntry>(predicate: #Predicate { $0.text.localizedStandardContains(w) })).filter { titles[$0.item] != nil }
            found.formIntersection(Set(named.keys).union(rows.map(\.item)))
            hits += named.map { Hit(item: $0.key, source: .title, text: $0.value) }
            hits += rows.map { Hit(item: $0.item, source: Source(rawValue: $0.source) ?? .text, text: Self.extract($0.text, around: w), rect: $0.rect.map(NSCoder.cgRect(for:))) }
        }
        var seen = Set<[String]>(), count: [UUID: Int] = [:]
        return hits.filter { h in
            guard found.contains(h.item), seen.insert([h.item.uuidString, h.source.rawValue, h.text, "\(h.rect ?? .null)"]).inserted else { return false }
            count[h.item, default: 0] += 1
            return count[h.item]! <= 6
        }
    }
    static func extract(_ t: String, around w: String) -> String {
        guard let r = t.range(of: w, options: [.caseInsensitive, .diacriticInsensitive]) else { return String(t.prefix(120)) }
        let a = t.index(r.lowerBound, offsetBy: -40, limitedBy: t.startIndex) ?? t.startIndex, b = t.index(r.upperBound, offsetBy: 80, limitedBy: t.endIndex) ?? t.endIndex
        return (a > t.startIndex ? "…" : "") + t[a..<b].replacingOccurrences(of: "\n", with: " ") + (b < t.endIndex ? "…" : "")
    }

    // MARK: aggiornamento
    private static let version = "1.\(PKStrokeRecognizer.recognitionVersion)"
    /// Rilegge solo ciò che è cambiato e toglie ciò che non c'è più.
    func refresh(_ list: [(Item, Package)]) async throws {
        var old = Dictionary(try modelContext.fetch(FetchDescriptor<IndexStamp>()).map { ($0.item, $0.stamp) }, uniquingKeysWith: { a, _ in a })
        for (i, p) in list {
            let stamp = "\(Self.version) \(i.modified.timeIntervalSinceReferenceDate)"
            if old.removeValue(forKey: i.id) == stamp { continue }
            guard !Task.isCancelled else { return }
            // Una nota che non si legge si riprova al prossimo giro.
            guard let s = try? NoteSnapshot(package: p, item: i) else { continue }
            let rows = await NoteText(s, original: i.original).rows()
            if Task.isCancelled { return }
            try replace(item: i.id, rows: rows, stamp: stamp)
        }
        for k in old.keys { try remove(k) }
    }
    func clear() throws { try modelContext.delete(model: IndexEntry.self); try modelContext.delete(model: IndexStamp.self); try modelContext.save() }
}

extension Library {
    /// Elementi con contenuto da indicizzare.
    var indexable: [(Item, Package)] { items.values.filter { $0.kind != .folder && $0.kind != .file }.sorted { $0.modified > $1.modified }.map { ($0, package($0.id)) } }
    /// Ciò che la ricerca può mostrare: niente cestino e niente bloccati.
    var searchable: [UUID: String] { Dictionary(uniqueKeysWithValues: open.map { i in (i.id, ([i.name] + i.tags.map { "#" + $0 }).joined(separator: " ")) }) }
}
