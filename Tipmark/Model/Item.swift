import Foundation

enum ItemKind: String, Codable, CaseIterable { case folder, note, pdf, document, file }

/// Metadati di un elemento della libreria. Il genitore è un riferimento: spostare non tocca i contenuti.
struct Item: Codable, Identifiable, Hashable, Sendable {
    static let currentFormat = 1
    var format = Item.currentFormat
    var id = UUID()
    var kind: ItemKind
    var name: String
    var parent: UUID?
    var color: String?
    var icon: String?
    var tags: [String] = []
    var favorite = false
    var locked = false
    var created = Date()
    var modified = Date()
    var opened: Date?
    var trashed: Date?
    /// File originale per `pdf` e `file`.
    var original: BlobID?
    var notion: NotionLink?
}

struct NotionLink: Codable, Hashable, Sendable { var page: String; var blocks: [String] }

typealias BlobID = String
