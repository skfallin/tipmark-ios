import Foundation

/// OpenAI e chi parla la sua stessa lingua: altri servizi, o un modello su un computer di casa.
struct OpenAIEngine: AIEngine {
    static let home = "https://api.openai.com/v1"
    let isExternal = true
    let key: String, model: String, base: URL
    var net = AINet.session
    var name: String { isHome ? "OpenAI" : base.host() ?? "" }
    private var isHome: Bool { base.absoluteString == Self.home }

    init(key: String, model: String, address: String, net: URLSession = AINet.session) throws {
        guard let u = Self.url(address) else { throw AIError.unavailable }
        self.key = key.trimmingCharacters(in: .whitespacesAndNewlines); self.model = model; base = u; self.net = net
    }

    /// HTTPS ovunque; HTTP semplice, che chiunque in rete può leggere, solo verso casa.
    static func url(_ s: String) -> URL? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines); while t.hasSuffix("/") { t.removeLast() }
        guard let u = URL(string: t), let h = u.host()?.lowercased(), !h.isEmpty, u.user() == nil, u.query() == nil, u.fragment() == nil else { return nil }
        switch u.scheme?.lowercased() { case "https": return u; case "http": return isLocal(h) ? u : nil; default: return nil }
    }
    private static func isLocal(_ h: String) -> Bool {
        if h == "localhost" || h.hasSuffix(".local") { return true }
        if h.contains(":") {
            var a = in6_addr(); guard inet_pton(AF_INET6, h, &a) == 1 else { return false }
            let b = withUnsafeBytes(of: a) { Array($0) }
            return b == [UInt8](repeating: 0, count: 15) + [1] || b[0] & 0xFE == 0xFC || (b[0] == 0xFE && b[1] & 0xC0 == 0x80)
        }
        let p = h.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard p.count == 4, let a = p[0], let b = p[1], p[2] != nil, p[3] != nil else { return false }
        return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && (16...31).contains(b)) || (a == 169 && b == 254)
    }

    private func signed(_ r: URLRequest) throws -> URLRequest {
        guard !isHome || !key.isEmpty else { throw AIError.badKey }
        var r = r; if !key.isEmpty { r.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        return r
    }
    private static func refusal(_ code: Int, _ e: [String: Any]) -> AIError? {
        let kinds = [e["type"], e["code"]].compactMap { $0 as? String }
        if kinds.contains(where: { $0 == "insufficient_quota" || $0 == "credit_balance_exhausted" || $0.contains("spend_limit") }) { return .noCredit }
        return kinds.contains("context_length_exceeded") ? .tooLong : nil
    }
    func answer(_ r: AIRequest) async throws -> String {
        var content: Any = r.text
        if let d = r.image { content = [["type": "text", "text": r.text], ["type": "image_url", "image_url": ["url": "data:image/png;base64," + d.base64EncodedString()]]] }
        var body: [String: Any] = ["model": model, "messages": [["role": "system", "content": r.instructions], ["role": "user", "content": content]]]
        if isHome { body["max_completion_tokens"] = 16_000 }
        let j = try await AINet.json(signed(AINet.post(base.appending(path: "chat/completions"), body)), net, refusal: Self.refusal)
        guard let c = (j["choices"] as? [[String: Any]])?.first, let m = c["message"] as? [String: Any] else { throw AIError.badAnswer }
        if m["refusal"] is String || c["finish_reason"] as? String == "content_filter" { throw AIError.refused }
        guard c["finish_reason"] as? String == "stop", let t = m["content"] as? String, !t.isEmpty else { throw AIError.badAnswer }
        return t
    }
    func models() async throws -> [String] {
        let all = AINet.models(try await AINet.json(signed(URLRequest(url: base.appending(path: "models"))), net, refusal: Self.refusal)).sorted()
        return isHome ? all.filter { $0.hasPrefix("gpt-") } : all
    }
}
