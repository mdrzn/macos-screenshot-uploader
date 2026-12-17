// Screenshot Uploader: icona nella barra dei menu, menu, trascina-e-rilascia, scorciatoie.
import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox
import UserNotifications

// Pulsante della barra che accetta file trascinati
final class DropButtonView: NSView {
    var onDrop: (([URL]) -> Void)?
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }        // i clic vanno al pulsante
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        onDrop?(urls)
        return !urls.isEmpty
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    static weak var shared: AppDelegate?
    var item: NSStatusItem!
    let store = Store.shared
    let uploader = Uploader.shared
    var bag = Set<AnyCancellable>()
    var settingsWindow: NSWindow?
    @MainActor lazy var commands = CommandPanel()
    var hotKeys: [EventHotKeyRef] = []

    func applicationDidFinishLaunching(_ n: Notification) {
        _ = Updates.shared
        AppDelegate.shared = self
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = item.button {
            let drop = DropButtonView(frame: b.bounds)
            drop.autoresizingMask = [.width, .height]
            drop.onDrop = { [weak self] urls in self?.uploader.uploadFiles(urls) }
            b.addSubview(drop)
        }
        item.button?.target = self
        item.button?.action = #selector(toggleCommands)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        if CommandLine.arguments.contains("--show-commands") {
            DispatchQueue.main.asyncAfter(deadline: .now()+0.5) { [weak self] in
                if let self, let b = self.item.button {self.commands.show(b)}
            }
        }
        updateIcon()
        uploader.$busy.merge(with: uploader.$lastError.map { _ in nil }).receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateIcon() } }.store(in: &bag)

        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        uploader.startWatching()
        uploader.setClipboardWatching(store.automatic.watchClipboard)
        installHotKeyHandler()
        registerHotKeys()

        // primo avvio senza server, o con la vecchia versione ancora attiva: apri le impostazioni
        if store.servers.isEmpty || Legacy.present { openSettings() }
    }

    @MainActor @objc func toggleCommands() {
        guard let button = item.button else {return}
        commands.show(button)
    }

    func updateIcon() {
        let symbol = uploader.busy != nil ? "arrow.up.circle.fill" : (uploader.lastError != nil ? "exclamationmark.triangle" : "photo.badge.arrow.down")
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "Screenshot Uploader")
        img?.isTemplate = true
        item.button?.image = img
        item.button?.toolTip = uploader.busy.map { L("Uploading %@…", $0) } ?? store.activeServer.map { L("Uploads to %@", $0.name) }
    }

    @objc func uploadClipboard() { uploader.uploadClipboard() }
    @objc func uploadLatest() { uploader.uploadLatest() }
    @objc func openFolder() { NSWorkspace.shared.open(URL(fileURLWithPath: store.screenshotsDir)) }
    @objc func uploadFilesPanel() {
        NSApp.activate()
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        if p.runModal() == .OK { uploader.uploadFiles(p.urls) }
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            w.title = "Screenshot Uploader"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            settingsWindow = w
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ n: Notification) {
        if (n.object as? NSWindow) == settingsWindow { NSApp.setActivationPolicy(.accessory) }
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner]) }

    // ------------------------------------------------------------ scorciatoia ⌥⌘U (Carbon: nessun permesso richiesto)
    func installHotKeyHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { Uploader.shared.uploadClipboard() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    func registerHotKeys() {
        hotKeys.forEach { UnregisterEventHotKey($0) }
        hotKeys.removeAll()
        guard store.hotkey else { return }
        var ref: EventHotKeyRef?
        RegisterEventHotKey(UInt32(kVK_ANSI_U), UInt32(cmdKey | optionKey), EventHotKeyID(signature: OSType(0x53555031), id: 1),
                            GetApplicationEventTarget(), 0, &ref)
        if let ref { hotKeys.append(ref) }
    }
}

// Avvio al login tramite LaunchAgent utente
enum LoginItem {
    static let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/com.mdrzn.screenshot-uploader.plist")
    static var isOn: Bool { FileManager.default.fileExists(atPath: url.path) }
    static func set(_ on: Bool) {
        if on, let exe = Bundle.main.executablePath {
            let plist: [String: Any] = ["Label": "com.mdrzn.screenshot-uploader", "ProgramArguments": [exe], "RunAtLoad": true, "LimitLoadToSessionType": "Aqua"]
            (plist as NSDictionary).write(to: url, atomically: true)
        } else { try? FileManager.default.removeItem(at: url) }
    }
}

let app = NSApplication.shared
// ScreenshotUploader --upload <file>: carica un file con la configurazione attuale ed esce (uso da terminale/script)
if let i = CommandLine.arguments.firstIndex(of: "--upload"), i + 1 < CommandLine.arguments.count {
    let url = URL(fileURLWithPath: CommandLine.arguments[i + 1])
    let u = Uploader.shared
    var done = false
    let c = u.$history.dropFirst().sink { h in if let last = h.first { print("ok \(last.remote) -> \(last.server)"); done = true } }
    let e = u.$lastError.dropFirst().sink { err in if let err { print("errore: \(err)"); done = true } }
    u.uploadFiles([url])
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    _ = (c, e)
    exit(0)
}
if let i = CommandLine.arguments.firstIndex(of: "--screenshots"), i + 1 < CommandLine.arguments.count {
    NSApp.setActivationPolicy(.accessory)
    MainActor.assumeIsolated { DemoShots.run(URL(fileURLWithPath: CommandLine.arguments[i + 1])) }; exit(0)
}
if let i = CommandLine.arguments.firstIndex(of: "--icon"), i + 1 < CommandLine.arguments.count {
    IconRenderer.run(URL(fileURLWithPath: CommandLine.arguments[i + 1])); exit(0)
}
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
