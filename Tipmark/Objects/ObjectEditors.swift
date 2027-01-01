import SwiftUI
import UIKit
import AVKit

/// Casella di testo aperta: sta sopra la tela e ne segue zoom e rotazione.
@MainActor final class TextEditorOverlay: NSObject, UITextViewDelegate {
    let id: UUID, view = UITextView()
    var style: TextStyle { didSet { apply() } }
    var changed: (() -> Void)?, stored = false
    /// Solo nei nodi: Invio passa al nodo successivo invece di andare a capo, Tab scende di un livello.
    var next: ((_ deeper: Bool) -> Void)?
    private unowned let stage: LayerStage
    private var frame: CGRect, angle: Double
    init(_ o: CanvasObject, text: String, style: TextStyle, stage: LayerStage) {
        id = o.id; frame = o.frame; angle = o.rotation; self.style = style; self.stage = stage
        super.init()
        view.text = text; view.backgroundColor = .clear; view.isScrollEnabled = false; view.delegate = self
        view.textContainer.lineFragmentPadding = 0; view.layer.cornerRadius = 6; view.layer.borderWidth = 1.5
        view.accessibilityLabel = String(localized: "Casella di testo")
        stage.addSubview(view); apply(); view.becomeFirstResponder()
    }
    func textView(_ v: UITextView, shouldChangeTextIn r: NSRange, replacementText t: String) -> Bool {
        guard let next, t == "\n" || t == "\t" else { return true }
        next(t == "\t"); return false
    }
    private func apply() { textViewDidChange(view) }
    func textViewDidChange(_ v: UITextView) {
        frame.size.height = ObjectRenderer.textSize(v.text, style, width: frame.width).height
        follow(); changed?()
    }
    /// Il testo si compone alla dimensione vera sullo schermo, così resta nitido.
    func follow() {
        let z = stage.zoom; var s = style; s.size *= z
        let a = ObjectRenderer.text(" ", s, ink: style.background != nil ? .black : .label).attributes(at: 0, effectiveRange: nil)
        let sel = view.selectedRange, t = view.text ?? ""
        if view.markedTextRange == nil { view.attributedText = NSAttributedString(string: t, attributes: a); view.selectedRange = sel }
        view.typingAttributes = a
        view.backgroundColor = UIColor(hex: style.background) ?? .clear
        view.layer.borderColor = stage.tintColor.cgColor
        let p = ObjectRenderer.padding * z
        view.textContainerInset = UIEdgeInsets(top: p, left: p, bottom: p, right: p)
        view.transform = .identity
        view.bounds = CGRect(x: 0, y: 0, width: frame.width * z, height: frame.height * z)
        view.center = stage.fromContent(frame.mid); view.transform = CGAffineTransform(rotationAngle: angle + stage.rotation)
    }
}

extension CanvasController {
    /// Secondo tocco su un oggetto già scelto. Falso se non c'è nulla da aprire.
    func open(_ o: CanvasObject) -> Bool {
        switch o.kind {
        case .text: beginEditing(o.id)
        case .table: sheet = .table(o.id)
        case .latex: sheet = .latex(o.id)
        case .link(let l): if Links.isWeb(l.url) { UIApplication.shared.open(l.url) }
        case .audio: play(o.id)
        case .video: sheet = .video(o.id)
        default: return false
        }
        return true
    }
    func object(_ id: UUID) -> CanvasObject? { session.content.objects.first { $0.id == id } }

