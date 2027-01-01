import SwiftUI
import AuthenticationServices
import CryptoKit

/// I messaggi dicono cosa fare; il testo che manda Google non si mostra e non si conserva.
enum DriveError: LocalizedError, Equatable {
    case badID, refused, expired, offline, full, switchedOff, half, unavailable(Int)
    var errorDescription: String? {
        switch self {
        case .badID: "Questo ID client non è scritto bene. Deve finire con .apps.googleusercontent.com."
        case .refused: "Google non ha dato il permesso di salvare i backup. Riprova e lascia attivo il permesso su Google Drive."
        case .expired: "Il collegamento con Google Drive è scaduto. Scollega e collega di nuovo."
        case .offline: "Internet non risponde. Il backup su Google Drive non è partito o si è interrotto: riprova."
        case .full: "Lo spazio su Google Drive è finito."
        case .switchedOff: "Nel tuo progetto Google manca il permesso: attiva «Google Drive API»."
        case .half: "Il file su Google Drive non è completo. Riprova."
        case .unavailable(let n): "Google Drive non ha accettato la richiesta" + (n > 0 ? " (errore \(n))." : ".") + " Riprova più tardi."
        }
    }
}

/// Un backup su Drive. Tipmark vede solo i file che ha creato lui.
struct DriveFile: Decodable, Identifiable, Equatable, Sendable {
    let id: String, name: String, size: String?
    var date: Date? { name.hasSuffix(".zip") ? BackupJob.date(String(name.dropLast(4))) : nil }
}

/// Google Drive senza la libreria di Google: accesso nel browser di sistema (OAuth con PKCE) e poche richieste.
struct DriveClient: Sendable {
    /// Identifica l'app presso Google. Non è un segreto.
    let id: String
    var net = AINet.session
    /// Falso per il backup automatico: niente dati cellulare.
    var anyNetwork = true
    /// Solo i file creati da Tipmark: il resto del Drive resta invisibile.
    static let scope = "https://www.googleapis.com/auth/drive.file"

    static func valid(_ id: String) -> Bool { id.wholeMatch(of: /[0-9]+-[a-z0-9]+\.apps\.googleusercontent\.com/) != nil }
    var scheme: String { id.split(separator: ".").reversed().joined(separator: ".") }
    private var back: String { scheme + ":/oauth2redirect" }

