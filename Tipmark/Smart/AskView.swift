import SwiftUI
import PencilKit

/// Domanda, riassunto o flashcard su un testo già scelto. Prima si vede cosa parte e per dove, poi si manda.
struct AskView: View {
    let hint: String
    let load: () async -> (text: String, image: Data?)
    var insert: ((String) -> Void)?
    var addCards: (([Flashcard]) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var task = AITask.ask
    @State private var provider = AIProvider.chosen
    @State private var question = ""
    @State private var text = ""
    @State private var image: Data?
    @State private var sendImage = true
    @State private var loading = true
    @State private var work: Task<Void, Never>?
    @State private var answer: String?
    @State private var cards: [Flashcard] = []
    @State private var error: String?
    @State private var problem: String?
    @State private var target = AITarget(.chosen)
    @State private var consent: AITarget?
    @FocusState private var asking: Bool

    private var picture: Data? { sendImage && (provider != .apple || AppleEngine.seesImages) ? image : nil }
    private var ready: Bool { !loading && problem == nil && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || picture != nil) && (task != .ask || !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
    private var done: Bool { answer != nil || !cards.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                if done { result } else { form }
            }
            .navigationTitle(done ? task.title : String(localized: "Chiedi all'AI")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Chiudi", systemImage: "xmark") { dismiss() } }
                if done { ToolbarItem(placement: .topBarTrailing) { Button("Nuova richiesta", systemImage: "arrow.counterclockwise") { answer = nil; cards = []; error = nil } } }
            }
            .onAppear { provider = .chosen; problem = provider.problem; target = AITarget(provider) }
        }
        .interactiveDismissDisabled(work != nil || done || !question.isEmpty)
        .task { guard loading else { return }; (text, image) = await load(); loading = false }
        .onDisappear { work?.cancel() }
        .aiConsent($consent) { _ in send() }
    }