    // MARK: testo
    func insertText(_ t: String = "", at p: CGPoint? = nil, edit: Bool = true) {
        let style = TextStyle(), w = min(stage.visibleRect.width * 0.6, 420), s = ObjectRenderer.textSize(t, style, width: w)
        guard let o = insert(.text(t, style), size: CGSize(width: w, height: s.height), at: p, name: String(localized: "Testo")) else { return }
        if edit { beginEditing(o.id) }
    }
    func beginEditing(_ id: UUID) {
        guard editor == nil, !session.readOnly, let o = object(id), case .text(let t, let s) = o.kind else { return }
        select(Selection())
        stage.chrome.lifted = [id]; stage.refreshObjects()
        var open = o
        if o.node != nil {
            // Il nodo si scrive alla larghezza piena, dalla parte da cui cresce.
            let w = CanvasObject.nodeWidth(s), up = MapLayout.parents(session.content.objects)[id].flatMap(object)
            open.frame.origin.x = up.map { $0.frame.midX <= o.frame.midX ? o.frame.minX : o.frame.maxX - w } ?? o.frame.midX - w / 2; open.frame.size.width = w
        }
        let e = TextEditorOverlay(open, text: t, style: s, stage: stage)
        editor = e; editingText = s; editedNode = o.node == nil ? nil : id
        if o.node != nil { e.next = { [weak self, weak e] deeper in if e?.view.text.isEmpty != false { self?.endEditing() } else if deeper { self?.addBranch(to: id) } else { self?.addNext(after: id) } } }
        editor?.changed = { [weak self] in self?.typed() }
    }
    /// Mentre si scrive il testo passa nella nota ogni mezzo secondo: una chiusura forzata non lo perde.
    private func typed() {
        guard typing == nil else { return }
        typing = Task { [weak self] in try? await Task.sleep(for: .seconds(0.5)); guard !Task.isCancelled else { return }; self?.typing = nil; self?.storeText() }
    }
    /// Un solo passo di annulla per tutta la scrittura.
    func storeText() {
        guard let e = editor, let o = object(e.id), case .text(let t, let s) = o.kind else { return }
        let text = e.view.text ?? "", style = e.style
        guard t != text || s != style else { return }
        let put = { (s: inout NoteState) in
            guard let i = s.content.objects.firstIndex(where: { $0.id == e.id }) else { return }
            s.content.objects[i].kind = .text(text, style); s.content.objects[i].fitHeight()
            if o.node != nil { MapLayout.arrange(&s, around: o.id) }
        }
        if e.stored { session.quiet(all: put) } else { e.stored = true; session.edit(String(localized: "Testo"), put) }
    }
    func restyle(_ s: TextStyle) { editingText = s; editor?.style = s }
    func endEditing() {
        guard let e = editor else { return }
        typing?.cancel(); typing = nil; storeText()
        let empty = e.view.text.isEmpty
        editor = nil; editingText = nil; editedNode = nil
        e.view.removeFromSuperview(); stage.chrome.lifted = []
        stage.becomeFirstResponder()
        if empty, object(e.id) != nil { session.edit(String(localized: "Elimina testo")) { Selection(objects: [e.id]).delete(from: &$0) } }
        stage.refreshObjects()
    }
    // MARK: tabelle e formule
    static func tableSize(_ rows: [[String]]) -> CGSize { CGSize(width: max(CGFloat(rows.map(\.count).max() ?? 1) * 130, 120), height: CGFloat(rows.count) * 40) }
    func saveTable(_ id: UUID, _ rows: [[String]]) {
        session.edit(String(localized: "Tabella")) { s in
            guard let i = s.content.objects.firstIndex(where: { $0.id == id }), case .table(let old) = s.content.objects[i].kind, old != rows else { return }
            let a = Self.tableSize(old), b = Self.tableSize(rows), f = s.content.objects[i].frame
            s.content.objects[i].kind = .table(rows)
            s.content.objects[i].frame.size = CGSize(width: f.width * b.width / a.width, height: f.height * b.height / a.height)
        }
    }
    func saveLatex(_ id: UUID?, _ t: String) {
        guard let im = ObjectRenderer.latex(t, size: 32, color: .black) else { return }
        guard let id else { insert(.latex(t, size: 32), size: CGSize(width: im.size.width + 16, height: im.size.height + 16), name: String(localized: "Formula")); return }
        session.edit(String(localized: "Formula")) { s in
            guard let i = s.content.objects.firstIndex(where: { $0.id == id }), case .latex(let was, let size) = s.content.objects[i].kind, was != t,
                  let old = ObjectRenderer.latex(was, size: 32, color: .black) else { return }
            let k = s.content.objects[i].frame.height / (old.size.height + 16)
            s.content.objects[i].kind = .latex(t, size: size)
            s.content.objects[i].frame.size = CGSize(width: (im.size.width + 16) * k, height: (im.size.height + 16) * k)
        }
    }
}

struct TableEditor: View {
    @State var rows: [[String]]
    @State private var changed = false
    var save: ([[String]]) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(rows.indices, id: \.self) { r in
                        GridRow { ForEach(rows[r].indices, id: \.self) { c in
                            TextField("Cella", text: $rows[r][c], axis: .vertical).textFieldStyle(.roundedBorder).frame(width: 130).fontWeight(r == 0 ? .semibold : .regular)
                                .accessibilityLabel("Riga \(r + 1), colonna \(c + 1)")
                        } }
                    }
                }.padding()
            }
            .onChange(of: rows) { changed = true }.interactiveDismissDisabled(changed)
            .navigationTitle("Tabella").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Fine") { save(rows); dismiss() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Stepper("Righe: \(rows.count)", value: Binding(get: { rows.count }, set: { n in
                        if n > rows.count { rows.append(Array(repeating: "", count: rows[0].count)) } else { rows.removeLast() } }), in: 1...60)
                    Stepper("Colonne: \(rows[0].count)", value: Binding(get: { rows[0].count }, set: { n in
                        for i in rows.indices { if n > rows[i].count { rows[i].append("") } else { rows[i].removeLast() } } }), in: 1...20)
                }
            }
        }
    }
}

