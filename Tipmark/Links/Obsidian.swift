import Foundation

/// Markdown e immagini in una cartella. Un file è "nostro" solo se porta la nota e la firma del testo che abbiamo scritto noi.
enum Obsidian {
    static let attachments = "Allegati Tipmark"
    private static func sign(_ body: String) -> String { String(Package.hash(Data(body.utf8)).prefix(16)) }
    /// Chi ha aggiunto anche solo una riga, o una proprietà, ha un file suo.
    private static func isOwn(_ u: URL, _ id: UUID) -> Bool {
        guard let t = try? String(contentsOf: u, encoding: .utf8), let end = t.range(of: "\n---\n") else { return false }
        return t[..<end.lowerBound] == "---\ntipmark: \(id.uuidString) \(sign(String(t[end.upperBound...])))"
    }
    /// Nome del file scritto. `last` è quello della volta scorsa.
    static func write(_ d: LinkDraft, in dir: URL, last: String?) async throws -> String {
        let fm = FileManager.default, folder = dir.appending(path: attachments)
        var names: [BlobID: String] = [:]
        for b in Set(d.blocks.compactMap(\.blob)).sorted() {
            let f = try await LinkNet.fit(d.image(b)), name = "\(d.id.uuidString)-\(Package.hash(f.data).prefix(16)).\(f.ext)", u = folder.appending(path: name)
            names[b] = name
            if !fm.fileExists(atPath: u.path) { try fm.createDirectory(at: folder, withIntermediateDirectories: true); try f.data.write(to: u, options: .atomic) }
        }
        let body = Markdown.write(d.blocks) { attachments.replacingOccurrences(of: " ", with: "%20") + "/" + (names[$0] ?? $0) }
        let text = Data("---\ntipmark: \(d.id.uuidString) \(sign(body))\n---\n\(body)".utf8)
        if let last, isOwn(dir.appending(path: last), d.id) {
            let u = dir.appending(path: last), before = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
            try text.write(to: u, options: .atomic)
            // Le immagini della versione appena sostituita non servono più.
            for f in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where f.hasPrefix(d.id.uuidString) && before.contains(f) && !names.values.contains(f) { try? fm.removeItem(at: folder.appending(path: f)) }
            return last
        }
        var taken: Set<String> = []
        while true {
            let name = FileName.safe(d.name, ext: "md", avoiding: taken), u = dir.appending(path: name)
            if isOwn(u, d.id) { try text.write(to: u, options: .atomic); return name }
            // Non sovrascrive nemmeno un file comparso in questo momento.
            do { try text.write(to: u, options: .withoutOverwriting); return name } catch CocoaError.fileWriteFileExists { taken.insert(name) }
        }
    }
}
