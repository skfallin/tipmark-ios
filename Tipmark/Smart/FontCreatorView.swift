import SwiftUI
import PencilKit

/// Si ricalca ogni carattere una volta, uno dopo l'altro; un carattere si può rifare quando si vuole.
struct FontCreatorView: View {
    let root: URL
    @State private var font: PersonalFont?
    @State private var current: Character = "a"
    @State private var problem: String?
    @State private var changed = false
    @State private var cleared = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    private func done(_ c: Character) -> Bool { font?.glyphs[c]?.contains { !$0.strokes.isEmpty } == true }
    private func save() {
        guard changed, let font else { return }
        do { try font.save(root); changed = false; problem = nil } catch { problem = String(localized: "Il font non è stato salvato: \(error.localizedDescription)") }
    }
    private func go(_ c: Character) { save(); current = c }
    private func step(_ d: Int) {
        let i = (PersonalFont.all.firstIndex(of: current) ?? 0) + d
        if PersonalFont.all.indices.contains(i) { go(PersonalFont.all[i]) }
    }
    /// Un carattere si scrive una volta. Le altre versioni già fatte restano, finché non si cancella.
    private func set(_ d: PKDrawing) {
        font?.glyphs[current] = [d] + (font?.glyphs[current]?.filter { !$0.strokes.isEmpty }.dropFirst() ?? []); changed = true
    }
    private func clear() { font?.glyphs[current] = nil; changed = true; cleared += 1 }

    var body: some View {
        NavigationStack {
            Group {
                if font != nil { content } else { ContentUnavailableView("Il font non si apre", systemImage: "exclamationmark.triangle", description: Text(problem ?? "")) }
            }
            .navigationTitle("Il mio font").navigationBarTitleDisplayMode(.inline)
            .toolbar { if problem != nil { ToolbarItem(placement: .cancellationAction) { Button("Chiudi senza salvare") { dismiss() } } }; ToolbarItem(placement: .confirmationAction) { Button("Fine", systemImage: "checkmark") { save(); if !changed { dismiss() } } } }
        }
        .onAppear {
            guard font == nil else { return }
            do { let f = try PersonalFont.load(root); font = f; current = PersonalFont.all.first { f.glyphs[$0] == nil } ?? "a" } catch { problem = error.localizedDescription }
        }
        .onDisappear(perform: save)
        .onChange(of: phase) { if phase != .active { save() } }
        .presentationDetents([.large]).presentationDragIndicator(.hidden).interactiveDismissDisabled()
    }
    private var content: some View {
        let count = PersonalFont.all.count(where: done)
        return VStack(spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Ricalca «\(String(current))»").font(.title2.bold())
                Spacer()
                Text("\(count) di \(PersonalFont.all.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary).accessibilityLabel("\(count) caratteri scritti su \(PersonalFont.all.count)")
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.red) }
            GlyphPad(glyph: font?.glyphs[current]?.first { !$0.strokes.isEmpty } ?? PKDrawing(), letter: current, changed: set)
                .id("\(current)-\(cleared)")
                .aspectRatio(1, contentMode: .fit).frame(maxWidth: 420, maxHeight: 420).frame(minHeight: 180)
                .clipShape(.rect(cornerRadius: 18)).overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.separator) }
                .accessibilityElement().accessibilityLabel("Quadretto per \(String(current))").accessibilityValue(done(current) ? "Scritto" : "Da scrivere").accessibilityAddTraits(.allowsDirectInteraction)
            if let n = font?.glyphs[current]?.count(where: { !$0.strokes.isEmpty }), n > 1 { Text("Di questo carattere hai \(n) versioni, che si alternano. «Rifai» le sostituisce tutte con una sola.").font(.footnote).foregroundStyle(.secondary) }
            HStack {
                Button("Indietro", systemImage: "chevron.left") { step(-1) }.buttonStyle(.bordered).disabled(current == PersonalFont.all.first)
                Spacer()
                Button("Rifai", systemImage: "eraser", action: clear).buttonStyle(.bordered).disabled(!done(current))
                Spacer()
                Button { step(1) } label: { HStack { Text(done(current) ? "Avanti" : "Salta"); Image(systemName: "chevron.right") } }.buttonStyle(.borderedProminent).disabled(current == PersonalFont.all.last)
            }.controlSize(.large)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(PersonalFont.groups, id: \.title) { g in
                            Text(g.title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], spacing: 6) {
                                ForEach(g.chars, id: \.self) { c in
                                    Button { go(c) } label: {
                                        Text(String(c)).font(.title3).frame(maxWidth: .infinity, minHeight: 44)
                                            .foregroundStyle(c == current ? AnyShapeStyle(.white) : done(c) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                            .background(c == current ? AnyShapeStyle(.tint) : done(c) ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .rect(cornerRadius: 9))
                                    }.buttonStyle(.plain).id(c)
                                    .accessibilityValue(done(c) ? "Scritto" : "Da scrivere").accessibilityAddTraits(c == current ? .isSelected : [])
                                }
                            }
                        }
                    }.padding(.bottom)
                }.onChange(of: current) { reader.scrollTo(current) }
            }
        }.padding(.horizontal).padding(.top, 8)
    }
}