    @ViewBuilder private var form: some View {
        Section {
            Picker("Cosa vuoi", selection: $task) { ForEach(AITask.allCases.filter { $0 != .cards || addCards != nil }) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            if task == .ask { TextField("La tua domanda", text: $question, axis: .vertical).lineLimit(1...5).focused($asking) }
        }.disabled(work != nil)
        Section {
            Picker("Risponde", selection: $provider) { ForEach(AIProvider.allCases) { Text($0.title).tag($0) } }
                .onChange(of: provider) { _, p in AIProvider.chosen = p; problem = p.problem; target = AITarget(p); error = nil }.disabled(work != nil)
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.callout) }
            NavigationLink("Impostazioni dell'AI") { AISettingsView() }.disabled(work != nil)
            Button { work == nil ? send() : work?.cancel() } label: {
                HStack { if work != nil { ProgressView().padding(.trailing, 4) }; Text(work != nil ? "Interrompi" : provider == .apple ? "Chiedi ad Apple" : "Invia a \(target.title)").fontWeight(.semibold) }.frame(maxWidth: .infinity)
            }.disabled(work == nil && !ready)
            if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.callout) }
        } footer: {
            Text(provider == .apple ? "Resta tutto su questo iPhone." : "Il contenuto qui sotto esce dall'iPhone e va a \(target.title)\(provider.model.isEmpty ? "" : String(localized: ", modello \(provider.model)")). L'eventuale costo è sul tuo account.")
        }
        Section {
            if loading { HStack { ProgressView(); Text("Leggo il testo…").foregroundStyle(.secondary) } } else {
                TextField(hint, text: $text, axis: .vertical).lineLimit(2...12).disabled(work != nil)
                if let image, let im = UIImage(data: image), provider != .apple || AppleEngine.seesImages {
                    Toggle("Anche l'immagine", isOn: $sendImage).disabled(work != nil)
                    if sendImage { Image(uiImage: im).resizable().scaledToFit().frame(maxHeight: 180).clipShape(.rect(cornerRadius: 8)).frame(maxWidth: .infinity).accessibilityLabel("Immagine della selezione") }
                }
            }
        } header: { Text("Cosa viene letto") } footer: { Text("Puoi correggere il testo prima di mandarlo: la nota non cambia.") }
    }

    @ViewBuilder private var result: some View {
        if let answer {
            Section { Text(answer).textSelection(.enabled) } footer: { Text("Scritto da \(target.title). Può contenere errori.") }
            Section {
                if let insert { Button("Inserisci", systemImage: "text.badge.plus") { insert(answer); dismiss() } }
                Button("Copia", systemImage: "document.on.document") { UIPasteboard.general.string = answer }
            }
        } else {
            Section { Button("Aggiungi \(cards.count) flashcard", systemImage: "plus.rectangle.on.rectangle") { addCards?(cards); dismiss() } }
            Section {
                ForEach(cards) { c in VStack(alignment: .leading, spacing: 4) { Text(c.front).fontWeight(.medium); Text(c.back).foregroundStyle(.secondary) }.accessibilityElement(children: .combine) }
                    .onDelete { cards.remove(atOffsets: $0) }
            } footer: { Text("Scorri una scheda verso sinistra per scartarla. Scritte da \(target.title): possono contenere errori.") }
        }
    }

    private func send() {
        asking = false; error = nil
        let engine: any AIEngine
        do { engine = try target.engine() } catch AIError.notAllowed { consent = target; return } catch {
            self.error = error.localizedDescription; problem = provider.problem; target = AITarget(provider); return
        }
        let r = task.request(question, text: text, image: picture), kind = task
        work = Task {
            defer { work = nil }
            do {
                let t = try await engine.answer(r); try Task.checkCancellation()
                if kind == .cards { cards = try AITask.cards(in: t) } else { answer = t }
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}

extension View {
    /// Chiede una volta per servizio se può ricevere gli appunti, dicendo cosa parte e chi lo riceve.
    func aiConsent(_ target: Binding<AITarget?>, then: @escaping (AITarget) -> Void) -> some View {
        alert("Mandare i tuoi appunti a \(target.wrappedValue?.title ?? "")?", isPresented: Binding(get: { target.wrappedValue != nil }, set: { if !$0 { target.wrappedValue = nil } }), presenting: target.wrappedValue) { t in
            Button("Permetti e invia") { t.allow(); then(t) }
            Button("Annulla", role: .cancel) {}
        } message: { t in
            Text("Per rispondere, \(t.title) riceve la tua domanda, il testo letto dalla selezione o da tutta la nota e, se c'è, l'immagine della selezione.\(t.isPlain ? String(localized: " Il collegamento non è cifrato: chi è sulla stessa rete può leggere tutto.") : "") Il permesso vale anche per le prossime richieste a questo servizio. Lo togli quando vuoi in Impostazioni, AI.")
        }
    }
}

struct AISettingsView: View {
    @State private var provider = AIProvider.chosen
    var body: some View {
        Form {
            Section {
                Picker("Di solito risponde", selection: $provider) { ForEach(AIProvider.allCases) { Text($0.title).tag($0) } }.onChange(of: provider) { _, p in AIProvider.chosen = p }
            } footer: { Text(AppleEngine.missing() ?? String(localized: "Il modello di Apple è pronto: gratuito e tutto sull'iPhone.")) }
            ServiceSection(provider: .anthropic, note: String(localized: "Testo e immagini che mandi vanno ai server di Anthropic. Con i modelli Opus le richieste vengono conservate per 30 giorni."))
            ServiceSection(provider: .openai, note: String(localized: "Con un indirizzo diverso puoi usare un altro servizio compatibile, o un modello su un computer di casa (per esempio http://192.168.1.20:11434/v1). Ogni indirizzo ha la sua chiave."))
        }.navigationTitle("AI").navigationBarTitleDisplayMode(.inline)
    }
}

private struct ServiceSection: View {
    let provider: AIProvider, note: String
    @State private var address = AIProvider.address
    @State private var key = ""
    @State private var model = ""
    @State private var hasKey = false
    @State private var allowed = false
    @State private var others: [String] = []
    @State private var found: [String] = []
    @State private var status: (ok: Bool, text: String)?
    @State private var checking = false

    var body: some View {
        Section {
            if provider == .openai {
                LabeledContent("Indirizzo") { TextField("Indirizzo", text: $address, prompt: Text(OpenAIEngine.home)).keyboardType(.URL).textContentType(.URL).multilineTextAlignment(.trailing).onSubmit(saveAddress) }
                if address != AIProvider.address { Button("Usa questo indirizzo", action: saveAddress) }
                if AIProvider.address != OpenAIEngine.home { Button("Torna a OpenAI") { address = OpenAIEngine.home; saveAddress() } }
            }
            if hasKey { LabeledContent("Chiave") { Button("Togli", role: .destructive) { store(nil) } } } else {
                SecureField("Chiave API", text: $key).onSubmit { store(key) }
                if !key.isEmpty { Button("Salva la chiave") { store(key) } }
            }
            if allowed { LabeledContent("Può ricevere i tuoi appunti") { Button("Togli il permesso", role: .destructive) { provider.allowed = false; refresh() } } }
            HStack {
                Text("Modello")
                TextField("Modello", text: $model).multilineTextAlignment(.trailing).onChange(of: model) { _, m in provider.model = m }
                let all = found.isEmpty ? provider.suggested : found
                if !all.isEmpty { Menu("Scegli un modello", systemImage: "chevron.up.chevron.down") { ForEach(all, id: \.self) { m in Button(m) { model = m } } }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44) }
            }
            Button { check() } label: { HStack { Text("Prova il collegamento"); if checking { Spacer(); ProgressView() } } }.disabled(checking)
            if provider == .openai {
                ForEach(others, id: \.self) { a in
                    let name = String(a.dropFirst("openai:".count)).replacing(#/:0$/#, with: "")
                    LabeledContent { Button("Dimentica", role: .destructive) { forget(a) }.accessibilityLabel("Dimentica \(name)") } label: { Text(name); Text("Ha ancora il permesso o una chiave") }
                }
            }
            if let status { Label(status.text, systemImage: status.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(status.ok ? .green : .red).font(.callout) }
        } header: { Text(provider == .openai ? String(localized: "OpenAI o compatibile") : provider.title) } footer: { Text(note + String(localized: " La chiave resta nel portachiavi di questo iPhone.")) }
        .autocorrectionDisabled().textInputAutocapitalization(.never)
        .onAppear(perform: refresh)
    }
    private func refresh() { hasKey = Keychain.has(provider.account); allowed = provider.allowed; model = provider.model; found = []; others = AIProvider.others }
    private func forget(_ account: String) { do { try AIProvider.forget(account); status = nil } catch { status = (false, error.localizedDescription) }; others = AIProvider.others }
    private func store(_ k: String?) {
        do { try Keychain.set(k, for: provider.account); key = ""; status = nil; refresh() } catch { status = (false, error.localizedDescription) }
    }
    private func saveAddress() {
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = OpenAIEngine.url(a.isEmpty ? OpenAIEngine.home : a) else { status = (false, String(localized: "Indirizzo non valido. Serve https://, oppure http:// solo per un computer della rete di casa.")); return }
        address = u.absoluteString; AIProvider.address = address; status = nil; key = ""; refresh()
    }
    /// Chiede solo l'elenco dei modelli: non costa nulla.
    private func check() {
        checking = true; status = nil; let account = provider.account
        Task {
            defer { checking = false }
            do {
                let m = try await provider.models(); guard account == provider.account else { return }
                found = m; status = model.isEmpty ? (true, String(localized: "Funziona. Ora scegli il modello dall'elenco qui sopra.")) : m.isEmpty || m.contains(model) ? (true, String(localized: "Funziona.")) : (false, String(localized: "Il collegamento funziona, ma il modello «\(model)» non è tra quelli disponibili: sceglilo dall'elenco."))
            } catch { status = (false, error.localizedDescription) }
        }
    }
}

extension CanvasController {
    /// Testo di ciò che è selezionato, scrittura a mano compresa.
    func selectedText() async -> String {
        let p = selection.pick(session.state)
        var t = p.objects.flatMap(\.texts).filter { !$0.isEmpty }
        for l in session.content.layers { if let s = p.strokes[l.id] { let w = await Handwriting.text(PKDrawing(strokes: s)); if !w.isEmpty { t.append(w) } } }
        return t.joined(separator: "\n")
    }
    /// Con una selezione solo quella, altrimenti tutta la nota (senza immagine: sarebbe illeggibile).
    func askable(_ whole: Bool) async -> (text: String, image: Data?) {
        if whole { return (await NoteText(session.snapshot, original: session.item.original).rows().map(\.text).joined(separator: "\n"), nil) }
        let r = selection.bounds(in: session.state) ?? .zero, side = max(r.width, r.height) + 16
        let im = picture(of: selection, scale: min(2, 1568 / side)).map { im in
            let f = UIGraphicsImageRendererFormat(); f.scale = im.scale; f.opaque = true
            return UIGraphicsImageRenderer(size: im.size, format: f).pngData { c in UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: im.size)); im.draw(at: .zero) }
        }
        return (await selectedText(), im)
    }
}
