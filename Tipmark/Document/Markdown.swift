import Foundation

extension Block {
    var isList: Bool { switch kind { case .bullet, .numbered, .task: true; default: false } }
    /// Tutto quello che c'è da leggere nel blocco, celle comprese.
    var plain: String {
        if case .table(let r) = kind { return r.flatMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") }
        return kind == .code || kind == .equation ? text : Inline.plain(text)
    }
    /// Numero di ogni voce di elenco numerato; riparte dopo un'interruzione, per ogni rientro.
    static func numbers(_ blocks: [Block]) -> [Int?] {
        var n: [Int: Int] = [:]
        return blocks.map { b in
            guard b.isList else { n = [:]; return nil }
            n = n.filter { $0.key <= b.indent }
            guard b.kind == .numbered else { n[b.indent] = nil; return nil }
            n[b.indent, default: 0] += 1
            return n[b.indent]
        }
    }
}

/// Grassetto, corsivo, codice e link dentro una riga.
enum Inline {
    struct Style: OptionSet, Hashable { let rawValue: Int; static let bold = Style(rawValue: 1), italic = Style(rawValue: 2), code = Style(rawValue: 4), strike = Style(rawValue: 8) }
    struct Run { var text: String, style: Style, link: String?, source: Range<String.Index>? }
    static func runs(_ t: String) -> [Run] {
        guard let a = try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible, appliesSourcePositionAttributes: true)) else { return t.isEmpty ? [] : [Run(text: t, style: [], link: nil, source: t.startIndex..<t.endIndex)] }
        return a.runs.map { r in
            let i = r.inlinePresentationIntent ?? []; var s: Style = []
            if i.contains(.stronglyEmphasized) { s.insert(.bold) }; if i.contains(.emphasized) { s.insert(.italic) }
            if i.contains(.code) { s.insert(.code) }; if i.contains(.strikethrough) { s.insert(.strike) }
            return Run(text: String(a[r.range].characters), style: s, link: r.link?.absoluteString, source: r.markdownSourcePosition.flatMap { Range($0, in: t) })
        }
    }
    static func plain(_ t: String) -> String { runs(t).map(\.text).joined() }
    /// Testo qualunque, scritto in modo che resti com'è.
    static func escape(_ t: String) -> String { t.reduce(into: "") { if "\\`*_[]<>~&!".contains($1) { $0.append("\\") }; $0.append($1) } }
}