/// Un quadretto con le righe da quaderno e la traccia del carattere.
private struct GlyphPad: UIViewRepresentable {
    let glyph: PKDrawing, letter: Character
    let changed: (PKDrawing) -> Void
    func makeUIView(context: Context) -> Pad { Pad(glyph: glyph, letter: letter) }
    func updateUIView(_ v: Pad, context: Context) { v.changed = changed }

    final class Pad: UIView, PKCanvasViewDelegate {
        var changed: ((PKDrawing) -> Void)?
        private let glyph: PKDrawing, letter: Character, canvas = PKCanvasView()
        private var side: CGFloat = 0
        init(glyph: PKDrawing, letter: Character) {
            self.glyph = glyph; self.letter = letter; super.init(frame: .zero)
            backgroundColor = .secondarySystemGroupedBackground; contentMode = .redraw
            canvas.backgroundColor = .clear; canvas.isOpaque = false; canvas.isScrollEnabled = false
            canvas.tool = PKInkingTool(.pen, color: .label, width: 8)
            canvas.drawingPolicy = UserDefaults.standard.bool(forKey: "fingerDraws") ? .anyInput : .pencilOnly
            addSubview(canvas)
        }
        required init?(coder: NSCoder) { nil }
        override func layoutSubviews() {
            super.layoutSubviews()
            canvas.frame = bounds
            guard bounds.width > 0, bounds.width != side else { return }
            let now = side > 0 ? PersonalFont.glyph(from: canvas.drawing, side: side) : glyph
            side = bounds.width; canvas.delegate = nil; canvas.drawing = PersonalFont.drawing(from: now, side: side); canvas.delegate = self
        }
        func canvasViewDrawingDidChange(_ c: PKCanvasView) { changed?(PersonalFont.glyph(from: c.drawing, side: side)) }
        override func draw(_ r: CGRect) {
            let k = bounds.width / PersonalFont.cell
            for (i, y) in PersonalFont.lines.enumerated() {
                let p = UIBezierPath(); p.move(to: CGPoint(x: 10, y: y * k)); p.addLine(to: CGPoint(x: bounds.width - 10, y: y * k))
                if i != 2 { p.setLineDash([5, 5], count: 2, phase: 0) } else { p.lineWidth = 2 }
                UIColor.tintColor.withAlphaComponent(i == 2 ? 0.7 : 0.4).setStroke(); p.stroke()
            }
            guard let shape = PersonalFont.outline(letter) else { return }
            var t = CGAffineTransform(translationX: (PersonalFont.cell - shape.boundingBoxOfPath.width) / 2, y: PersonalFont.baseline).concatenating(CGAffineTransform(scaleX: k, y: k))
            guard let placed = shape.copy(using: &t) else { return }
            let p = UIBezierPath(cgPath: placed); p.lineWidth = 1.5
            UIColor.label.withAlphaComponent(0.1).setFill(); p.fill(); UIColor.label.withAlphaComponent(0.4).setStroke(); p.stroke()
        }
    }
}
