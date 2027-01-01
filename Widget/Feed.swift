import Foundation

/// Ciò che i widget possono vedere: lo scrive l'app, lo legge il widget. Mai elementi bloccati.
struct Feed: Codable, Equatable {
    struct Entry: Codable, Hashable, Identifiable { var id: UUID; var name: String; var symbol: String; var date: Date }
    var recent: [Entry] = [], favorite: [Entry] = []

    static let folder = (Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String).flatMap(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:))?.appending(path: "Widget")
    static func image(_ id: UUID) -> URL? { folder?.appending(path: id.uuidString + ".jpg") }
    static func read() -> Feed {
        guard let u = folder?.appending(path: "elenco.json"), let d = try? Data(contentsOf: u) else { return Feed() }
        return (try? JSONDecoder().decode(Feed.self, from: d)) ?? Feed()
    }
}

/// Indirizzi con cui widget e sistema aprono un punto dell'app.
enum DeepLink: Equatable {
    case open(UUID), new
    var url: URL { switch self { case .open(let i): URL(string: "tipmark://nota/\(i.uuidString)")!; case .new: URL(string: "tipmark://nuova")! } }
    init?(_ u: URL) {
        guard u.scheme == "tipmark" else { return nil }
        let p = u.pathComponents.filter { $0 != "/" }
        switch (u.host(), p.count) {
        case ("nuova", 0): self = .new
        case ("nota", 1): guard let i = UUID(uuidString: p[0]) else { return nil }; self = .open(i)
        default: return nil
        }
    }
}
