import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Panel(title: String(localized: "Impostazioni")) {
            Form {
                NavigationLink { CloudSettings(cloud: app.cloud) } label: { LabeledContent { Text(app.cloud.active ? "Attivo" : "Spento") } label: { Label("iCloud", systemImage: "icloud") } }
                NavigationLink { BackupSettings(backup: app.backup) } label: { LabeledContent { Text(app.backup.failure != nil ? "Non riuscito" : app.backup.place == nil ? "Spento" : "Ogni giorno") } label: { Label("Backup", systemImage: "externaldrive") } }
                Section {
                    Toggle(isOn: Binding(get: { app.lock.enabled }, set: { on in Task { app.lock.failure = nil; await app.lock.set(enabled: on) } })) { Label("Blocca con \(AppLock.method.name)", systemImage: AppLock.method.symbol) }
                } footer: { Text(app.lock.failure ?? String(localized: "Tipmark si apre solo dopo averti riconosciuto. Per bloccare una sola cartella tienila premuta e scegli Blocca. Il blocco protegge l'accesso dall'app: non cifra le note, e nei backup restano leggibili.")) }
                NavigationLink { AISettingsView() } label: { Label("AI", systemImage: "sparkles") }
                NavigationLink { LinksSettings() } label: { Label("Collegamenti", systemImage: "link") }
                NavigationLink { PrivacyView() } label: { Label("Privacy", systemImage: "hand.raised") }
            }
        }
    }
}

