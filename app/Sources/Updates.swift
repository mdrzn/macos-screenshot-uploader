import AppKit
import SwiftUI
import Sparkle
import Combine

@MainActor final class Updates: ObservableObject {
    static let shared = Updates()
    let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    var updater: SPUUpdater { controller.updater }
    @Published private(set) var ready = false
    @Published private(set) var checks = false
    @Published private(set) var downloads = false

    private init() {
        updater.publisher(for: \.canCheckForUpdates).receive(on: RunLoop.main).assign(to: &$ready)
        updater.publisher(for: \.automaticallyChecksForUpdates).receive(on: RunLoop.main).assign(to: &$checks)
        updater.publisher(for: \.automaticallyDownloadsUpdates).receive(on: RunLoop.main).assign(to: &$downloads)
    }
    func check() {
        guard updater.canCheckForUpdates else { return }
        controller.checkForUpdates(nil)
    }
}

struct UpdateSection: View {
    @ObservedObject private var updates = Updates.shared
    private func label(_ it: String, _ en: String) -> String { italian ? it : en }
    var body: some View {
        Section {
            Toggle(label("Controlla ogni giorno", "Check daily"), isOn: Binding(
                get: { updates.checks }, set: { updates.updater.automaticallyChecksForUpdates = $0 }))
            Toggle(label("Scarica e installa alla chiusura", "Download and install on quit"), isOn: Binding(
                get: { updates.downloads }, set: { updates.updater.automaticallyDownloadsUpdates = $0 }))
                .disabled(!updates.checks)
            HStack {
                Text("Screenshot Uploader " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(label("Cerca aggiornamenti…","Check for Updates…")) { updates.check() }
                    .disabled(!updates.ready)
            }
        } header: { Text(label("Aggiornamenti","Updates")) }
    }
}
