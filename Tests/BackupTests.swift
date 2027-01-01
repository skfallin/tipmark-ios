import Testing
import UIKit
@testable import Tipmark

@MainActor struct BackupTests {
    private func text(_ t: String) -> NoteContent { var c = NoteContent(); c.blocks = [Block(kind: .paragraph, text: t)]; return c }
    private func said(_ l: Library, _ id: UUID) throws -> String? { try l.package(id).content().blocks.first?.text }
    private func files(_ u: URL) -> [URL] { (FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects as? [URL] ?? []).filter { !$0.hasDirectoryPath } }
    private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + Double(n) * 86400) }

    @Test func backupRestoreRoundTrip() async throws {
        let l = try Library(root: tempDir()), out = tempDir()
        let f = try l.create(.folder, name: "Scuola", in: nil)
        let d = try l.create(.document, name: "Tesi: uno", in: f.id, content: text("ciao"))
        var c = NoteContent(); c.layers = [NoteLayer(name: "1")]; c.activeLayer = c.layers[0].id
        let n = try l.create(.note, name: "Nota", in: nil, content: c)
        let blob = try l.package(n.id).put(solid(.red), ext: "png")
        let x = try l.create(.file, name: "dati.csv", in: nil, original: (Data("a;b".utf8), "csv"))
        try Data("{}".utf8).write(to: PersonalFont.url(l.root))

        let r = try await BackupJob(library: l.root, folder: out).run(now: day(0))
        let saved = try #require(BackupJob.list(out).first)
        #expect(r.damaged == 0 && r.items == 4)
        let names = Set(files(saved.url.appending(path: "Leggibili")).map { $0.path.components(separatedBy: "Leggibili/").last! })
        #expect(names == ["Scuola/Tesi- uno.docx", "Nota.pdf", "dati.csv"])

        let new = try Library(root: tempDir()), back = try BackupJob(library: new.root, folder: out).restore(saved.url)
        try new.reload()
        #expect(back.added == 4 && back.copies == 0 && back.failed == 0)
        #expect(try new.items == l.items && said(new, d.id) == "ciao")
        #expect(try new.package(n.id).data(blob) == solid(.red) && new.package(x.id).data(x.original!) == Data("a;b".utf8))
        #expect(FileManager.default.fileExists(atPath: PersonalFont.url(new.root).path))
    }

    @Test func restoreNeverOverwrites() async throws {
        let l = try Library(root: tempDir()), out = tempDir(), job = BackupJob(library: l.root, folder: out)
        let a = try l.create(.document, name: "A", in: nil, content: text("prima")), b = try l.create(.document, name: "B", in: nil, content: text("uguale"))
        _ = try await job.run(now: day(0))
        try l.package(a.id).write(content: text("dopo")); try l.rename(b.id, "B nuovo")
        let saved = try #require(BackupJob.list(out).first).url
        #expect(try job.restore(saved) == .init(added: 0, copies: 1, same: 1, failed: 0))
        try l.reload()
        let copy = try #require(l.items.values.first { $0.name.hasPrefix("A (dal backup") })
        #expect(try said(l, a.id) == "dopo" && said(l, copy.id) == "prima" && l.items[b.id]?.name == "B nuovo")
        // Ripetere non moltiplica le copie, neanche se la copia è stata modificata.
        try l.package(copy.id).write(content: text("mia"))
        #expect(try job.restore(saved).copies == 0)
        try l.reload()
        #expect(try l.items.count == 3 && said(l, copy.id) == "mia")
        // Ciò che era nel cestino torna nel cestino, con i suoi 30 giorni interi.
        try l.update(b.id) { $0.trashed = day(-60) }
        _ = try await job.run(now: day(1))
        try l.deleteForever(b.id)
        _ = try job.restore(#require(BackupJob.list(out).first).url); try l.reload(); try l.purge()
        #expect(l.items[b.id]?.trashed != nil)
    }

    /// La cartella del backup può essere scritta da altri: niente percorsi che escono, niente rimandi.
    @Test func tamperedBackupStaysInside() async throws {
        let l = try Library(root: tempDir()), out = tempDir(), secret = tempDir().appending(path: "segreto.txt")
        try Data("segreto".utf8).write(to: secret)
        let x = try l.create(.file, name: "dati.csv", in: nil, original: (Data("a;b".utf8), "csv"))
        _ = try await BackupJob(library: l.root, folder: out).run(now: day(0))
        let first = try #require(BackupJob.list(out).first), index = first.packages.appending(path: "indice.json")
        var rows = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [Any])
        let i = try #require(rows.firstIndex { $0 is [String: Any] }); var row = rows[i] as! [String: Any]
        row["path"] = String(repeating: "../", count: 30) + secret.resolvingSymlinksInPath().path; rows[i] = row
        try JSONSerialization.data(withJSONObject: rows).write(to: index)
        _ = try await BackupJob(library: l.root, folder: out).run(now: day(1))
        let second = try #require(BackupJob.list(out).first)
        #expect(try Data(contentsOf: second.url.appending(path: "Leggibili/dati.csv")) == Data("a;b".utf8))

        // Tutta la cartella "Leggibili" sostituita da un rimando.
        let trap = tempDir(), readable = second.url.appending(path: "Leggibili")
        try Data("segreto".utf8).write(to: trap.appending(path: "dati.csv"))
        try FileManager.default.removeItem(at: readable)
        try FileManager.default.createSymbolicLink(at: readable, withDestinationURL: trap)
        _ = try await BackupJob(library: l.root, folder: out).run(now: day(2))
        let third = try #require(BackupJob.list(out).first)
        #expect(try Data(contentsOf: third.url.appending(path: "Leggibili/dati.csv")) == Data("a;b".utf8))

        try FileManager.default.createSymbolicLink(at: PersonalFont.url(second.packages), withDestinationURL: secret)
        let new = try Library(root: tempDir())
        #expect(try BackupJob(library: new.root, folder: out).restore(second.url).added == 1)
        #expect(!FileManager.default.fileExists(atPath: PersonalFont.url(new.root).path))
        _ = x
    }
    @Test func noKeysInBackup() async throws {
        let l = try Library(root: tempDir()), out = tempDir(), secret = "sk-segreto-\(UUID())", account = "prova-\(UUID())"
        try Keychain.set(secret, for: account); defer { try? Keychain.set(nil, for: account) }
        try l.create(.document, name: "A", in: nil, content: text("x"))
        _ = try await BackupJob(library: l.root, folder: out).run()
        let all = files(out)
        #expect(!all.isEmpty)
        for f in all { #expect(try Data(contentsOf: f).range(of: Data(secret.utf8)) == nil && Set(["tipmark", "json", "docx"]).contains(f.pathExtension)) }
    }

    @Test func failedBackupKeepsPrevious() async throws {
        struct Full: Error {}
        let l = try Library(root: tempDir()), out = tempDir()
        try l.create(.document, name: "A", in: nil, content: text("x"))
        _ = try await BackupJob(library: l.root, folder: out).run(now: day(0))
        let before = Set(files(out))
        await #expect(throws: Full.self) { try await BackupJob(library: l.root, folder: out, copy: { _, _ in throw Full() }).run(now: day(1)) }
        #expect(Set(files(out)) == before && BackupJob.list(out).count == 1)
    }

    @Test func keepsSevenDaysAndForeignFiles() async throws {
        let l = try Library(root: tempDir()), out = tempDir(), job = BackupJob(library: l.root, folder: out)
        let good = try l.create(.document, name: "A", in: nil, content: text("x")), bad = try l.create(.document, name: "Rotta", in: nil, content: text("x"))
        try Data("non json".utf8).write(to: l.package(bad.id).contentURL)
        let mine = out.appending(path: "Tipmark foto"); try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        for n in 0..<9 { #expect(try await job.run(now: day(n)).damaged == 1) }
        _ = try await job.run(now: day(8).addingTimeInterval(60))
        let left = BackupJob.list(out)
        #expect(left.count == 7 && Calendar.current.isDate(left[0].date, inSameDayAs: day(8)) && Calendar.current.isDate(left[6].date, inSameDayAs: day(2)))
        #expect(FileManager.default.fileExists(atPath: mine.path))
        // Una nota rovinata non ferma le altre e si copia così com'è.
        #expect(try Data(contentsOf: Package(url: left[0].packages.appending(path: "\(bad.id.uuidString).tipmark")).contentURL) == Data("non json".utf8))
        #expect(files(left[0].url).contains { $0.lastPathComponent == "\(good.name).docx" })
    }
    @Test func aFolderNamedLikeAFileDoesNotStopTheBackup() async throws {
        let l = try Library(root: tempDir()), out = tempDir()
        _ = try l.create(.document, name: "Dispensa", in: nil, content: text("a"))
        let f = try l.create(.folder, name: "Dispensa.docx", in: nil); _ = try l.create(.document, name: "Dentro", in: f.id, content: text("b"))
        _ = try await BackupJob(library: l.root, folder: out).run(now: day(0))
        let r = try #require(BackupJob.list(out).first).url.appending(path: "Leggibili")
        #expect(FileManager.default.fileExists(atPath: r.appending(path: "Dispensa.docx/Dentro.docx").path))
        #expect(FileManager.default.fileExists(atPath: r.appending(path: "Dispensa 2.docx").path))
    }
    /// Il simulatore non ha i permessi veri del telefono: qui si controlla che il segnalibro scaduto venga sostituito e la cartella resti raggiungibile.
    @Test func aMovedFolderRenewsItsBookmark() async throws {
        func stale(_ d: UserDefaults) throws -> Bool { var s = false; _ = try URL(resolvingBookmarkData: #require(d.data(forKey: "backup.cartella")), bookmarkDataIsStale: &s); return s }
        let l = try Library(root: tempDir()), d = UserDefaults(suiteName: UUID().uuidString)!, b = Backup(library: l, defaults: d)
        _ = try l.create(.document, name: "A", in: nil, content: text("a"))
        let old = tempDir(), new = tempDir().appending(path: "Spostata")
        b.choose(old); try FileManager.default.moveItem(at: old, to: new)
        #expect(try stale(d))
        await b.now()
        #expect(b.failure == nil && b.saved.count == 1 && BackupJob.list(new).count == 1)
        #expect(try !stale(d))
        try FileManager.default.removeItem(at: new); await b.now()
        #expect(b.failure != nil)
    }
}
