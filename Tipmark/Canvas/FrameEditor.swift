import SwiftUI

extension CanvasController {
    static let ratios: [(name: String, value: Double?)] = [(String(localized: "Libera"), nil), ("1:1", 1), ("4:3", 4 / 3), ("16:9", 16 / 9), ("A4", 794 / 1123)]
    /// Nuova cornice al centro di ciò che si vede.
    func newFrame() {
        let v = stage.visibleRect, s = CGSize(width: v.width * 0.7, height: min(v.height * 0.55, v.width * 0.7))
        let f = ExportFrame(name: String(localized: "Cornice \(session.content.frames.count + 1)"), rect: CGRect(center: v.mid, size: s))
        session.edit(String(localized: "Nuova cornice")) { $0.content.frames.append(f) }
        edit(frame: f)
    }
    func set(ratio r: Double?) {
        guard var f = frame else { return }
        f.ratio = r
        if let r { let w = f.rect.width, h = w / r, k = h > stage.visibleRect.height * 0.8 ? stage.visibleRect.height * 0.8 / h : 1; f.rect = CGRect(center: f.rect.mid, size: CGSize(width: w * k, height: h * k)) }
        frame = f; store(f)
    }
    func store(_ f: ExportFrame) { session.quiet { c in if let i = c.frames.firstIndex(where: { $0.id == f.id }) { c.frames[i] = f } } }
}

/// Comandi mostrati mentre si sistema una cornice.
struct FrameBar: View {
    let c: CanvasController
    var body: some View {
        if let f = c.frame {
            HStack(spacing: 14) {
                Menu { Picker("Proporzioni", selection: Binding(get: { f.ratio }, set: { c.set(ratio: $0) })) { ForEach(CanvasController.ratios, id: \.name) { Text($0.name).tag($0.value) } } } label: { Label(CanvasController.ratios.first { $0.value == f.ratio }?.name ?? String(localized: "Libera"), systemImage: "aspectratio") }
                Button("Elimina cornice", systemImage: "trash", role: .destructive) { c.stopFrame(); c.session.edit(String(localized: "Elimina cornice")) { $0.content.frames.removeAll { $0.id == f.id } } }.labelStyle(.iconOnly)
                Button("Esporta", systemImage: "square.and.arrow.up") { c.exporting = .frame(f.id); c.stopFrame(); c.sheet = .export }
                Button("Fine") { c.stopFrame() }.fontWeight(.semibold)
            }.padding(.horizontal, 18).frame(minHeight: 48).glassEffect()
        }
    }
}

enum ExportTarget: Hashable { case note, page(Int), frame(UUID), selection }

struct ExportPanel: View {
    let c: CanvasController
    @State private var target: ExportTarget
    @AppStorage("exportFormat") private var format = ExportFormat.png
    @AppStorage("exportPaper") private var paper = true
    @AppStorage("exportClear") private var clear = false
    @State private var tapes = true
    @State private var preview: UIImage?
    @State private var file: URL?
    @State private var problem: String?
    init(c: CanvasController) { self.c = c; _target = State(initialValue: c.exporting) }

