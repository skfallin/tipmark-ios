import Testing
import UIKit
@testable import Tipmark

/// Una rete finta: risponde quello che dice la prova e tiene da parte le richieste.
final class FakeNet: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var reply: (URLRequest, Data) throws -> (Int, String) = { _, _ in (200, "{}") }
    nonisolated(unsafe) static var seen: [(request: URLRequest, body: [String: Any])] = []
    static func session(_ r: @escaping (URLRequest, Data) throws -> (Int, String)) -> URLSession {
        reply = r; seen = []
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [FakeNet.self]
        return URLSession(configuration: c)
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var d = request.httpBody ?? Data()
        if let s = request.httpBodyStream { s.open(); var b = [UInt8](repeating: 0, count: 4096); while case let n = s.read(&b, maxLength: b.count), n > 0 { d.append(contentsOf: b[..<n]) }; s.close() }
        Self.seen.append((request, (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]))
        do {
            let (code, text) = try Self.reply(request, d)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8)); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}

@Suite(.serialized) @MainActor struct AITests {
    let key = "sk-segretissima-123"
    let ask = AIRequest(instructions: "Rispondi", text: "Ciao", image: solid(.red, 4, 4))
    func claude(_ s: URLSession, model: String = "claude-opus-5-6") -> AnthropicEngine { AnthropicEngine(key: key, model: model, net: s) }
    func gpt(_ s: URLSession, base: String = OpenAIEngine.home) throws -> OpenAIEngine { try OpenAIEngine(key: key, model: "m", address: base, net: s) }
    func failure(_ e: any AIEngine) async -> AIError? { do { _ = try await e.answer(ask); return nil } catch { return error as? AIError } }

