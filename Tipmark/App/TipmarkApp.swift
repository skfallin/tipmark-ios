import SwiftUI

@main struct TipmarkApp: App {
    @State private var app = Result { try AppModel.shared() }
    var body: some Scene {
        WindowGroup {
            #if MISURA
            if case .success(let m) = app { BenchView().environment(m) }
            #else
            switch app {
            case .success(let m): RootView().environment(m)
            case .failure(let e):
                ContentUnavailableView { Label("La libreria non si apre", systemImage: "exclamationmark.triangle") } description: { Text(e.localizedDescription) } actions: { Button("Riprova") { app = Result { try AppModel.shared() } } }
            }
            #endif
        }
    }
}
