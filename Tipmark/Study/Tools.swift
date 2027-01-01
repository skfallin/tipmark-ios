import SwiftUI
import AudioToolbox
import UserNotifications

/// Un conto alla rovescia (`total`) o un cronometro: si misura dalle date, quindi vale anche ad app chiusa.
struct Clock: Codable, Equatable {
    var total: TimeInterval?
    var started: Date?
    var past: TimeInterval = 0
    func elapsed(_ now: Date) -> TimeInterval { past + (started.map { max(0, now.timeIntervalSince($0)) } ?? 0) }
    func left(_ now: Date) -> TimeInterval { max(0, (total ?? 0) - elapsed(now)) }
    func isOver(_ now: Date) -> Bool { total != nil && left(now) == 0 }
    var end: Date? { if let total, let started { started + (total - past) } else { nil } }
    mutating func pause(_ now: Date = .now) { past = elapsed(now); started = nil }
    mutating func resume(_ now: Date = .now) { started = now }
    static func text(_ t: TimeInterval) -> String { let s = Int(t); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }
    /// Un conto alla rovescia arrotonda in su: a 0:00 è davvero finito.
    func shown(_ now: Date) -> String { Self.text(total == nil ? elapsed(now) : left(now).rounded(.up)) }
}

@MainActor @Observable final class StudyTimer {
    private(set) var clock: Clock?
    private(set) var over = false
    @ObservationIgnored private var waiting: Task<Void, Never>?
    private static let key = "timer"

    init() {
        guard let d = UserDefaults.standard.data(forKey: Self.key), let c = try? JSONDecoder().decode(Clock.self, from: d), !c.isOver(.now) else { return }
        clock = c; wait()
    }
    func start(_ minutes: Int?) {
        set(Clock(total: minutes.map { Double($0) * 60 }, started: .now))
        if minutes != nil { Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]); notify() } }
    }
    func toggle() { guard var c = clock else { return }; c.started == nil ? c.resume() : c.pause(); set(c) }
    func stop() { set(nil) }

    private func set(_ c: Clock?) {
        clock = c; over = false
        UserDefaults.standard.set(c.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.key)
        notify(); wait()
    }
    private func wait() {
        waiting?.cancel()
        guard let e = clock?.end else { return }
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, e.timeIntervalSinceNow)))
            guard !Task.isCancelled, let self else { return }
            over = true; UserDefaults.standard.removeObject(forKey: Self.key)
            // Ad app aperta la notifica non compare: suona l'app. Se era sospesa, ha già suonato il sistema.
            if e.timeIntervalSinceNow > -2 { AudioServicesPlayAlertSound(1005); UIAccessibility.post(notification: .announcement, argument: String(localized: "Tempo scaduto")) }
        }
    }
    private func notify() {
        let c = UNUserNotificationCenter.current()
        c.removePendingNotificationRequests(withIdentifiers: [Self.key])
        guard let s = clock?.end?.timeIntervalSinceNow, s > 0 else { return }
        let n = UNMutableNotificationContent(); n.title = String(localized: "Tempo scaduto"); n.body = String(localized: "Il timer di Tipmark è finito."); n.sound = .default
        c.add(UNNotificationRequest(identifier: Self.key, content: n, trigger: UNTimeIntervalNotificationTrigger(timeInterval: s, repeats: false)))
    }
}

/// Il tempo che scorre, visibile mentre si scrive.
struct TimerChip: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let t = app.timer
        if let c = t.clock {
            HStack(spacing: 0) {
                Button { app.sheet = .tools } label: {
                    TimelineView(.periodic(from: c.started ?? .now, by: 1)) { x in Label(t.over ? String(localized: "Tempo scaduto") : c.shown(x.date), systemImage: c.total == nil ? "stopwatch" : "timer").monospacedDigit() }.font(.callout.weight(.medium)).frame(minHeight: 44)
                }
                if !t.over { Button(c.started == nil ? "Riprendi" : "Pausa", systemImage: c.started == nil ? "play.fill" : "pause.fill") { t.toggle() }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44) }
                Button("Chiudi il timer", systemImage: "xmark") { t.stop() }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            }.buttonStyle(.plain).padding(.leading, 14).padding(.trailing, 4).glassEffect(t.over ? .regular.tint(.orange.opacity(0.5)) : .regular)
        }
    }
}