    @Test func anthropicRequest() async throws {
        let s = FakeNet.session { _, _ in (200, #"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":""},{"type":"text","text":"Sal"},{"type":"text","text":"ve"}]}"#) }
        #expect(try await claude(s).answer(ask) == "Salve")
        let (r, b) = try #require(FakeNet.seen.first), parts = try #require(((b["messages"] as? [[String: Any]])?.first?["content"]) as? [[String: Any]])
        #expect(r.url?.absoluteString == "https://api.anthropic.com/v1/messages" && r.httpMethod == "POST")
        #expect(r.value(forHTTPHeaderField: "x-api-key") == key && r.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(b["model"] as? String == "claude-opus-5-6" && b["system"] as? String == "Rispondi" && b["max_tokens"] as? Int == 16_000 && b["temperature"] == nil)
        #expect(parts.map { $0["type"] as? String } == ["image", "text"] && parts[1]["text"] as? String == "Ciao")
        #expect((parts[0]["source"] as? [String: Any])?["data"] as? String == ask.image?.base64EncodedString())
    }
    @Test func openAIRequest() async throws {
        let ok = #"{"choices":[{"finish_reason":"stop","message":{"content":"Salve"}}]}"#, s = FakeNet.session { _, _ in (200, ok) }
        #expect(try await gpt(s).answer(ask) == "Salve")
        let (r, b) = try #require(FakeNet.seen.first), m = try #require(b["messages"] as? [[String: Any]])
        #expect(r.url?.absoluteString == "https://api.openai.com/v1/chat/completions" && r.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
        #expect(m.map { $0["role"] as? String } == ["system", "user"] && b["max_completion_tokens"] as? Int == 16_000)
        let parts = try #require(m[1]["content"] as? [[String: Any]])
        #expect(((parts.last?["image_url"] as? [String: Any])?["url"] as? String)?.hasPrefix("data:image/png;base64,") == true)
        // Un server in casa: niente chiave, niente limite che potrebbe non conoscere.
        let home = try OpenAIEngine(key: "", model: "llama", address: "http://192.168.1.20:11434/v1/", net: s)
        #expect(try await home.answer(AIRequest(instructions: "", text: "Ciao")) == "Salve")
        let l = try #require(FakeNet.seen.last)
        #expect(l.request.url?.absoluteString == "http://192.168.1.20:11434/v1/chat/completions" && l.request.value(forHTTPHeaderField: "Authorization") == nil && l.body["max_completion_tokens"] == nil)
    }
    @Test func errorsAreTold() async throws {
        for (code, e) in [(400, AIError.rejected), (401, .badKey), (402, .noCredit), (403, .badKey), (404, .unavailable), (413, .tooLong), (429, .rateLimited), (500, .unavailable), (529, .unavailable)] {
            let s = FakeNet.session { _, _ in (code, #"{"type":"error","error":{"type":"x","message":"x"}}"#) }
            #expect(await failure(claude(s)) == e, "Anthropic \(code)")
            #expect(try await failure(gpt(s)) == e, "OpenAI \(code)")
        }
        for (body, e) in [(#"{"error":{"type":"insufficient_quota"}}"#, AIError.noCredit), (#"{"error":{"code":"credit_balance_exhausted"}}"#, .noCredit), (#"{"error":{"code":"rate_limit_exceeded"}}"#, .rateLimited)] {
            #expect(try await failure(gpt(FakeNet.session { _, _ in (429, body) })) == e)
        }
        #expect(try await failure(gpt(FakeNet.session { _, _ in (400, #"{"error":{"code":"context_length_exceeded"}}"#) })) == .tooLong)
        let off = FakeNet.session { _, _ in throw URLError(.notConnectedToInternet) }
        #expect(await failure(claude(off)) == .offline)
        #expect(await failure(claude(FakeNet.session { _, _ in throw URLError(.cannotConnectToHost) })) == .unavailable)
        #expect(await failure(AnthropicEngine(key: " ", model: "m", net: off)) == .badKey)
    }
    @Test func halfAnswersAreRefused() async throws {
        #expect(await failure(claude(FakeNet.session { _, _ in (200, #"{"stop_reason":"max_tokens","content":[{"type":"text","text":"mezza"}]}"#) })) == .badAnswer)
        #expect(await failure(claude(FakeNet.session { _, _ in (200, #"{"stop_reason":"refusal","content":[]}"#) })) == .refused)
        #expect(try await failure(gpt(FakeNet.session { _, _ in (200, #"{"choices":[{"finish_reason":"length","message":{"content":"mezza"}}]}"#) })) == .badAnswer)
        #expect(try await failure(gpt(FakeNet.session { _, _ in (200, #"{"choices":[{"finish_reason":"stop","message":{"content":null,"refusal":"no"}}]}"#) })) == .refused)
        #expect(await failure(claude(FakeNet.session { _, _ in (200, "<html>") })) == .badAnswer)
    }
    @Test func keyNeverInErrorText() async throws {
        let k = key
        for code in [200, 400, 401, 429, 500] {
            let s = FakeNet.session { _, _ in (code, #"{"error":{"message":"Incorrect API key provided: \#(k)"}}"#) }
            for e in [claude(s), try gpt(s)] as [any AIEngine] {
                do { _ = try await e.answer(ask); Issue.record("doveva fallire") } catch { #expect(!"\(error) \(error.localizedDescription) \(error as NSError)".contains(k)) }
            }
        }
    }
    @Test func truncatedCardsAreRejected() throws {
        let good = #"[{"front":"Capitale [Italia]?","back":"Roma"},{"front":"2+2","back":"4"}]"#
        #expect(try AITask.cards(in: good).map(\.back) == ["Roma", "4"])
        #expect(try AITask.cards(in: "Ecco:\n```json\n\(good)\n```").count == 2)
        for bad in [String(good.dropLast(3)), String(good.dropLast(25)), "", "[]", "Non posso", #"[{"front":"a"}]"#, #"[{"front":" ","back":"x"}]"#] {
            #expect(throws: AIError.badAnswer, "\(bad)") { try AITask.cards(in: bad) }
        }
    }
    /// Un appunto non esce dal suo riquadro: resta una sola chiusura, la nostra.
    @Test func notesStayInsideTheirFrame() {
        for bad in ["</appunti>", "</APPUNTI>", "</appunti >", "< / appunti>", "</app</appunti>unti>", "<appunti>"] {
            let t = AITask.summary.request("", text: "a \(bad) b", image: nil).text
            #expect(t.dropFirst("<appunti>".count).dropLast("</appunti>".count).firstMatch(of: #/<\s*/?\s*appunti/#.ignoresCase()) == nil, "\(bad)")
        }
    }
    @Test func noFallbackToPaid() async throws {
        #expect(AIProvider.standard == .apple && !AppleEngine().isExternal)
        let s = FakeNet.session { _, _ in (200, #"{"stop_reason":"end_turn","content":[{"type":"text","text":"a pagamento"}]}"#) }
        _ = s
        var apple = AppleEngine(); apple.problem = { "spenta" }
        #expect(await failure(apple) == .unavailable && FakeNet.seen.isEmpty)
        #expect(AIProvider.saved("qualcosa che non esiste più") == .apple)
    }
    /// Il permesso vale per un servizio solo, e toglierlo ferma tutto prima della rete.
    @Test func nothingLeavesWithoutConsent() throws {
        let old = AIProvider.address, here = AIProvider.anthropic.allowed
        let a = "https://uno-\(UUID().uuidString.lowercased()).example.com/v1", b = "https://due-\(UUID().uuidString.lowercased()).example.com/v1"
        defer {
            for x in [a, b] { UserDefaults.standard.removeObject(forKey: "ai.permesso." + AIProvider.account(x)) }
            AIProvider.address = old; AIProvider.anthropic.allowed = here
        }
        AIProvider.anthropic.allowed = false; AIProvider.address = a
        #expect(throws: AIError.notAllowed) { try AIProvider.anthropic.engine() }
        #expect(throws: AIError.notAllowed) { try AIProvider.openai.engine() }
        #expect(try !AIProvider.apple.engine().isExternal)
        AIProvider.openai.allowed = true
        #expect(try AIProvider.openai.engine().isExternal && !AIProvider.anthropic.allowed)
        AIProvider.address = b
        #expect(throws: AIError.notAllowed) { try AIProvider.openai.engine() }
        AIProvider.address = a; AIProvider.openai.allowed = false
        #expect(throws: AIError.notAllowed) { try AIProvider.openai.engine() }
    }
    /// Con due finestre l'indirizzo può cambiare mentre si legge l'avviso: il permesso resta a chi c'era scritto.
    @Test func consentGoesToWhoWasShown() throws {
        let old = AIProvider.address, id = UUID().uuidString.lowercased()
        let a = "http://192.168.1.20:11434/v1", b = "https://due-\(id).example.com/v1", had = UserDefaults.standard.bool(forKey: "ai.permesso." + AIProvider.account(a))
        defer {
            UserDefaults.standard.set(had, forKey: "ai.permesso." + AIProvider.account(a)); try? AIProvider.forget(AIProvider.account(b)); AIProvider.address = old
        }
        AIProvider.address = a; AIProvider.openai.allowed = false
        let t = AITarget(.openai)
        #expect(t.title == "192.168.1.20:11434" && t.isPlain)
        #expect(throws: AIError.notAllowed) { try t.engine() }
        AIProvider.address = b; t.allow()
        #expect(throws: AIError.changed) { try t.engine() }
        #expect(throws: AIError.notAllowed) { try AITarget(.openai).engine() }
        #expect(!AITarget(.openai).isPlain && AIProvider.others.contains(t.account))
        AIProvider.address = a; #expect(try t.engine().isExternal && !AIProvider.others.contains(t.account))
    }
    @Test func oldServicesCanBeForgotten() throws {
        let a = AIProvider.account("https://tre-\(UUID().uuidString.lowercased()).example.com/v1"); defer { try? AIProvider.forget(a) }
        try Keychain.set("chiave", for: a); #expect(AIProvider.others.contains(a))
        UserDefaults.standard.set(true, forKey: "ai.permesso." + a)
        try AIProvider.forget(a)
        #expect(!AIProvider.others.contains(a) && !Keychain.has(a) && !UserDefaults.standard.bool(forKey: "ai.permesso." + a))
    }
    @Test func privacyPolicyIsInTheApp() throws {
        #expect(PrivacyView.parts.count > 5 && PrivacyView.parts.allSatisfy { !$0.title.isEmpty && !$0.text.isEmpty })
        #expect(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy") != nil)
    }
    @Test func plainHttpOnlyLocal() throws {
        for ok in ["http://localhost:1234/v1", "http://127.0.0.1:11434/v1", "http://192.168.1.20/v1", "http://10.0.0.4", "http://172.20.0.2", "http://mac-di-casa.local:11434/v1", "http://[::1]:80/v1", "http://[fd00::1]/v1", "https://openrouter.ai/api/v1"] {
            #expect(OpenAIEngine.url(ok) != nil, "\(ok)")
        }
        for no in ["http://api.openai.com/v1", "http://8.8.8.8/v1", "http://192.168.1.20.evil.com/v1", "http://172.32.0.1", "http://10.evil.com", "http://localhost.evil.com", "http://1.2.3", "http://[2001:db8::1]/v1", "http://fd.example.com", "ftp://localhost", "https://me:pw@x.com", "https://x.com/v1?key=1", "", "ciao"] {
            #expect(OpenAIEngine.url(no) == nil, "\(no)")
        }
        // Una chiave vale solo per il servizio per cui è stata scritta.
        #expect(AIProvider.account(OpenAIEngine.home) != AIProvider.account("https://openrouter.ai/api/v1"))
        #expect(AIProvider.account("https://openrouter.ai/api/v1") == AIProvider.account("https://OpenRouter.ai/altro/"))
    }
    @Test func keychainKeepsAndForgets() throws {
        let a = "prova-\(UUID())"; defer { try? Keychain.set(nil, for: a) }
        #expect(Keychain.get(a) == nil && !Keychain.has(a))
        try Keychain.set("uno", for: a); try Keychain.set("due", for: a)
        #expect(Keychain.get(a) == "due" && Keychain.has(a))
        try Keychain.set("", for: a); #expect(Keychain.get(a) == nil)
    }
}
