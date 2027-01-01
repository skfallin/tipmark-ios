import Foundation

@MainActor struct Todoist {
    let token: String
    var net = AINet.session
    /// Titolo di una riga (Todoist ne accetta 500 caratteri), il resto nella descrizione.
    static func split(_ t: String) -> (String, String) {
        let t = t.trimmingCharacters(in: .whitespacesAndNewlines), i = t.firstIndex(of: "\n") ?? t.endIndex
        let first = t[..<i], rest = t[i...].trimmingCharacters(in: .whitespacesAndNewlines)
        return (String(first.prefix(500)), [String(first.dropFirst(500)), rest].filter { !$0.isEmpty }.joined(separator: "\n"))
    }
    /// Crea l'attività in Posta in arrivo e ne restituisce l'indirizzo.
    func add(_ text: String) async throws -> URL {
        let (title, more) = Self.split(text)
        var body = ["content": title]; if !more.isEmpty { body["description"] = more }
        let j = try await LinkNet.json(try AINet.post(URL(string: "https://api.todoist.com/api/v1/tasks")!, body), token: token, net)
        guard let id = j["id"] as? String, let u = URL(string: "https://app.todoist.com/app/task/" + id) else { throw LinkError.badAnswer }
        return u
    }
    func check() async throws { _ = try await LinkNet.json(URLRequest(url: URL(string: "https://api.todoist.com/api/v1/projects?limit=1")!), token: token, net) }
}
