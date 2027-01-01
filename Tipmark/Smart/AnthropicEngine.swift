import Foundation

struct AnthropicEngine: AIEngine {
    let name = "Anthropic", isExternal = true
    let key: String, model: String
    var net = AINet.session

    private func signed(_ r: URLRequest) throws -> URLRequest {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines); guard !k.isEmpty else { throw AIError.badKey }
        var r = r; r.setValue(k, forHTTPHeaderField: "x-api-key"); r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        return r
    }
    func answer(_ r: AIRequest) async throws -> String {
        var parts: [[String: Any]] = [["type": "text", "text": r.text]]
        if let d = r.image { parts.insert(["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": d.base64EncodedString()]], at: 0) }
        var body: [String: Any] = ["model": model, "max_tokens": 16_000, "system": r.instructions, "messages": [["role": "user", "content": parts]]]
        let big = ["claude-opus-5-6", "claude-sonnet-5-6"].contains(model)
        // Se il modello rifiuta per eccesso di prudenza, Anthropic riprova con un altro dei suoi.
        if big { body["output_config"] = ["effort": "medium"]; body["fallbacks"] = "default" }
        var q = try signed(AINet.post(URL(string: "https://api.anthropic.com/v1/messages")!, body))
        if big { q.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
        let j = try await AINet.json(q, net)
        let t = (j["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
        switch j["stop_reason"] as? String {
        case "end_turn" where !t.isEmpty: return t
        case "refusal": throw AIError.refused
        default: throw AIError.badAnswer
        }
    }
    func models() async throws -> [String] { AINet.models(try await AINet.json(signed(URLRequest(url: URL(string: "https://api.anthropic.com/v1/models")!)), net)) }
}
