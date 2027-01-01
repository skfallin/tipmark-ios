import Foundation

/// Un blocco del documento di testo. `text` contiene Markdown in linea (**, *, `, link).
struct Block: Codable, Identifiable, Equatable, Sendable {
    enum Kind: Codable, Equatable, Sendable {
        case heading(Int), paragraph, bullet, numbered, task(done: Bool), quote, code, equation, rule
        case table([[String]])
        case image(BlobID?)
    }
    var id = UUID()
    var kind = Kind.paragraph
    var text = ""
    var indent = 0

    var blob: BlobID? { if case .image(let b) = kind { b } else { nil } }
}