/// L'informativa è PRIVACY.md (PRIVACY.en.md in inglese), la stessa da pubblicare sul web: ogni titolo diventa una sezione.
struct PrivacyView: View {
    static let parts: [(title: String, text: String)] = {
        let s = Bundle.main.url(forResource: Bundle.main.preferredLocalizations.first == "it" ? "PRIVACY" : "PRIVACY.en", withExtension: "md").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        return s.components(separatedBy: "\n## ").dropFirst().map { p in
            let l = p.split(separator: "\n", maxSplits: 1)
            return (String(l.first ?? ""), (l.count > 1 ? String(l[1]) : "").trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }()
    var body: some View {
        Form { ForEach(Self.parts, id: \.title) { p in Section(p.title) { Text(.init(p.text)).textSelection(.enabled) } } }
            .navigationTitle("Privacy").navigationBarTitleDisplayMode(.inline)
    }
}

private struct CloudSettings: View {
    let cloud: CloudSync
    /// L'interruttore si muove subito, anche se la prima copia dura un po'.
    @State private var wanted = false
    var body: some View {
        Form {
            Section {
                Toggle("Sincronizza con iCloud", isOn: Binding(get: { cloud.active || wanted }, set: { on in
                    if on { wanted = true; Task { await cloud.enable(); wanted = false } } else { cloud.disable() }
                })).disabled(cloud.working)
            } footer: { Text("Le note restano sempre sul telefono; iCloud ne tiene una copia uguale. Se spegni, la copia in iCloud resta dov'è e puoi eliminarla dalle Impostazioni dell'iPhone. Se la stessa nota cambia su due dispositivi si conservano tutte e due le versioni.") }
            if cloud.active || cloud.working || cloud.failure != nil {
                Section("Stato") {
                    if cloud.working { HStack { ProgressView(); Text("Allineo le note…").padding(.leading, 6) } }
                    else if let f = cloud.failure { Label(f, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    else if let d = cloud.last { LabeledContent("Ultima volta", value: d.formatted(date: .abbreviated, time: .shortened)) }
                    if cloud.report.arriving > 0 { LabeledContent("In arrivo da iCloud", value: cloud.report.arriving.formatted()) }
                    if cloud.report.conflicts > 0 { LabeledContent("Copie in conflitto", value: cloud.report.conflicts.formatted()) }
                    if cloud.report.skipped > 0 { Text("\(cloud.report.skipped) elementi vengono da una versione più recente di Tipmark o non si leggono: non li ho toccati.").font(.footnote).foregroundStyle(.secondary) }
                    if cloud.active { Button("Sincronizza ora") { Task { await cloud.now() } }.disabled(cloud.working) }
                }
            }
        }.navigationTitle("iCloud").navigationBarTitleDisplayMode(.inline)
    }
}

private struct BackupSettings: View {
    let backup: Backup
    @Environment(AppModel.self) private var app
    @State private var choosing = false
    @State private var chosen: BackupJob.Saved?
    @State private var done: String?
    @State private var file: URL?
    @State private var opening = false
    var body: some View {
        Form {
            Section {
                if let p = backup.place { LabeledContent("Cartella", value: p) }
                Button(backup.place == nil ? "Scegli una cartella…" : "Cambia cartella…") { app.allow(String(localized: "Scegli la cartella del backup")) { choosing = true } }.disabled(backup.working)
                if backup.place != nil { Button("Disattiva", role: .destructive) { backup.stop() }.disabled(backup.working) }
            } footer: { Text("Una volta al giorno, quando apri Tipmark, copio qui tutta la libreria: le note anche in PDF, i documenti anche in Word. Restano gli ultimi 7 giorni, quindi può servire fino a sette volte lo spazio della libreria. Le chiavi dell'AI non ci sono.") }
            Section { Label("Le note nelle cartelle bloccate nel backup si leggono come tutte le altre. Scegli una cartella che vedi solo tu.", systemImage: "lock.open").font(.callout) }
            Section {
                Button("Crea un file di backup") { app.allow(String(localized: "Fai un backup")) { file = await backup.file() } }.disabled(backup.working)
                if let file { ShareLink(item: file) { Label("Salva o condividi il file", systemImage: "square.and.arrow.up") } }
                Button("Ripristina da un file…") { app.allow(String(localized: "Ripristina un backup")) { opening = true } }.disabled(backup.working)
                    .fileImporter(isPresented: $opening, allowedContentTypes: [.zip]) { if case .success(let u) = $0 { Task { if let r = await backup.restore(file: u) { done = r.spoken } } } }
                if backup.place == nil {
                    if backup.working { HStack { ProgressView(); Text("Lavoro sul backup…").padding(.leading, 6) } }
                    else if let f = backup.failure { Label(f, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                }
            } footer: { Text("Un solo file con tutta la libreria, da mettere dove vuoi: scegli tu la destinazione nel foglio di condivisione. Il ripristino aggiunge ciò che manca e non sostituisce niente.") }
            if backup.place != nil {
                Section("Stato") {
                    if backup.working { HStack { ProgressView(); Text("Lavoro sul backup…").padding(.leading, 6) } }
                    else {
                        if let f = backup.failure { Label(f, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                        if let d = backup.last { LabeledContent("Ultimo riuscito", value: d.formatted(date: .abbreviated, time: .shortened)) }
                        if backup.damaged > 0 { Text("\(backup.damaged) elementi non si leggono: li ho copiati così come sono.").font(.footnote).foregroundStyle(.secondary) }
                    }
                    Button("Fai un backup ora") { app.allow(String(localized: "Fai un backup")) { await backup.now() } }.disabled(backup.working)
                }
                if !backup.saved.isEmpty {
                    Section {
                        ForEach(backup.saved) { s in Button(s.date.formatted(date: .complete, time: .shortened)) { chosen = s }.disabled(backup.working) }
                    } header: { Text("Ripristina") } footer: { Text("Il ripristino aggiunge ciò che manca. Se una nota è cambiata dopo il backup, la tua resta com'è e quella del backup arriva come copia.") }
                }
            }
        }
        .navigationTitle("Backup").navigationBarTitleDisplayMode(.inline)
        .onAppear { backup.refresh() }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { if case .success(let u) = $0 { backup.choose(u) } }
        .alert("Ripristinare questo backup?", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }), presenting: chosen) { s in
            Button("Ripristina") { app.allow(String(localized: "Ripristina un backup")) { if let r = await backup.restore(s) { done = r.spoken } } }
            Button("Annulla", role: .cancel) {}
        } message: { _ in Text("Non cancello e non sostituisco niente.") }
        .alert("Ripristino finito", isPresented: Binding(get: { done != nil }, set: { if !$0 { done = nil } })) { Button("OK") {} } message: { Text(done ?? "") }
    }
}
extension BackupJob.Restored {
    var spoken: String { String(localized: "Aggiunti: \(added). Copie accanto alle note cambiate: \(copies). Già presenti: \(same).") + (failed > 0 ? String(localized: " Non leggibili: \(failed).") : "") }
}
