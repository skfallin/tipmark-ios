import Foundation

enum FileName {
    /// Nome valido per File, Obsidian e backup, mai uguale a uno già usato (senza contare maiuscole).
    static func safe(_ name: String, ext: String = "", avoiding used: Set<String> = []) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|#^[]").union(.controlCharacters).union(.newlines)
        var b = name.precomposedStringWithCanonicalMapping.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        while b.hasPrefix(".") { b.removeFirst() }
        while b.utf8.count > 180 { b.removeLast() }
        if b.trimmingCharacters(in: ["-", " "]).isEmpty { b = String(localized: "Senza titolo") }
        let low = Set(used.map { $0.lowercased() }), dot = ext.isEmpty ? "" : ".\(ext)"
        var out = b + dot, n = 2
        while low.contains(out.lowercased()) { out = "\(b) \(n)\(dot)"; n += 1 }
        return out
    }
}
