import AppKit
import SwiftUI
import Sparkle
import Combine

@MainActor final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = Updates()
    lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    var updater: SPUUpdater { controller.updater }
    @Published private(set) var ready = false
    @Published private(set) var checks = false
    @Published private(set) var downloads = false

    private override init() {
        super.init()
        controller.startUpdater()
        updater.publisher(for: \.canCheckForUpdates).receive(on: RunLoop.main).assign(to: &$ready)
        updater.publisher(for: \.automaticallyChecksForUpdates).receive(on: RunLoop.main).assign(to: &$checks)
        updater.publisher(for: \.automaticallyDownloadsUpdates).receive(on: RunLoop.main).assign(to: &$downloads)
    }

    private let restart = IdleRestart()
    private var safeToRelaunch: Bool {
        guard let app = AppDelegate.shared else { return false }
        return !app.commands.visible && app.settingsWindow?.isVisible != true
            && app.uploader.busy == nil && app.uploader.transfersIdle
    }

    // Sparkle supplies this callback only after staging an automatic update.
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                 immediateInstallationBlock install: @escaping () -> Void) -> Bool {
        guard IdleRestart.enabled else { return false }
        restart.schedule(when: { [weak self] in
            guard let self else { return false }
            return self.updater.automaticallyChecksForUpdates
                && self.updater.automaticallyDownloadsUpdates && self.safeToRelaunch
        }, install: install)
        return true
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        restart.cancel()
    }

    func check() {
        guard updater.canCheckForUpdates else { return }
        controller.checkForUpdates(nil)
    }
}

struct UpdateSection: View {
    @AppStorage("restartWhenIdle") private var restartWhenIdle = true
    @ObservedObject private var updates = Updates.shared
    private func label(_ it: String, _ en: String) -> String { italian ? it : en }
    var body: some View {
        Section {
            Toggle(label("Controlla ogni giorno", "Check daily"), isOn: Binding(
                get: { updates.checks }, set: { updates.updater.automaticallyChecksForUpdates = $0 }))
            Toggle(label("Scarica automaticamente", "Download automatically"), isOn: Binding(
                get: { updates.downloads }, set: { updates.updater.automaticallyDownloadsUpdates = $0 }))
                .disabled(!updates.checks)
            Toggle(label("Riavvia dopo 30 s di inattività", "Restart after 30 s of inactivity"), isOn: $restartWhenIdle)
                .disabled(!updates.checks || !updates.downloads)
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
