import SwiftUI

/// Ricerca dentro la nota aperta.
@MainActor @Observable final class Finder {
    var query: String
    private(set) var found: [CGRect] = []
    private(set) var index = 0
    private(set) var busy = false
    private unowned let c: CanvasController
    private var text: NoteText?
    private var revision: [UUID: Int] = [:]
    init(_ c: CanvasController, query: String) { self.c = c; self.query = query }

    func run(near r: CGRect? = nil) async {
        busy = true; defer { busy = false }
        let s = c.session
        if text == nil || revision != s.state.revision || text?.snapshot.state.content != s.content { text = NoteText(s.snapshot, original: s.item.original); revision = s.state.revision }
        guard var t = text else { return }
        let l = await t.find(query)
        guard !Task.isCancelled else { return }
        text = t; found = l; c.stage.chrome.highlight = l
        index = r.flatMap { r in l.firstIndex { $0.intersects(r) } } ?? 0
        show(); if l.isEmpty, let r { look(at: r) }
    }
    func step(_ d: Int) { guard !found.isEmpty else { return }; index = (index + d + found.count) % found.count; show() }
    private func show() { c.stage.chrome.current = found.indices.contains(index) ? found[index] : nil; if found.indices.contains(index) { look(at: found[index]) } }
    private func look(at r: CGRect) {
        let v = c.stage.bounds.size, fit = min(v.width * 0.8 / max(r.width, 1), v.height * 0.6 / max(r.height, 1))
        c.stage.go(to: r.mid, zoom: min(max(c.stage.zoom, 0.8), max(fit, LayerStage.zooms.lowerBound)), animated: !UIAccessibility.isReduceMotionEnabled)
    }
}
extension CanvasController {
    func startFinding(_ q: String = "", near r: CGRect? = nil) {
        select(Selection()); stopFrame(); showTools(false)
        let f = Finder(self, query: q); finder = f
        if !q.isEmpty { Task { await f.run(near: r) } }
    }
    func stopFinding() { finder = nil; stage.chrome.highlight = []; stage.chrome.current = nil; showTools(true) }
}

struct FindBar: View {
    let c: CanvasController
    @Bindable var f: Finder
    @State private var last = ""
    @FocusState private var focus: Bool
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Cerca nella nota", text: $f.query).focused($focus).submitLabel(.search).autocorrectionDisabled().onSubmit { f.step(1) }
            Group { if f.busy { ProgressView() } else if !f.query.isEmpty { Text(f.found.isEmpty ? "Nessuno" : "\(f.index + 1) di \(f.found.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary) } }
                .announces(f.busy || f.query.isEmpty ? nil : f.found.isEmpty ? String(localized: "Nessun risultato") : String(localized: "Risultato \(f.index + 1) di \(f.found.count)"))
            Group {
                Button("Precedente", systemImage: "chevron.up") { f.step(-1) }.disabled(f.found.isEmpty)
                Button("Successivo", systemImage: "chevron.down") { f.step(1) }.disabled(f.found.isEmpty)
                Button("Chiudi ricerca", systemImage: "xmark") { c.stopFinding() }
            }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
        }
        .padding(.leading, 16).padding(.trailing, 6).frame(maxWidth: 520, minHeight: 48).glassEffect().padding(.horizontal)
        .onAppear { last = f.query; focus = f.query.isEmpty }
        .task(id: f.query) {
            guard f.query != last else { return }
            try? await Task.sleep(for: .milliseconds(300)); guard !Task.isCancelled else { return }
            last = f.query; await f.run()
        }
    }
}

extension View {
    /// VoiceOver legge gli avvisi che compaiono senza che il dito ci passi sopra.
    func announces(_ message: String?) -> some View { onChange(of: message) { if let message { AccessibilityNotification.Announcement(message).post() } } }
}