struct LatexEditor: View {
    @State var text: String
    @State private var changed = false
    var save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    private static let samples = [(String(localized: "Frazione"), #"\frac{a}{b}"#), (String(localized: "Radice"), #"\sqrt{x}"#), (String(localized: "Potenza"), "x^{2}"), (String(localized: "Indice"), "x_{1}"), (String(localized: "Somma"), #"\sum_{i=1}^{n}"#), (String(localized: "Integrale"), #"\int_{a}^{b}"#), (String(localized: "Pi greco"), #"\pi"#), (String(localized: "Matrice"), #"\begin{pmatrix}a&b\\c&d\end{pmatrix}"#)]
    var body: some View {
        let problem = text.isEmpty ? nil : ObjectRenderer.latexError(text)
        NavigationStack {
            Form {
                Section("Anteprima") {
                    if let im = ObjectRenderer.latex(text, size: 32, color: .label), !text.isEmpty { Image(uiImage: im).frame(maxWidth: .infinity, minHeight: 70).accessibilityLabel("Formula: \(text)") }
                    else { Text(problem ?? String(localized: "Scrivi una formula qui sotto")).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 70) }
                }
                Section("LaTeX") {
                    TextField(#"\frac{a}{b}"#, text: $text, axis: .vertical).font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                    ScrollView(.horizontal, showsIndicators: false) { HStack { ForEach(Self.samples, id: \.0) { s in Button(s.0) { text += s.1 }.buttonStyle(.bordered) } } }
                }
            }
            .onChange(of: text) { changed = true }.interactiveDismissDisabled(changed)
            .navigationTitle("Formula").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Fine") { save(text); dismiss() }.disabled(text.isEmpty || problem != nil) }
            }
        }
    }
}

struct LinkEditor: View {
    @State private var text = ""
    var note = String(localized: "Titolo e immagine si scaricano dalla pagina.")
    var save: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Bool
    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("https://", text: $text).focused($focus).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled() } footer: {
                    Text(text.isEmpty || Links.url(text) != nil ? note : String(localized: "Serve un indirizzo web, per esempio esempio.it"))
                }
            }
            .navigationTitle("Link").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Aggiungi") { if let u = Links.url(text) { save(u); dismiss() } }.disabled(Links.url(text) == nil) }
            }
        }
        .onAppear { focus = true }
        .presentationDetents([.medium])
    }
}

/// Barra di stile sopra la tastiera, mentre si scrive in una casella.
struct TextStyleBar: View {
    var style: TextStyle, change: (TextStyle) -> Void, branch: (() -> Void)?, done: () -> Void
    private func set(_ f: (inout TextStyle) -> Void) { var s = style; f(&s); change(s) }
    var body: some View {
        HStack(spacing: 4) {
            Button { set { $0.size = max(8, $0.size - 2) } } label: { Image(systemName: "textformat.size.smaller") }.accessibilityLabel("Più piccolo")
            Text("\(Int(style.size.rounded()))").monospacedDigit().frame(minWidth: 28)
            Button { set { $0.size = min(200, $0.size + 2) } } label: { Image(systemName: "textformat.size.larger") }.accessibilityLabel("Più grande")
            Toggle(isOn: Binding(get: { style.bold }, set: { v in set { $0.bold = v } })) { Image(systemName: "bold") }.accessibilityLabel("Grassetto")
            Toggle(isOn: Binding(get: { style.italic }, set: { v in set { $0.italic = v } })) { Image(systemName: "italic") }.accessibilityLabel("Corsivo")
            Button { set { $0.alignment = ($0.alignment + 1) % 3 } } label: { Image(systemName: ["text.alignleft", "text.aligncenter", "text.alignright"][min(max(style.alignment, 0), 2)]) }.accessibilityLabel("Allineamento")
            Menu {
                Picker("Colore", selection: Binding(get: { style.color }, set: { v in set { $0.color = v } })) { Text("Automatico").tag(String?.none); ForEach(Palette.colors, id: \.hex) { Text($0.name).tag(Optional($0.hex)) } }
                Picker("Sfondo", selection: Binding(get: { style.background }, set: { v in set { $0.background = v } })) { Text("Nessuno").tag(String?.none); ForEach(Palette.papers.dropLast(), id: \.hex) { Text($0.name).tag(Optional($0.hex)) }; ForEach(Palette.colors, id: \.hex) { Text($0.name).tag(Optional($0.hex)) } }.pickerStyle(.menu)
            } label: { Image(systemName: "paintpalette") }.accessibilityLabel("Colori")
            if let branch { Button(action: branch) { Image(systemName: "arrow.turn.down.right") }.accessibilityLabel("Aggiungi un ramo") }
            Button("Fine", action: done).fontWeight(.semibold)
        }
        .toggleStyle(.button).buttonStyle(.borderless).padding(.horizontal, 12).frame(minHeight: 44).glassEffect()
    }
}