    private var rects: [CGRect] {
        let s = c.session.snapshot
        switch target {
        case .note: return s.state.content.layout == .paged && format == .pdf ? s.pages : [s.wholeRect]
        case .page(let i): return s.pages.indices.contains(i) ? [s.pages[i]] : []
        case .frame(let id): return s.state.content.frames.first { $0.id == id }.map { [$0.rect] } ?? []
        case .selection: return c.selection.bounds(in: s.state).map { [$0.insetBy(dx: -12, dy: -12)] } ?? []
        }
    }
    private struct Key: Equatable { var t: ExportTarget, f: ExportFormat, p: Bool, c: Bool, n: Bool, frames: [ExportFrame] }
    var body: some View {
        let note = c.session.content
        Panel(title: String(localized: "Esporta")) {
            Form {
                Section {
                    ZStack {
                        if let preview { Image(uiImage: preview).resizable().scaledToFit().background(clear && format == .png ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.white)).clipShape(.rect(cornerRadius: 6)) }
                        else if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) } else { ProgressView() }
                    }.frame(maxWidth: .infinity).frame(height: 200).accessibilityLabel("Anteprima")
                    if preview != nil, let problem { Label(problem, systemImage: "exclamationmark.triangle") }
                }
                Section {
                    Picker("Cosa", selection: $target) {
                        Text("Tutta la nota").tag(ExportTarget.note)
                        if !c.selection.isEmpty { Text("Selezione").tag(ExportTarget.selection) }
                        if note.layout == .paged { ForEach(note.pages.indices, id: \.self) { Text("Pagina \($0 + 1)").tag(ExportTarget.page($0)) } }
                        ForEach(note.frames) { Text($0.name).tag(ExportTarget.frame($0.id)) }
                    }
                    if case .frame(let id) = target, let f = note.frames.first(where: { $0.id == id }) {
                        TextField("Nome cornice", text: Binding(get: { f.name }, set: { var n = f; n.name = $0; c.store(n) }))
                        Button("Sistema la cornice", systemImage: "crop") { c.sheet = nil; c.edit(frame: f) }
                    }
                    Button("Nuova cornice", systemImage: "plus.viewfinder") { c.sheet = nil; c.newFrame() }.disabled(c.session.readOnly)
                }
                Section {
                    Picker("Formato", selection: $format) { ForEach(ExportFormat.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                    Toggle("Con la carta", isOn: $paper)
                    if format == .png { Toggle("Sfondo trasparente", isOn: $clear) }
                    if note.objects.contains(where: \.isTape) { Toggle("Con i nastri di studio", isOn: $tapes) }
                }
            }
            .toolbar { ToolbarItem(placement: .bottomBar) {
                if let file { ShareLink(item: file) { Label("Condividi", systemImage: "square.and.arrow.up") }.buttonStyle(.borderedProminent) } else { Button("Condividi") {}.disabled(true) }
            } }
        }
        .task(id: Key(t: target, f: format, p: paper, c: clear, n: tapes, frames: note.frames)) { await build() }
    }
    private func build() async {
        file = nil; problem = nil
        try? await Task.sleep(for: .milliseconds(250)); if Task.isCancelled { return }
        let snap = c.session.snapshot, rs = rects
        guard let first = rs.first, first.width > 0, first.height > 0 else { preview = nil; problem = String(localized: "Qui non c'è niente da esportare."); return }
        let clear = clear && format == .png
        preview = await NoteRenderer.image(snap, rect: first, scale: 900 / max(first.width, first.height), paper: paper && !clear, transparent: clear, tapes: tapes)
        if Task.isCancelled { return }
        do {
            let u = try await Exporter.file(snap, name: c.session.item.name, format: format, rects: rs, paper: paper && !clear, transparent: clear, tapes: tapes)
            if !Task.isCancelled { file = u }
        } catch { problem = String(localized: "Esportazione non riuscita. ") + error.localizedDescription }
    }
}

enum Exporter {
    static func data(_ s: NoteSnapshot, format: ExportFormat, rects: [CGRect], paper: Bool = true, transparent: Bool = false, tapes: Bool = true) async throws -> Data {
        if format == .pdf { return try await NoteRenderer.pdf(s, rects: rects, paper: paper, tapes: tapes) }
        guard let r = rects.first, let im = await NoteRenderer.image(s, rect: r, scale: 3, paper: paper, transparent: transparent, tapes: tapes),
              let d = format == .png ? im.pngData() : im.jpegData(compressionQuality: 0.92) else { throw CocoaError(.fileWriteUnknown) }
        return d
    }
    static func file(_ s: NoteSnapshot, name: String, format: ExportFormat, rects: [CGRect], paper: Bool = true, transparent: Bool = false, tapes: Bool = true) async throws -> URL {
        try temp(await data(s, format: format, rects: rects, paper: paper, transparent: transparent, tapes: tapes), name: name, ext: format.ext)
    }
    /// L'elemento intero: PDF per le note, Word per i documenti, l'originale per i file.
    static func whole(_ i: Item, _ p: Package) async throws -> Data {
        switch i.kind {
        case .document: let b = try p.content().blocks; return try await MainActor.run { try Docx.write(b) { try? p.data($0) } }
        case .file: guard let o = i.original else { throw PackageError.missing("original") }; return try p.data(o)
        default:
            let s = try NoteSnapshot(package: p, item: i)
            return try await NoteRenderer.pdf(s, rects: s.state.content.layout == .infinite ? [s.wholeRect] : s.pages)
        }
    }
    /// File da condividere, con il nome della nota; la cartella si svuota all'avvio.
    static let folder = FileManager.default.temporaryDirectory.appending(path: "Esporta")
    /// La sposta subito e la cancella in sottofondo, così l'app si apre anche se dentro c'è molto. Ciò che resta da un avvio interrotto va via al prossimo.
    @discardableResult static func clear(_ f: URL = folder) -> Task<Void, Never> {
        let old = f.appendingPathExtension("vecchia"), fm = FileManager.default
        try? fm.createDirectory(at: old, withIntermediateDirectories: true)
        try? fm.moveItem(at: f, to: old.appending(path: UUID().uuidString))
        // Via il contenuto e non la cartella, che un'altra chiamata può star usando.
        return Task.detached(priority: .utility) { for u in (try? FileManager.default.contentsOfDirectory(at: old, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: u) } }
    }
    static func temp(_ d: Data, name: String, ext: String) throws -> URL {
        let dir = folder.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let u = dir.appending(path: FileName.safe(name, ext: ext)); try d.write(to: u, options: .atomic); return u
    }
}
extension Item { var exportExtension: String { kind == .document ? "docx" : kind == .file ? ((original ?? "") as NSString).pathExtension : "pdf" } }
