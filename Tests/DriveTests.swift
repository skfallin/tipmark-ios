import Testing
import Foundation
@testable import Tipmark

extension AITests {
    private static let id = "123-abc9.apps.googleusercontent.com"
    private func library() throws -> Library {
        let l = try Library(root: tempDir()); var c = NoteContent(); c.blocks = [Block(kind: .paragraph, text: "ciao")]
        try l.create(.document, name: "Però: è qui", in: nil, content: c); try l.create(.file, name: "dati.csv", in: nil, original: (Data(repeating: 7, count: 700_000), "csv")); return l
    }
    @Test func aBackupFileComesBackWhole() async throws {
        let l = try library(), new = try Library(root: tempDir()), (zip, damaged) = try await BackupJob.pack(l.root)
        defer { try? FileManager.default.removeItem(at: zip.deletingLastPathComponent()) }
        #expect(damaged == 0 && BackupJob.date(String(zip.lastPathComponent.dropLast(4))) != nil)
        #expect(try BackupJob.unpack(zip, into: new.root) == .init(added: 2)); try new.reload()
        #expect(new.items == l.items)
        // Troncato o con il nome di un file cambiato: rifiutato, senza toccare la libreria.
        let d = try Data(contentsOf: zip), bad = tempDir().appending(path: "x.zip"); var flipped = d; flipped[try #require(d.range(of: Data([0x50, 0x4b, 1, 2]))).lowerBound + 46] ^= 1
        let empty = try Library(root: tempDir())
        for x in [d.prefix(d.count / 2), flipped, Data(), Data("ciao".utf8)] { try x.write(to: bad); #expect(throws: (any Error).self) { try BackupJob.unpack(bad, into: empty.root) } }
        try empty.reload(); #expect(empty.items.isEmpty)
    }
    /// Qualunque byte si rovini, o l'archivio è rifiutato o i file escono identici: mai uno in meno o con un altro nome.
    @Test func noDamagedByteGoesUnnoticed() throws {
        let from = tempDir(), z = tempDir().appending(path: "x.zip"), files = ["a/uno.txt": Data("ciao".utf8), "a/due.bin": Data(repeating: 7, count: 300)]
        try FileManager.default.createDirectory(at: from.appending(path: "a"), withIntermediateDirectories: true)
        for (n, d) in files { try d.write(to: from.appending(path: n)) }
        NSFileCoordinator().coordinate(readingItemAt: from.appending(path: "a"), options: .forUploading, error: nil) { try? FileManager.default.copyItem(at: $0, to: z) }
        let good = try Data(contentsOf: z)
        func open(_ d: Data) throws -> [String: Data] {
            let to = tempDir(); defer { try? FileManager.default.removeItem(at: to) }
            try d.write(to: z); try Zip.unpack(z, into: to)
            return try FileManager.default.subpathsOfDirectory(atPath: to.path).reduce(into: [:]) { r, n in let u = to.appending(path: n); if !u.hasDirectoryPath, let d = try? Data(contentsOf: u) { r[n] = d } }
        }
        #expect(try open(good) == files)
        for i in good.indices { for mask in [1, 2, 0xff] as [UInt8] {
            var d = good; d[i] ^= mask
            if let r = try? open(d) { #expect(r == files, "byte \(i) di \(good.count)") }
        } }
    }
    @Test func anArchiveCannotWriteOutside() throws {
        let dir = tempDir(), z = tempDir().appending(path: "x.zip")
        for name in ["../fuori.txt", "/tmp/fuori.txt", "a/../../fuori.txt", "a//b", ""] {
            try Zip.write([(name, Data("x".utf8))]).write(to: z); #expect(throws: ZipError.self, "\(name)") { try Zip.unpack(z, into: dir) }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
        try Zip.write([("a/b.txt", Data("x".utf8))]).write(to: z); try Zip.unpack(z, into: dir)
        #expect(try Data(contentsOf: dir.appending(path: "a/b.txt")) == Data("x".utf8))
    }
    @Test func googleAccessIsChecked() async throws {
        #expect(DriveClient.valid(Self.id) && !["", "123-abc", "123-abc9.apps.googleusercontent.com.evil.it", "https://x.it"].contains(where: DriveClient.valid))
        var asked = Data(), scope = DriveClient.scope
        let c = DriveClient(id: Self.id, net: FakeNet.session { _, d in asked = d; return (200, #"{"access_token":"a","refresh_token":"r","scope":"\#(scope)"}"#) })
        #expect(c.scheme == "com.googleusercontent.apps.123-abc9")
        // Esempio della RFC 7636.
        let u = c.door(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", state: "s").absoluteString
        #expect(u.contains("code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM") && !u.contains("dBjft"))
        #expect(try DriveClient.code(in: URL(string: c.scheme + ":/oauth2redirect?state=s&code=4/xy")!, state: "s") == "4/xy")
        for bad in ["state=altro&code=4", "code=4", "state=s&error=access_denied"] { #expect(throws: DriveError.refused) { try DriveClient.code(in: URL(string: c.scheme + ":/oauth2redirect?" + bad)!, state: "s") } }
        #expect(try await c.join(code: "4/x+y", verifier: "v") == "r" && String(decoding: asked, as: UTF8.self).contains("code=4%2Fx%2By"))
        scope = "openid"; await #expect(throws: DriveError.refused) { try await c.join(code: "4", verifier: "v") }
    }
    @Test func driveKeepsSevenDaysAndHidesTheToken() async throws {
        let l = try library(), account = "prova-\(UUID())", name = "prova-\(UUID())", d = try #require(UserDefaults(suiteName: name))
        defer { try? Keychain.set(nil, for: account); d.removePersistentDomain(forName: name) }
        try Keychain.set("segretissimo", for: account)
        var files = (1...9).map { "Tipmark 2026-01-0\($0) 10.00.00.zip" } + ["foto.zip"], sent = Data(), fail: (Int, String)?
        let net = FakeNet.session { r, body in
            let u = r.url!, auth = r.value(forHTTPHeaderField: "Authorization")
            if u.host() == "oauth2.googleapis.com" { return fail ?? (200, #"{"access_token":"breve"}"#) }
            if u.path() == "/su" { sent = body; #expect(auth == nil); return (200, #"{"id":"n","name":"n","size":"\#(body.count)"}"#) }
            #expect(auth == "Bearer breve")
            switch r.httpMethod {
            case "POST": files.append(try #require((JSONSerialization.jsonObject(with: body) as? [String: String])?["name"])); FakeNet.headers = ["Location": "https://www.googleapis.com/su"]; return (200, "")
            case "DELETE": files[Int(u.lastPathComponent)!] = "tolto"; return (204, "")
            default: return (200, #"{"files":["# + files.enumerated().map { #"{"id":"\#($0)","name":"\#($1)","size":"1"}"# }.joined(separator: ",") + "]}")
            }
        }
        let b = DriveBackup(library: l, defaults: d, account: account, net: net); b.client = Self.id
        #expect(b.connected && !b.everyDay); await b.daily(); #expect(FakeNet.seen.isEmpty)   // Spento: niente rete.
        await b.now()
        #expect(b.failure == nil && b.last != nil && b.saved.count == 7 && files.contains("foto.zip") && files.filter { $0 == "tolto" }.count == 3)
        let zip = tempDir().appending(path: "x.zip"), new = try Library(root: tempDir()); try sent.write(to: zip)
        #expect(try BackupJob.unpack(zip, into: new.root).added == 2 && sent.range(of: Data("segretissimo".utf8)) == nil)
        fail = (400, #"{"error":"invalid_grant","error_description":"segretissimo"}"#); await b.now()
        #expect(b.failure == DriveError.expired.localizedDescription && !d.dictionaryRepresentation().description.contains("segretissimo"))
        fail = nil; await b.disconnect(); #expect(!b.connected && !Keychain.has(account) && b.failure == nil)
    }
    @Test func driveErrorsAreTold() async {
        for (code, body, e) in [(403, #"{"error":{"errors":[{"reason":"storageQuotaExceeded"}]}}"#, DriveError.full), (403, #"{"error":{"errors":[{"reason":"accessNotConfigured"}]}}"#, .switchedOff), (401, "", .expired), (500, "", .unavailable(500)), (200, "<html>", .unavailable(0))] {
            await #expect(throws: e) { try await DriveClient(id: Self.id, net: FakeNet.session { _, _ in (code, body) }).list("p") }
        }
        await #expect(throws: DriveError.offline) { try await DriveClient(id: Self.id, net: FakeNet.session { _, _ in throw URLError(.notConnectedToInternet) }).list("p") }
    }
}