    // MARK: accesso
    static func random() -> String { base64(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }) }
    private static func base64(_ d: Data) -> String { d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
    func door(verifier: String, state: String) -> URL {
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = ["client_id": id, "redirect_uri": back, "response_type": "code", "scope": Self.scope, "state": state, "code_challenge_method": "S256",
                        "code_challenge": Self.base64(Data(SHA256.hash(data: Data(verifier.utf8))))].map { URLQueryItem(name: $0, value: $1) }
        return c.url!
    }
    /// Il codice vale solo se la risposta è alla nostra domanda.
    static func code(in u: URL, state: String) throws -> String {
        let q = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard q.first(where: { $0.name == "state" })?.value == state, let c = q.first(where: { $0.name == "code" })?.value, !c.isEmpty else { throw DriveError.refused }
        return c
    }
    /// Da un codice al permesso che dura: è quello che finisce nel Portachiavi.
    func join(code: String, verifier: String) async throws -> String {
        struct R: Decodable { let refresh_token: String?, scope: String? }
        let r: R = try await form("token", ["client_id": id, "code": code, "code_verifier": verifier, "grant_type": "authorization_code", "redirect_uri": back])
        guard let t = r.refresh_token, r.scope?.split(separator: " ").contains(Substring(Self.scope)) == true else { throw DriveError.refused }
        return t
    }
    /// Il permesso breve, un'ora: resta solo in memoria.
    func pass(_ refresh: String) async throws -> String {
        struct R: Decodable { let access_token: String }
        let r: R = try await form("token", ["client_id": id, "refresh_token": refresh, "grant_type": "refresh_token"]); return r.access_token
    }
    func revoke(_ refresh: String) async throws { struct R: Decodable {}; let _: R = try await form("revoke", ["token": refresh]) }
    private func form<T: Decodable>(_ path: String, _ f: [String: String]) async throws -> T {
        var r = URLRequest(url: URL(string: "https://oauth2.googleapis.com/" + path)!); r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let ok = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        r.httpBody = Data(f.map { $0 + "=" + ($1.addingPercentEncoding(withAllowedCharacters: ok) ?? "") }.joined(separator: "&").utf8)
        return try Self.read(try await send(r).0)
    }

    // MARK: file
    private func request(_ url: String, _ query: [String: String], pass: String, method: String = "GET") -> URLRequest {
        var c = URLComponents(string: "https://www.googleapis.com/" + url)!; c.queryItems = query.map { URLQueryItem(name: $0, value: $1) }
        var r = URLRequest(url: c.url!); r.httpMethod = method; r.setValue("Bearer " + pass, forHTTPHeaderField: "Authorization"); return r
    }
    /// Dal più recente, solo quelli con il nome che dà Tipmark.
    func list(_ pass: String) async throws -> [DriveFile] {
        struct R: Decodable { let files: [DriveFile] }
        let r: R = try Self.read(try await send(request("drive/v3/files", ["q": "trashed=false and mimeType='application/zip'", "fields": "files(id,name,size)", "pageSize": "1000"], pass: pass)).0)
        return r.files.filter { $0.date != nil }.sorted { $0.date! > $1.date! }
    }
    /// shortcut: se si interrompe riparte da capo, da riprendere a metà quando i backup diventano molto grandi.
    func upload(_ file: URL, pass: String) async throws {
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        var r = request("upload/drive/v3/files", ["uploadType": "resumable", "fields": "id,name,size"], pass: pass, method: "POST")
        r.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        r.setValue("application/zip", forHTTPHeaderField: "X-Upload-Content-Type"); r.setValue("\(size)", forHTTPHeaderField: "X-Upload-Content-Length")
        r.httpBody = try JSONEncoder().encode(["name": file.lastPathComponent, "mimeType": "application/zip"])
        guard let at = try await send(r).1.value(forHTTPHeaderField: "Location").flatMap(URL.init(string:)), at.scheme == "https", at.host()?.hasSuffix(".googleapis.com") == true else { throw DriveError.unavailable(0) }
        var put = URLRequest(url: at); put.httpMethod = "PUT"; put.setValue("application/zip", forHTTPHeaderField: "Content-Type")
        let done: DriveFile = try Self.read(try await send(put, file: file).0)
        guard done.size == "\(size)" else { throw DriveError.half }
    }
    func delete(_ f: DriveFile, pass: String) async throws { _ = try await send(request("drive/v3/files/" + f.id, [:], pass: pass, method: "DELETE")) }
    func download(_ f: DriveFile, to: URL, pass: String) async throws {
        let r = prepared(request("drive/v3/files/" + f.id, ["alt": "media"], pass: pass))
        let (u, a) = try await Self.reached { try await net.download(for: r, delegate: AINet.Stay()) }
        defer { try? FileManager.default.removeItem(at: u) }
        let code = (a as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Self.problem(code, (try? Data(contentsOf: u)) ?? Data()) }
        try FileManager.default.moveItem(at: u, to: to)
    }

    // MARK: rete
    private func prepared(_ r: URLRequest) -> URLRequest { var r = r; r.allowsExpensiveNetworkAccess = anyNetwork; r.allowsConstrainedNetworkAccess = anyNetwork; return r }
    private func send(_ q: URLRequest, file: URL? = nil) async throws -> (Data, HTTPURLResponse) {
        let r = prepared(q)
        let (d, a) = try await Self.reached { if let file { try await net.upload(for: r, fromFile: file, delegate: AINet.Stay()) } else { try await net.data(for: r, delegate: AINet.Stay()) } }
        guard let a = a as? HTTPURLResponse, (200..<300).contains(a.statusCode) else { throw Self.problem((a as? HTTPURLResponse)?.statusCode ?? 0, d) }
        return (d, a)
    }
    private static func reached<T>(_ f: () async throws -> T) async throws -> T {
        do { return try await f() } catch let e as URLError {
            switch e.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff, .timedOut: throw DriveError.offline
            default: throw DriveError.unavailable(0)
            }
        }
    }
    private static func read<T: Decodable>(_ d: Data) throws -> T { do { return try JSONDecoder().decode(T.self, from: d) } catch { throw DriveError.unavailable(0) } }
    private static func problem(_ code: Int, _ d: Data) -> DriveError {
        let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        if j?["error"] as? String == "invalid_grant" || code == 401 { return .expired }
        let why = ((j?["error"] as? [String: Any])?["errors"] as? [[String: Any]])?.first?["reason"] as? String
        return switch why { case "storageQuotaExceeded": .full; case "accessNotConfigured": .switchedOff; default: .unavailable(code) }
    }
}

