import Foundation

/// Va solo da Tipmark a Notion. Di una pagina già inviata tocca soltanto i blocchi che ha creato.
@MainActor struct Notion {
    let token: String
    var net = AINet.session
    private static let home = "https://api.notion.com/v1/"

    private func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let u = URL(string: Self.home + path) else { throw LinkError.rejected }
        var r = URLRequest(url: u)
        if let body { r = try AINet.post(u, body) }
        r.httpMethod = method
        return try await send(r)
    }
    private func send(_ r: URLRequest) async throws -> [String: Any] {
        var r = r; r.setValue("2026-12-01", forHTTPHeaderField: "Notion-Version")
        return try await LinkNet.json(r, token: token, net)
    }

    /// Le pagine che la chiave può vedere, per scegliere dove mettere le note.
    func pages(_ query: String) async throws -> [(id: String, title: String)] {
        let j = try await call("POST", "search", ["query": query, "page_size": 50, "filter": ["property": "object", "value": "page"]])
        return (j["results"] as? [[String: Any]] ?? []).compactMap { p in
            guard let id = p["id"] as? String, p["in_trash"] as? Bool != true else { return nil }
            let t = (p["properties"] as? [String: Any] ?? [:]).values.lazy.compactMap { ($0 as? [String: Any])?["title"] as? [[String: Any]] }.first ?? []
            let name = t.compactMap { $0["plain_text"] as? String }.joined()
            return (id, name.isEmpty ? "Senza titolo" : name)
        }
    }

    /// `save` riceve il collegamento a ogni passo: se l'invio si ferma a metà, il prossimo riprende senza doppioni.
    func send(_ d: LinkDraft, to link: NotionLink?, under parent: String, save: (NotionLink) throws -> Void) async throws {
        var old: [String] = [], after: String?
        if let link {
            do { let p = try await call("GET", "pages/" + link.page); if p["in_trash"] as? Bool == true { throw LinkError.gone } } catch LinkError.notFound { throw LinkError.gone }
            let mine = Set(link.blocks)
            for b in try await children(link.page) where mine.contains(b.id) { after = b.id; if !b.extended { old.append(b.id) } }
        }
        var out: [[String: Any]] = []
        for b in d.blocks {
            if case .image(let blob) = b.kind { if let blob { out.append(try await upload(d.image(blob))) } } else { out += Self.blocks(b) }
        }
        var now: NotionLink
        if let link { now = NotionLink(page: link.page, blocks: old) } else {
            let p = try await call("POST", "pages", ["parent": ["page_id": parent], "properties": ["title": ["title": Self.pieces(d.name).prefix(1).map { ["text": ["content": $0]] }]]])
            guard let id = p["id"] as? String else { throw LinkError.badAnswer }
            now = NotionLink(page: id, blocks: []); try save(now)
        }
        // Prima si aggiunge il nuovo, poi si toglie il vecchio: un errore non lascia mai la pagina vuota.
        for part in Self.batches(out) {
            var body: [String: Any] = ["children": part]
            if let after { body["position"] = ["type": "after_block", "after_block": ["id": after]] }
            let ids = (try await call("PATCH", "blocks/\(now.page)/children", body)["results"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            guard ids.count >= part.count else { throw LinkError.badAnswer }
            // Con una posizione, alcune versioni restituiscono anche i blocchi seguenti: i nostri sono i primi.
            let new = Array(ids.prefix(part.count))
            after = new.last; now.blocks += new; try save(now)
        }
        for id in old {
            do { _ = try await call("DELETE", "blocks/" + id) } catch LinkError.notFound {}
            now.blocks.removeAll { $0 == id }; try save(now)
        }
    }
    /// `extended`: qualcuno ci ha scritto dentro. Le tabelle hanno sempre le loro righe.
    private func children(_ page: String) async throws -> [(id: String, extended: Bool)] {
        var out: [(String, Bool)] = [], cursor: String?
        repeat {
            let j = try await call("GET", "blocks/\(page)/children?page_size=100" + (cursor.map { "&start_cursor=" + $0 } ?? ""))
            for b in j["results"] as? [[String: Any]] ?? [] { if let id = b["id"] as? String { out.append((id, b["has_children"] as? Bool == true && b["type"] as? String != "table")) } }
            cursor = j["has_more"] as? Bool == true ? j["next_cursor"] as? String : nil
        } while cursor != nil
        return out
    }
    private func upload(_ d: Data) async throws -> [String: Any] {
        let f = try await LinkNet.fit(d)
        guard let id = try await call("POST", "file_uploads", [:])["id"] as? String, let u = URL(string: Self.home + "file_uploads/\(id)/send") else { throw LinkError.badAnswer }
        let edge = "tipmark-" + UUID().uuidString
        var r = URLRequest(url: u); r.httpMethod = "POST"; r.setValue("multipart/form-data; boundary=" + edge, forHTTPHeaderField: "Content-Type")
        r.httpBody = Data("--\(edge)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"nota.\(f.ext)\"\r\nContent-Type: \(f.mime)\r\n\r\n".utf8) + f.data + Data("\r\n--\(edge)--\r\n".utf8)
        _ = try await send(r)
        return ["object": "block", "type": "image", "image": ["type": "file_upload", "file_upload": ["id": id]]]
    }

    // MARK: blocchi
    /// Pezzi di al massimo 2000 unità, il limite di Notion, senza spezzare un carattere.
    static func pieces(_ t: String) -> [String] {
        var out: [String] = [], now = "", n = 0
        for c in t { let k = c.utf16.count; if n + k > 2000 { out.append(now); now = ""; n = 0 }; now.append(c); n += k }
        return now.isEmpty ? out : out + [now]
    }
    private static func rich(_ runs: [Inline.Run]) -> [[String: Any]] {
        runs.flatMap { r in
            pieces(r.text).map { p in
                var text: [String: Any] = ["content": p]
                if let l = r.link, l.count <= 2000, l.hasPrefix("https://") || l.hasPrefix("http://") { text["link"] = ["url": l] }
                return ["type": "text", "text": text, "annotations": ["bold": r.style.contains(.bold), "italic": r.style.contains(.italic), "code": r.style.contains(.code), "strikethrough": r.style.contains(.strike)]]
            }
        }
    }
    /// shortcut: i rientri degli elenchi si appiattiscono; servono blocchi annidati se qualcuno li vuole.
    static func blocks(_ b: Block) -> [[String: Any]] {
        func make(_ type: String, _ r: [[String: Any]], _ extra: [String: Any] = [:]) -> [[String: Any]] {
            stride(from: 0, to: max(1, r.count), by: 100).map { i in ["object": "block", "type": type, type: extra.merging(["rich_text": Array(r[i..<min(i + 100, r.count)])]) { $1 }] }
        }
        let raw = [Inline.Run(text: b.text, style: [], link: nil, source: nil)]
        switch b.kind {
        case .heading(let n): return make("heading_\(min(3, max(1, n)))", rich(Inline.runs(b.text)))
        case .paragraph: return make("paragraph", rich(Inline.runs(b.text)))
        case .bullet: return make("bulleted_list_item", rich(Inline.runs(b.text)))
        case .numbered: return make("numbered_list_item", rich(Inline.runs(b.text)))
        case .task(let done): return make("to_do", rich(Inline.runs(b.text)), ["checked": done])
        case .quote: return make("quote", rich(Inline.runs(b.text)))
        case .equation where !b.text.isEmpty && b.text.utf16.count <= 1000: return [["object": "block", "type": "equation", "equation": ["expression": b.text]]]
        case .code, .equation: return make("code", rich(raw), ["language": "plain text"])
        case .rule: return [["object": "block", "type": "divider", "divider": [String: Any]()]]
        case .image: return []
        case .table(let rows):
            let w = rows.map(\.count).max() ?? 0; guard w > 0 else { return [] }
            return stride(from: 0, to: rows.count, by: 100).map { i in
                let part = rows[i..<min(i + 100, rows.count)].map { r in ["object": "block", "type": "table_row", "table_row": ["cells": (0..<w).map { $0 < r.count ? rich(Inline.runs(r[$0])) : [] }]] as [String: Any] }
                return ["object": "block", "type": "table", "table": ["table_width": w, "has_column_header": i == 0, "has_row_header": false, "children": part]]
            }
        }
    }
    /// Notion accetta 100 blocchi per volta, 1000 contando le righe delle tabelle, e 500 KB.
    static func batches(_ all: [[String: Any]]) -> [[[String: Any]]] {
        var out: [[[String: Any]]] = [], now: [[String: Any]] = [], bytes = 0, count = 0
        for b in all {
            let size = (try? JSONSerialization.data(withJSONObject: b).count) ?? 0, n = 1 + (((b["table"] as? [String: Any])?["children"] as? [Any])?.count ?? 0)
            if !now.isEmpty, now.count == 100 || bytes + size > 400_000 || count + n > 900 { out.append(now); now = []; bytes = 0; count = 0 }
            now.append(b); bytes += size; count += n
        }
        return now.isEmpty ? out : out + [now]
    }
}
