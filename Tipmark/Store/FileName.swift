import Foundation

enum FileName {
    /// Nome valido per File, Obsidian e backup, mai uguale a uno già usato (senza contare maiuscole).
    static func safe(_ name: String, ext: String = "", avoiding used: Set<String> = []) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|#^[]").union(.controlCharacters).union(.newlines)
        func clean(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces) }
        // Sui byte: un punto seguito da un accento per Swift è un altro carattere, ma il file resta nascosto.
        var b = String(clean(name).drop { $0.utf8.first == 46 || $0.isWhitespace }), e = clean(ext)
        while b.utf8.count > 180 { b.removeLast() }
        while e.utf8.count > 40 { e.removeLast() }
        if b.trimmingCharacters(in: ["-", " "]).isEmpty { b = String(localized: "Senza titolo") }
        let low = Set(used.map { $0.lowercased() }), dot = e.isEmpty ? "" : ".\(e)"
        var out = b + dot, n = 2
        while low.contains(out.lowercased()) { out = "\(b) \(n)\(dot)"; n += 1 }
        return out
    }
}
