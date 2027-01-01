import SwiftUI
import UIKit

extension Block.Kind {
    var font: UIFont {
        func bold(_ s: UIFont.TextStyle) -> UIFont { let d = UIFontDescriptor.preferredFontDescriptor(withTextStyle: s); return UIFont(descriptor: d.withSymbolicTraits(.traitBold) ?? d, size: 0) }
        switch self {
        case .heading(1): return bold(.title1)
        case .heading(2): return bold(.title2)
        case .heading: return bold(.title3)
        case .code, .equation: return UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 15, weight: .regular))
        case .image: return .preferredFont(forTextStyle: .footnote)
        default: return .preferredFont(forTextStyle: .body)
        }
    }
    var color: UIColor { switch self { case .quote, .image, .task(done: true): .secondaryLabel; default: .label } }
}

extension Inline {
    /// Il testo con i suoi stili. I segni del Markdown restano nel testo ma si vedono solo mentre si scrive.
    static func styled(_ t: String, _ kind: Block.Kind, marks: Bool) -> NSAttributedString {
        let base = kind.font, all: [NSAttributedString.Key: Any] = [.font: base, .foregroundColor: kind.color]
        let out = NSMutableAttributedString(string: t, attributes: all)
        guard kind != .code, !t.isEmpty else { return out }
        var shown = IndexSet()
        for r in runs(t) {
            guard let s = r.source else { return NSAttributedString(string: t, attributes: all) }
            let n = NSRange(s, in: t); shown.insert(integersIn: n.location..<n.upperBound)
            var a: [NSAttributedString.Key: Any] = [:], traits = base.fontDescriptor.symbolicTraits
            if r.style.contains(.bold) { traits.insert(.traitBold) }; if r.style.contains(.italic) { traits.insert(.traitItalic) }
            if r.style.contains(.code) { a[.font] = UIFont.monospacedSystemFont(ofSize: base.pointSize * 0.92, weight: .regular); a[.backgroundColor] = UIColor.secondarySystemFill }
            else if let d = base.fontDescriptor.withSymbolicTraits(traits) { a[.font] = UIFont(descriptor: d, size: base.pointSize) }
            if r.style.contains(.strike) { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if r.link != nil { a[.foregroundColor] = UIColor.tintColor; a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            out.addAttributes(a, range: n)
        }
        for g in IndexSet(integersIn: 0..<out.length).subtracting(shown).rangeView {
            out.addAttributes(marks ? [.foregroundColor: UIColor.tertiaryLabel] : [.foregroundColor: UIColor.clear, .font: UIFont.systemFont(ofSize: 0.01)], range: NSRange(g))
        }
        return out
    }
}

final class BlockTextView: UITextView {
    var onBackspace: (() -> Void)?
    var undoer: UndoManager?
    override var undoManager: UndoManager? { undoer }
    override func deleteBackward() { if selectedRange == NSRange(location: 0, length: 0) { onBackspace?() } else { super.deleteBackward() } }
}

/// Il testo di un blocco: Invio, Cancella e Incolla lavorano sull'intero documento.
struct BlockText: UIViewRepresentable {
    let e: DocEditor, block: Block
    var label = String(localized: "Testo")
    func makeCoordinator() -> Coordinator { Coordinator(e, block) }
    func makeUIView(context: Context) -> BlockTextView {
        let v = BlockTextView(usingTextLayoutManager: true)
        v.isScrollEnabled = false; v.backgroundColor = .clear; v.textContainerInset = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0); v.textContainer.lineFragmentPadding = 0
        v.adjustsFontForContentSizeCategory = false; v.allowsEditingTextAttributes = false
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.undoer = NoteUndo(e.session); v.delegate = context.coordinator
        let c = context.coordinator
        v.onBackspace = { [weak c] in c.map { $0.e.mergeBack($0.block.id) } }
        return v
    }
    func updateUIView(_ v: BlockTextView, context: Context) {
        let c = context.coordinator; c.block = block
        v.isEditable = !e.session.readOnly
        let plain = block.kind == .code || block.kind == .equation
        v.autocorrectionType = plain ? .no : .default; v.autocapitalizationType = plain ? .none : .sentences
        v.smartQuotesType = plain ? .no : .default; v.smartDashesType = .no
        v.accessibilityLabel = label; v.accessibilityValue = v.isFirstResponder ? nil : block.plain
        c.style(v, size: context.environment.dynamicTypeSize)
        if let f = e.focus, f.id == block.id, f.serial != c.done {
            c.done = f.serial
            let go = { [weak v] in
                guard let v else { return }
                if !v.isFirstResponder { v.becomeFirstResponder() }
                v.selectedRange = NSRange(location: min(max(f.caret, 0), v.textStorage.length), length: 0)
            }
            if v.window != nil { go() } else { DispatchQueue.main.async(execute: go) }
        }
    }
    func sizeThatFits(_ p: ProposedViewSize, uiView v: BlockTextView, context: Context) -> CGSize? {
        guard let w = p.width, w > 0, w < .infinity else { return nil }
        return CGSize(width: w, height: ceil(v.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        let e: DocEditor; var block: Block; var done = 0
        private var drawn: (Block.Kind, String, Bool, DynamicTypeSize)?
        private var size = DynamicTypeSize.large
        init(_ e: DocEditor, _ b: Block) { self.e = e; block = b }
        func style(_ v: UITextView, size s: DynamicTypeSize) {
            size = s
            // Durante la composizione di un carattere il testo non si tocca.
            guard v.markedTextRange == nil else { return }
            if let d = drawn, d == (block.kind, block.text, v.isFirstResponder, s), v.text == block.text { return }
            drawn = (block.kind, block.text, v.isFirstResponder, s)
            let sel = v.selectedRange
            v.attributedText = Inline.styled(block.text, block.kind, marks: v.isFirstResponder)
            v.typingAttributes = [.font: block.kind.font, .foregroundColor: block.kind.color]
            if v.isFirstResponder { v.selectedRange = NSRange(location: min(sel.location, v.textStorage.length), length: min(sel.length, max(0, v.textStorage.length - sel.location))) }
            v.invalidateIntrinsicContentSize()
        }
        func textView(_ v: UITextView, shouldChangeTextIn r: NSRange, replacementText t: String) -> Bool {
            if t.contains("\n"), block.kind != .code {
                if t == "\n" { if case .image = block.kind { v.resignFirstResponder() } else { e.split(block.id, at: r) } } else { e.paste(t, in: block.id, at: r) }
                return false
            }
            return true
        }
        func textViewDidChange(_ v: UITextView) {
            guard v.markedTextRange == nil else { return }
            e.setText(v.text, in: block.id, typed: true)
        }
        func textViewDidChangeSelection(_ v: UITextView) { if v.isFirstResponder { e.selection = v.selectedRange } }
        func textViewDidBeginEditing(_ v: UITextView) { e.editing = block.id; e.selection = v.selectedRange; style(v, size: size) }
        func textViewDidEndEditing(_ v: UITextView) {
            e.setText(v.text, in: block.id)
            if e.editing == block.id { e.editing = nil }
            style(v, size: size)
        }
    }
}