struct ToolsPanel: View {
    private enum Tab: String, CaseIterable { case timer = "Timer", calculator = "Calcolatrice", units = "Unità"
        var title: LocalizedStringKey { switch self { case .timer: "Timer"; case .calculator: "Calcolatrice"; case .units: "Unità" } }
    }
    @AppStorage("tools") private var tab = Tab.timer
    var body: some View {
        Panel(title: String(localized: "Strumenti")) {
            VStack(spacing: 0) {
                switch tab { case .timer: TimerView(); case .calculator: CalculatorView(); case .units: UnitsView() }
            }.frame(maxHeight: .infinity, alignment: .top)
                .toolbar { ToolbarItem(placement: .principal) { Picker("Strumento", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented).frame(minWidth: 270) } }
        }
    }
}
private struct TimerView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("minutes") private var minutes = 25
    var body: some View {
        let t = app.timer
        VStack(spacing: 20) {
            if let c = t.clock {
                TimelineView(.periodic(from: c.started ?? .now, by: 1)) { x in Text(t.over ? String(localized: "Tempo scaduto") : c.shown(x.date)).font(.system(size: 64, weight: .light, design: .rounded)).monospacedDigit().minimumScaleFactor(0.4).lineLimit(1) }
                HStack(spacing: 12) {
                    if !t.over { Button(c.started == nil ? "Riprendi" : "Pausa") { t.toggle() }.buttonStyle(.borderedProminent) }
                    Button(t.over ? "Chiudi" : "Azzera") { t.stop() }.buttonStyle(.bordered)
                }.controlSize(.large)
            } else {
                HStack(spacing: 8) { ForEach([5, 15, 25, 45], id: \.self) { m in Button("\(m) min") { minutes = m }.buttonStyle(.bordered).tint(minutes == m ? .accentColor : .secondary).accessibilityAddTraits(minutes == m ? .isSelected : []) } }
                Stepper(value: $minutes, in: 1...600) { Text(minutes == 1 ? "1 minuto" : "\(minutes) minuti").font(.title2.weight(.medium)).monospacedDigit() }.frame(maxWidth: 320)
                HStack(spacing: 12) {
                    Button("Avvia timer", systemImage: "timer") { t.start(minutes) }.buttonStyle(.borderedProminent)
                    Button("Cronometro", systemImage: "stopwatch") { t.start(nil) }.buttonStyle(.bordered)
                }.controlSize(.large)
            }
        }.padding()
    }
}
private struct CalculatorView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("calculation") private var text = ""
    @State private var done = false
    @State private var error: String?
    private static let keys = [["(", ")", "%", "√", "^", "⌫"], ["7", "8", "9", "÷", "sin", "π"], ["4", "5", "6", "×", "cos", "e"], ["1", "2", "3", "−", "tan", "ln"], ["0", Calculator.comma ? "," : ".", "=", "+", "C", "log"]]
    var body: some View {
        let result = (try? Calculator.value(text)).map { Calculator.text($0) }
        VStack(spacing: 8) {
            HStack {
                if app.canInsert { Button("Inserisci nella nota", systemImage: "text.badge.plus") { if let result { app.insert("\(text) = \(result)") } }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).disabled(result == nil || done) }
                VStack(alignment: .trailing, spacing: 0) {
                    Text(text.isEmpty ? "0" : text).font(.title.weight(.medium)).lineLimit(1).truncationMode(.head).minimumScaleFactor(0.5).textSelection(.enabled)
                    Text(error ?? (done ? String(localized: "Angoli in gradi") : result.map { "= " + $0 } ?? String(localized: "Angoli in gradi"))).font(.callout).foregroundStyle(error == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red)).lineLimit(1)
                }.monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
            }.padding(.horizontal, 4)
            Grid(horizontalSpacing: 6, verticalSpacing: 6) { ForEach(Self.keys, id: \.self) { r in GridRow { ForEach(r, id: \.self) { key($0) } } } }
        }.padding(.horizontal).padding(.vertical, 6).frame(maxWidth: 560)
    }
    private func key(_ k: String) -> some View {
        let digit = Int(k) != nil || k == "," || k == "."
        return Button { press(k) } label: { Text(k).font(.title3.weight(digit ? .medium : .regular)).foregroundStyle(k == "=" ? Color.white : .primary).frame(maxWidth: .infinity, minHeight: 44).background(k == "=" ? AnyShapeStyle(.tint) : AnyShapeStyle(digit ? .quaternary : .quinary), in: .rect(cornerRadius: 12)) }
            .buttonStyle(.plain).accessibilityLabel(["⌫": String(localized: "Cancella"), "C": String(localized: "Azzera"), "√": String(localized: "Radice"), "^": String(localized: "Elevato a"), "÷": String(localized: "Diviso"), "×": String(localized: "Per"), "−": String(localized: "Meno"), ",": String(localized: "Virgola"), ".": String(localized: "Punto"), "=": String(localized: "Uguale")][k] ?? k)
    }
    private func press(_ k: String) {
        error = nil
        switch k {
        case "C": text = ""
        case "⌫": if let f = ["sin", "cos", "tan", "log", "ln"].first(where: text.hasSuffix) { text.removeLast(f.count) } else { _ = text.popLast() }
        case "=": do { text = Calculator.text(try Calculator.value(text)); done = true; return } catch { self.error = error.localizedDescription; return }
        default:
            // Dopo "=", una cifra comincia un conto nuovo; un operatore continua dal risultato.
            if done, !["+", "−", "×", "÷", "^", "%"].contains(k) { text = "" }
            text += k
        }
        done = false
    }
}
private struct UnitsView: View {
    @Environment(AppModel.self) private var app
    @State private var kind = Units.all[0]
    @State private var from = Units.all[0].units[0]
    @State private var to = Units.all[0].units[1]
    @State private var text = "1"
    var body: some View {
        let result = (try? Calculator.value(text)).map { Calculator.text(Units.convert($0, from: from, to: to), digits: 7) }
        Form {
            Section {
                Text(result.map { "\($0) \(to.symbol)" } ?? "Scrivi un numero").font(.title2.weight(.medium)).monospacedDigit().textSelection(.enabled)
                if app.canInsert, let result { Button("Inserisci nella nota", systemImage: "text.badge.plus") { app.insert("\(text) \(from.symbol) = \(result) \(to.symbol)") } }
            }
            Section {
                Picker("Misura", selection: $kind) { ForEach(Units.all) { Text($0.title).tag($0) } }.onChange(of: kind) { _, k in from = k.units[0]; to = k.units[1] }
                TextField("Valore", text: $text).keyboardType(.numbersAndPunctuation).font(.title3).monospacedDigit()
                picker(String(localized: "Da"), $from); picker(String(localized: "A"), $to)
                Button("Inverti", systemImage: "arrow.up.arrow.down") { swap(&from, &to) }
            }
        }.scrollDismissesKeyboard(.immediately)
    }
    private func picker(_ t: String, _ b: Binding<Dimension>) -> some View { Picker(t, selection: b) { ForEach(kind.units, id: \.self) { Text(Units.name($0)).tag($0) } } }
}

extension AppModel {
    private var session: NoteSession? { canvas?.session ?? document?.session }
    var canInsert: Bool { session.map { !$0.readOnly } ?? false }
    func insert(_ t: String) {
        sheet = nil
        if let c = canvas { c.insertText(t, edit: false) } else { document?.insert(Block(text: t)) }
    }
}
