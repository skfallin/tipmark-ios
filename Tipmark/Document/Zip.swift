import Foundation
import zlib

/// Archivio ZIP senza compressione: basta per i DOCX e per esportare più file insieme.
enum Zip {
    static func write(_ files: [(name: String, data: Data)]) -> Data {
        var body = Data(), directory = Data()
        func le<T: FixedWidthInteger>(_ v: T, _ d: inout Data) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        for f in files {
            let name = Data(f.name.utf8), at = UInt32(body.count), size = UInt32(f.data.count)
            let sum = UInt32(f.data.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count)) })
            // Versione 2.0, nomi in UTF-8, nessuna compressione, 1 gennaio 1980.
            func common(_ d: inout Data) { le(UInt16(20), &d); le(UInt16(0x0800), &d); le(UInt16(0), &d); le(UInt16(0), &d); le(UInt16(33), &d); le(sum, &d); le(size, &d); le(size, &d); le(UInt16(name.count), &d); le(UInt16(0), &d) }
            le(UInt32(0x04034b50), &body); common(&body); body.append(name); body.append(f.data)
            le(UInt32(0x02014b50), &directory); le(UInt16(20), &directory); common(&directory)
            le(UInt16(0), &directory); le(UInt16(0), &directory); le(UInt16(0), &directory); le(UInt32(0), &directory); le(at, &directory); directory.append(name)
        }
        let start = UInt32(body.count), n = UInt16(files.count)
        body.append(directory)
        le(UInt32(0x06054b50), &body); le(UInt16(0), &body); le(UInt16(0), &body); le(n, &body); le(n, &body); le(UInt32(directory.count), &body); le(start, &body); le(UInt16(0), &body)
        return body
    }

    /// Oltre questo un backup non si apre, e `pack` non lo crea: un file piccolo può dichiarare migliaia di GB.
    static let most = 8 << 30

    /// Legge un archivio che può venire da fuori: niente percorsi che escono dalla cartella, solo file normali, somme di controllo verificate. Con `dir` nil controlla e basta.
    /// shortcut: fino a 4 GB, da estendere a Zip64 quando una libreria li supera.
    /// `room` è lo spazio che i file estratti possono occupare: si controlla prima di scrivere il primo.
    static func unpack(_ file: URL, into dir: URL?, room: Int = most) throws {
        let d = try Data(contentsOf: file, options: .alwaysMapped)
        func num(_ at: Int, _ n: Int) throws -> Int {
            guard at >= 0, at + n <= d.count else { throw ZipError.broken }
            return (0..<n).reduce(0) { $0 | Int(d[at + $1]) << (8 * $1) }
        }
        guard d.count >= 22, let end = try stride(from: d.count - 22, through: max(0, d.count - 22 - 65_535), by: -1).first(where: { try num($0, 4) == 0x06054b50 }) else { throw ZipError.broken }
        let count = try num(end + 10, 2); var at = try num(end + 16, 4)
        guard count != 0xffff, at != 0xffff_ffff else { throw ZipError.tooBig }
        // Prima si legge e si controlla tutto l'indice, poi si scrive: un archivio rifiutato non lascia niente sul disco.
        var files: [(name: String, method: Int, sum: Int, size: Int, from: Int, packed: Int)] = [], total = 0
        for _ in 0..<count {
            guard try num(at, 4) == 0x02014b50 else { throw ZipError.broken }
            let method = try num(at + 10, 2), sum = try num(at + 16, 4), packed = try num(at + 20, 4), size = try num(at + 24, 4), n = try num(at + 28, 2), head = try num(at + 42, 4)
            guard packed != 0xffff_ffff, size != 0xffff_ffff, head != 0xffff_ffff else { throw ZipError.tooBig }
            // iOS non scrive percorsi oltre 1024 byte.
            guard n <= 1024, at + 46 + n <= d.count, let name = String(data: d[(at + 46)..<(at + 46 + n)], encoding: .utf8) else { throw ZipError.broken }
            // Il nome non ha una somma di controllo, ma è scritto due volte: se le copie non coincidono, il file tornerebbe con un altro nome.
            guard try num(head, 4) == 0x04034b50, try num(head + 26, 2) == n, head + 30 + n <= d.count, d[(head + 30)..<(head + 30 + n)] == d[(at + 46)..<(at + 46 + n)] else { throw ZipError.broken }
            at += 46 + n + (try num(at + 30, 2)) + (try num(at + 32, 2))
            // Si ragiona sui byte, come il disco: per String una «/» seguita da un accento combinante non è più una «/».
            let bytes = Array(name.utf8), parts = bytes.split(separator: 0x2f, omittingEmptySubsequences: false)
            if bytes.last == 0x2f { continue }
            guard !bytes.contains(0), parts.allSatisfy({ ![[], [0x2e], [0x2e, 0x2e]].contains(Array($0)) }) else { throw ZipError.broken }
            guard parts.count <= 64 else { throw ZipError.tooBig }
            guard method == 8 || (method == 0 && packed == size) else { throw ZipError.broken }
            let from = head + 30 + n + (try num(head + 28, 2))
            guard from + packed <= d.count else { throw ZipError.broken }
            // Anche un file vuoto e ogni sua cartella occupano un blocco da 4 KB. La dimensione dichiarata basta: un file che ne scrive di più viene rifiutato sotto.
            total += size + 4096 * parts.count
            files.append((name, method, sum, size, from, packed))
        }
        // Se l'indice non finisce dove deve, il numero dei file è sbagliato e ne mancherebbe qualcuno.
        guard at == end else { throw ZipError.broken }
        guard total <= most else { throw ZipError.tooBig }
        guard total <= room else { throw ZipError.noRoom }
        for (name, method, sum, size, from, packed) in files {
            var out: FileHandle?
            if let u = dir?.appending(path: name) {
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data().write(to: u, options: .withoutOverwriting); out = try FileHandle(forWritingTo: u)
            }
            defer { try? out?.close() }
            var crc = crc32(0, nil, 0), done = 0
            func take(_ b: UnsafeRawBufferPointer) throws {
                done += b.count; guard done <= size else { throw ZipError.broken }
                crc = crc32(crc, b.bindMemory(to: UInt8.self).baseAddress, uInt(b.count))
                try autoreleasepool { try out?.write(contentsOf: Data(b)) }
            }
            try d.withUnsafeBytes { all in
                let input = UnsafeRawBufferPointer(rebasing: all[from..<(from + packed)]), room = 262_144
                switch method {
                case 0: for i in stride(from: 0, to: packed, by: room) { try take(UnsafeRawBufferPointer(rebasing: input[i..<min(i + room, packed)])) }
                case 8:
                    var z = z_stream(), buffer = [UInt8](repeating: 0, count: room), r = Z_OK
                    guard inflateInit2_(&z, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw ZipError.broken }
                    defer { inflateEnd(&z) }
                    z.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress); z.avail_in = uInt(packed)
                    while r == Z_OK {
                        let got = buffer.withUnsafeMutableBufferPointer { b in z.next_out = b.baseAddress; z.avail_out = uInt(room); r = inflate(&z, Z_NO_FLUSH); return room - Int(z.avail_out) }
                        try buffer.withUnsafeBytes { try take(UnsafeRawBufferPointer(rebasing: $0[..<got])) }
                    }
                    guard r == Z_STREAM_END else { throw ZipError.broken }
                default: throw ZipError.broken
                }
            }
            guard done == size, Int(crc) == sum else { throw ZipError.broken }
        }
    }
}
enum ZipError: LocalizedError {
    case broken, tooBig, noRoom
    var errorDescription: String? {
        switch self {
        case .broken: String(localized: "Questo file di backup è rovinato o non è di Tipmark.")
        case .tooBig: String(localized: "La libreria è troppo grande per un solo file. Usa il backup in una cartella.")
        case .noRoom: String(localized: "Non c'è abbastanza spazio libero per aprire questo backup. Libera spazio e riprova.")
        }
    }
}