/// Da e verso Markdown. Quello che non si riconosce resta testo.
enum Markdown {
    // MARK: riconoscere le righe
    private static func heading(_ l: Substring) -> (Int, String)? {
        let n = l.prefix { $0 == "#" }.count
        guard (1...6).contains(n), l.dropFirst(n).first == " " else { return nil }
        return (min(n, 3), l.dropFirst(n).trimmingCharacters(in: .whitespaces))
    }
    private static func item(_ l: Substring) -> (Block.Kind, String)? {
        if let f = l.first, "-*+".contains(f), l.dropFirst().first == " " {
            let r = l.dropFirst(2)
            for (m, done) in [("[ ]", false), ("[x]", true), ("[X]", true)] where r.hasPrefix(m) && (r.count == 3 || r.dropFirst(3).first == " ") { return (.task(done: done), String(r.dropFirst(4))) }
            return (.bullet, String(r))
        }
        let n = l.prefix { $0.isASCII && $0.isNumber }
        guard (1...9).contains(n.count), let d = l.dropFirst(n.count).first, d == "." || d == ")", l.dropFirst(n.count + 1).first == " " else { return nil }
        return (.numbered, String(l.dropFirst(n.count + 2)))
    }
    private static func isRule(_ l: Substring) -> Bool { l.count >= 3 && Set(l).count == 1 && "-*_".contains(l.first!) }
    private static func isDivider(_ l: Substring) -> Bool { l.contains("|") && l.contains("-") && l.allSatisfy { "|-: ".contains($0) } }
    private static func isSpecial(_ line: Substring) -> Bool {
        let l = line.drop { $0 == " " || $0 == "\t" }
        return heading(l) != nil || item(l) != nil || isRule(l) || isDivider(l) || l.hasPrefix(">") || l.hasPrefix("```") || l.hasPrefix("$$") || (l.first == "\\" && isSpecial(l.dropFirst()))
    }
    /// Una riga che sembrerebbe altro si scrive con una barra davanti; rileggendo la barra si toglie.
    private static func guarded(_ t: String) -> [String] { t.split(separator: "\n", omittingEmptySubsequences: false).map { isSpecial($0) ? "\\" + $0 : String($0) } }
    private static func bare(_ l: Substring) -> String { l.first == "\\" && isSpecial(l.dropFirst()) ? String(l.dropFirst()) : String(l) }
    private static func cells(_ l: Substring) -> [String] {
        var out: [String] = [], now = "", s = l.trimmingCharacters(in: .whitespaces)[...]
        if s.first == "|" { s = s.dropFirst() }
        while let c = s.popFirst() {
            if c == "\\", s.first == "|" { now.append("|"); s = s.dropFirst() } else if c == "|" { out.append(now); now = "" } else { now.append(c) }
        }
        if !now.trimmingCharacters(in: .whitespaces).isEmpty { out.append(now) }
        return out.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "<br>", with: "\n") }
    }

    // MARK: leggere
    /// `image` traduce il percorso di un'immagine; se non la trova, la riga resta testo.
    static func parse(_ source: String, image: (String) -> BlobID? = { $0 }) -> [Block] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        var out: [Block] = [], i = 0, levels: [Int] = [], open = false
        while i < lines.count {
            let raw = lines[i], l = raw.drop { $0 == " " || $0 == "\t" }
            let pad = raw.prefix(raw.count - l.count).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            if l.isEmpty { open = false; i += 1; continue }
            if let (k, t) = item(l) {
                while let last = levels.last, last > pad { levels.removeLast() }
                if levels.last != pad { levels.append(pad) }
                out.append(Block(kind: k, text: t, indent: levels.count - 1)); open = true; i += 1; continue
            }
            if open, pad >= 2, let last = out.last, last.isList { out[out.count - 1].text += "\n" + bare(l); i += 1; continue }
            open = false; levels = []
            if l.hasPrefix("```") {
                let f = l.prefix { $0 == "`" }
                let end = lines[(i + 1)...].firstIndex { let t = $0.trimmingCharacters(in: .whitespaces); return t.count >= f.count && t.allSatisfy { $0 == "`" } } ?? lines.count
                out.append(Block(kind: .code, text: lines[(i + 1)..<end].joined(separator: "\n"))); i = end + 1; continue
            }
            if l.hasPrefix("$$") {
                let one = l.trimmingCharacters(in: .whitespaces)
                if one.count > 4, one.hasSuffix("$$") { out.append(Block(kind: .equation, text: String(one.dropFirst(2).dropLast(2)))); i += 1; continue }
                if one == "$$", let end = lines[(i + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "$$" }) {
                    out.append(Block(kind: .equation, text: lines[(i + 1)..<end].joined(separator: "\n"))); i = end + 1; continue
                }
            }
            if let (n, t) = heading(l) { out.append(Block(kind: .heading(n), text: t)); i += 1; continue }
            if isRule(l) { out.append(Block(kind: .rule)); i += 1; continue }
            if l.hasPrefix(">") {
                var t: [String] = []
                while i < lines.count, case let q = lines[i].drop(while: { $0 == " " }), q.first == ">" { t.append(String(q.dropFirst(q.dropFirst().first == " " ? 2 : 1))); i += 1 }
                out.append(Block(kind: .quote, text: t.joined(separator: "\n"))); continue
            }
            if l.contains("|"), i + 1 < lines.count, isDivider(lines[i + 1]) {
                var rows = [cells(l)]; i += 2
                while i < lines.count, lines[i].contains("|") { rows.append(cells(lines[i])); i += 1 }
                let w = max(1, rows.map(\.count).max() ?? 1)
                out.append(Block(kind: .table(rows.map { $0 + Array(repeating: "", count: w - $0.count) }))); continue
            }
            if let m = l.wholeMatch(of: /!\[(.*)\]\(([^()\s]+)\)\s*/), let b = image(String(m.2)) { out.append(Block(kind: .image(b), text: String(m.1))); i += 1; continue }
            // Paragrafo: fino a una riga vuota o a una riga che è altro.
            var t = [bare(raw)]; i += 1
            while i < lines.count, !lines[i].allSatisfy(\.isWhitespace), !isSpecial(lines[i]) || lines[i].first == "\\" { t.append(bare(lines[i])); i += 1 }
            out.append(Block(text: t.joined(separator: "\n")))
        }
        return out
    }

    // MARK: scrivere
    static func write(_ blocks: [Block], image: (BlobID) -> String = { $0 }) -> String {
        var out = "", before: Block?
        for (b, n) in zip(blocks, Block.numbers(blocks)) {
            let one = b.text.replacingOccurrences(of: "\n", with: " "), s: String
            func item(_ mark: String) -> String {
                let pad = String(repeating: " ", count: b.indent * 4), t = guarded(b.text)
                return pad + mark + " " + b.text.prefix { $0 != "\n" } + t.dropFirst().map { "\n" + pad + "  " + $0 }.joined()
            }
            switch b.kind {
            case .heading(let l): s = String(repeating: "#", count: l) + " " + one
            case .paragraph: s = guarded(b.text).joined(separator: "\n")
            case .bullet: s = item("-")
            case .numbered: s = item("\(n ?? 1).")
            case .task(let d): s = item(d ? "- [x]" : "- [ ]")
            case .quote: s = b.text.split(separator: "\n", omittingEmptySubsequences: false).map { "> " + $0 }.joined(separator: "\n")
            case .code:
                let longest = b.text.split { $0 != "`" }.map(\.count).max() ?? 0, f = String(repeating: "`", count: max(3, longest + 1))
                s = f + "\n" + b.text + "\n" + f
            case .equation: s = "$$\n" + b.text + "\n$$"
            case .rule: s = "---"
            case .table(let rows):
                guard let w = rows.map(\.count).max(), w > 0 else { continue }
                func row(_ c: [String]) -> String { "| " + (c + Array(repeating: "", count: w - c.count)).map { $0.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: "<br>") }.joined(separator: " | ") + " |" }
                s = ([row(rows[0]), "|" + String(repeating: " --- |", count: w)] + rows.dropFirst().map(row)).joined(separator: "\n")
            case .image(let i): s = i.map { "![\(one)](\(image($0)))" } ?? one
            }
            if s.isEmpty { continue }
            if let p = before { out += p.isList && b.isList ? "\n" : "\n\n" }
            out += s; before = b
        }
        return out + (out.isEmpty ? "" : "\n")
    }
}