@MainActor @Observable final class DriveBackup {
    private(set) var connected: Bool
    private(set) var last: Date?
    private(set) var working: String?
    private(set) var failure: String?
    private(set) var saved: [DriveFile] = []
    private(set) var damaged = 0
    var client: String { didSet { defaults.set(client, forKey: "drive.client") } }
    var everyDay: Bool { didSet { defaults.set(everyDay, forKey: "drive.ogniGiorno") } }
    @ObservationIgnored var changed: @MainActor () -> Void = {}
    private let library: Library, defaults: UserDefaults, account: String, net: URLSession

    init(library: Library, defaults: UserDefaults = .standard, account: String = "google-drive", net: URLSession = AINet.session) {
        self.library = library; self.defaults = defaults; self.account = account; self.net = net
        connected = Keychain.has(account); last = defaults.object(forKey: "drive.ultimo") as? Date
        client = defaults.string(forKey: "drive.client") ?? ""; everyDay = defaults.bool(forKey: "drive.ogniGiorno")
    }
    private func drive(anyNetwork: Bool = true) -> DriveClient { DriveClient(id: client, net: net, anyNetwork: anyNetwork) }
    private func pass(_ c: DriveClient) async throws -> String { guard let t = Keychain.get(account) else { throw DriveError.expired }; return try await c.pass(t) }

    /// `ask` apre la pagina di Google e torna con l'indirizzo di risposta.
    func connect(_ ask: @escaping @MainActor (URL, String) async throws -> URL) async {
        client = client.trimmingCharacters(in: .whitespacesAndNewlines)
        await run("Mi collego a Google Drive…") { [self] in
            guard DriveClient.valid(client) else { throw DriveError.badID }
            let c = drive(), verifier = DriveClient.random(), state = DriveClient.random()
            let code = try DriveClient.code(in: try await ask(c.door(verifier: verifier, state: state), c.scheme), state: state)
            try Keychain.set(try await c.join(code: code, verifier: verifier), for: account); connected = true
            saved = try await c.list(try await pass(c))
        }
    }
    /// I backup già caricati restano su Drive.
    func disconnect() async {
        await run("Mi scollego…") { [self] in
            let t = Keychain.get(account); try Keychain.set(nil, for: account)
            connected = false; everyDay = false; last = nil; saved = []; damaged = 0; defaults.removeObject(forKey: "drive.ultimo")
            if let t { do { try await drive().revoke(t) } catch DriveError.offline { throw Left() } }
        }
    }
    private struct Left: LocalizedError { var errorDescription: String? { "Scollegato da Tipmark, ma senza Internet Google non lo sa ancora. Puoi togliere l'accesso anche dal tuo account Google." } }

    func refresh() async { guard connected else { return }; await run("Leggo i backup…") { [self] in let c = drive(); saved = try await c.list(try await pass(c)) } }
    /// Una volta al giorno, solo con il Wi-Fi e mai con la libreria vuota: un telefono nuovo spingerebbe via i backup buoni.
    func daily() async {
        guard connected, everyDay, !library.items.isEmpty, last.map({ !Calendar.current.isDateInToday($0) }) ?? true else { return }
        await now(anyNetwork: false)
    }
    func now(anyNetwork: Bool = true) async {
        await run("Preparo e carico il backup…", quiet: !anyNetwork) { [self] in
            let c = drive(anyNetwork: anyNetwork), p = try await pass(c), root = library.root
            let (zip, bad) = try await Task.detached(priority: .utility) { try await BackupJob.pack(root) }.value
            defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
            try await c.upload(zip, pass: p)
            damaged = bad; last = .now; defaults.set(last, forKey: "drive.ultimo")
            saved = try await c.list(p)
            for f in BackupJob.extra(saved, \.date!) { try await c.delete(f, pass: p); saved.removeAll { $0.id == f.id } }
        }
    }
    func restore(_ f: DriveFile) async -> BackupJob.Restored? {
        await run("Scarico e ripristino…") { [self] in
            let c = drive(), p = try await pass(c), root = library.root, dir = Exporter.folder.appending(path: UUID().uuidString), zip = dir.appending(path: "backup.zip")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
            try await c.download(f, to: zip, pass: p)
            let r = try await Task.detached(priority: .utility) { try BackupJob.unpack(zip, into: root) }.value
            try library.reload(); changed(); return r
        }
    }
    /// `quiet`: senza rete adatta il backup automatico aspetta la prossima volta, senza avvisi.
    @discardableResult private func run<T>(_ what: String, quiet: Bool = false, _ f: @MainActor () async throws -> T) async -> T? {
        guard working == nil else { return nil }
        working = what; defer { working = nil }
        do { let r = try await f(); failure = nil; return r } catch is CancellationError {} catch ASWebAuthenticationSessionError.canceledLogin {} catch DriveError.offline where quiet {} catch { failure = error.localizedDescription }
        return nil
    }
}

struct DriveSettings: View {
    @Bindable var drive: DriveBackup
    @Environment(AppModel.self) private var app
    @Environment(\.webAuthenticationSession) private var web
    @State private var chosen: DriveFile?
    @State private var done: String?
    var body: some View {
        Form {
            if drive.connected { on } else { setup }
            if let w = drive.working { HStack { ProgressView(); Text(w).padding(.leading, 6) } }
            else if let f = drive.failure { Label(f, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        }
        .navigationTitle("Google Drive").navigationBarTitleDisplayMode(.inline)
        .task { await drive.refresh() }
        .alert("Ripristinare questo backup?", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }), presenting: chosen) { f in
            Button("Ripristina") { app.allow("Ripristina un backup") { if let r = await drive.restore(f) { done = r.spoken } } }
            Button("Annulla", role: .cancel) {}
        } message: { _ in Text("Non cancello e non sostituisco niente.") }
        .alert("Ripristino finito", isPresented: Binding(get: { done != nil }, set: { if !$0 { done = nil } })) { Button("OK") {} } message: { Text(done ?? "") }
    }
    @ViewBuilder private var setup: some View {
        Section("Una volta sola, meglio dal computer") {
            Text("1. Apri Google Cloud, crea un progetto e attiva «Google Drive API».")
            Text("2. Nella schermata di consenso scegli «Esterno», poi pubblica l'app («In produzione»). Se resta «In prova», il collegamento scade dopo 7 giorni.")
            Text("3. Crea un client di tipo iOS con ID pacchetto \(Text(Bundle.main.bundleIdentifier ?? "").monospaced()).").textSelection(.enabled)
            Text("4. Copia qui sotto il suo ID client.")
            Link("Apri Google Cloud", destination: URL(string: "https://console.cloud.google.com/auth/clients")!)
        }
        Section {
            TextField("ID client", text: $drive.client, prompt: Text("….apps.googleusercontent.com")).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            Button("Collega Google Drive") {
                app.allow("Collega Google Drive") { await drive.connect { u, scheme in try await web.authenticate(using: u, callback: .customScheme(scheme), additionalHeaderFields: [:]) } }
            }.disabled(drive.client.isEmpty || drive.working != nil)
        } footer: { Text("Tipmark vede solo i backup che crea lui, non gli altri tuoi file. L'accesso resta nel Portachiavi di questo iPhone.") }
    }
    @ViewBuilder private var on: some View {
        Section {
            Button("Fai un backup su Drive ora") { app.allow("Fai un backup") { await drive.now() } }
            Toggle("Ogni giorno con il Wi-Fi", isOn: Binding(get: { drive.everyDay }, set: { v in if v { app.allow("Attiva il backup su Drive") { drive.everyDay = true } } else { drive.everyDay = false } }))
            if let d = drive.last { LabeledContent("Ultimo riuscito", value: d.formatted(date: .abbreviated, time: .shortened)) }
            if drive.damaged > 0 { Text("\(drive.damaged) elementi non si leggono: li ho copiati così come sono.").font(.footnote).foregroundStyle(.secondary) }
        } footer: { Text("Parte quando apri Tipmark; tieni l'app aperta finché non finisce. Restano gli ultimi 7 giorni. Le note nelle cartelle bloccate nel backup si leggono come le altre; le chiavi dell'AI non ci sono.") }
            .disabled(drive.working != nil)
        if !drive.saved.isEmpty {
            Section {
                ForEach(drive.saved) { f in
                    Button { chosen = f } label: { LabeledContent(f.date?.formatted(date: .abbreviated, time: .shortened) ?? f.name, value: f.size.flatMap(Int64.init)?.formatted(.byteCount(style: .file)) ?? "") }
                }
            } header: { Text("Ripristina") } footer: { Text("Il ripristino aggiunge ciò che manca. Se una nota è cambiata dopo il backup, la tua resta com'è e quella del backup arriva come copia.") }
                .disabled(drive.working != nil)
        }
        Section { Button("Scollega", role: .destructive) { Task { await drive.disconnect() } }.disabled(drive.working != nil) } footer: { Text("I backup già caricati restano su Google Drive.") }
    }
}
