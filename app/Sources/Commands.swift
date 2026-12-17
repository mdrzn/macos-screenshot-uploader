import AppKit
import ImageIO
import SwiftUI

private let violet = Color(red: 0.42, green: 0.30, blue: 0.82)
private func tr(_ it: String, _ en: String) -> String { italian ? it : en }

// Decode only the requested size. Avoid keeping a second archive of local screenshots.
private enum Images {
  static func read(_ path: String, limit: Int) async -> NSImage? {
    let cg = await Task.detached(priority: .userInitiated) { () -> CGImage? in
      let url = URL(fileURLWithPath: path)
      guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
        let source = CGImageSourceCreateWithURL(url as CFURL, nil)
      else { return nil }
      return CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceShouldCacheImmediately: true,
          kCGImageSourceThumbnailMaxPixelSize: limit,
        ] as CFDictionary)
    }.value
    return cg.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
  }
}

private struct Magnified: View {
  let image: NSImage
  let name: String
  var body: some View {
    VStack(spacing: 8) {
      Image(nsImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 9))
      Text(name).lineLimit(1).truncationMode(.middle).font(.system(size: 12, weight: .medium))
    }.padding(9).frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.secondary.opacity(0.2)))
  }
}

private final class KeyPanel: NSPanel {
  override var canBecomeKey: Bool { true }
}

@MainActor final class CommandPanel: NSObject, NSWindowDelegate {
  let window: NSPanel = KeyPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  private let bubble = NSPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  private var monitors: [Any] = []
  private var statusFrame = NSRect.zero
  private var task: Task<Void, Never>?
  private var previewID: String?
  var handleKey: ((NSEvent) -> Bool)?
  var visible: Bool { window.isVisible }

  override init() {
    super.init()
    for w in [window, bubble] {
      w.isOpaque = false
      w.backgroundColor = .clear
      w.hasShadow = true
      w.level = .popUpMenu
      w.hidesOnDeactivate = false
      w.isReleasedWhenClosed = false
      w.collectionBehavior = [.transient, .fullScreenAuxiliary, .moveToActiveSpace]
    }
    bubble.ignoresMouseEvents = true
    window.delegate = self
  }

  func show(_ button: NSStatusBarButton) {
    if visible {
      close()
      return
    }
    guard let host = button.window, let screen = host.screen else { return }
    let anchor = host.convertToScreen(button.convert(button.bounds, to: nil))
    present(anchor: anchor, screen: screen, button: button)
  }

  func present(anchor: NSRect, screen: NSScreen, button: NSStatusBarButton?) {
    statusFrame = anchor
    let area = screen.visibleFrame.insetBy(dx: 7, dy: 7)
    let w = min(area.width, 434)
    let top = min(area.maxY, anchor.minY - 5)
    let h = min(498, top - area.minY)
    let x = min(max(area.minX, anchor.midX - w / 2), area.maxX - w)
    window.setFrame(NSRect(x: x, y: top - h, width: w, height: h), display: false)
    let view = NSHostingView(rootView: Commands(panel: self))
    view.sizingOptions = []
    view.frame = NSRect(origin: .zero, size: window.frame.size)
    window.contentView = view
    window.makeKeyAndOrderFront(nil)
    let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    if let m = NSEvent.addGlobalMonitorForEvents(
      matching: clicks, handler: { [weak self] _ in
        // macOS may deliver status-item clicks through the menu bar host first.
        guard let self, !self.statusFrame.contains(NSEvent.mouseLocation) else { return }
        self.close()
      })
    {
      monitors.append(m)
    }
    if let m = NSEvent.addLocalMonitorForEvents(
      matching: clicks.union([.keyDown, .scrollWheel]),
      handler: { [weak self, weak button] e in
        guard let self else { return e }
        if e.type == .keyDown {
          if self.window.isKeyWindow && self.handleKey?(e) == true { return nil }
        } else if e.type == .scrollWheel {
          self.hide()
        } else if e.window !== self.window && e.window !== button?.window
                    && !self.statusFrame.contains(NSEvent.mouseLocation) {
          self.close()
        }
        return e
      })
    {
      monitors.append(m)
    }
  }

  func windowWillMove(_ notification: Notification) { hide() }
  func windowDidMove(_ notification: Notification) {
    if bubble.isVisible { hide() }
  }
  func windowDidResignKey(_ notification: Notification) {
    DispatchQueue.main.async { [weak self] in
      guard let self, self.visible, !self.window.isKeyWindow,
        !self.statusFrame.contains(NSEvent.mouseLocation)
      else { return }
      self.close()
    }
  }

  func close() {
    hide()
    monitors.forEach { NSEvent.removeMonitor($0) }
    monitors.removeAll()
    handleKey = nil
    window.orderOut(nil)
    window.contentView = nil
  }
  func hide(_ id: String? = nil) {
    if let id, previewID != id { return }
    previewID = nil
    task?.cancel()
    task = nil
    bubble.orderOut(nil)
    bubble.contentView = nil
  }
  func togglePreview(_ file: Upload) {
    if previewID == file.id { hide() } else { preview(file, hover: false) }
  }
  func preview(_ file: Upload, hover: Bool) {
    hide()
    previewID = file.id
    let y = hover ? NSEvent.mouseLocation.y : window.frame.midY
    task = Task { [weak self] in
      if hover { try? await Task.sleep(nanoseconds: 220_000_000) }
      guard !Task.isCancelled, let img = await Images.read(file.local, limit: 1280),
        !Task.isCancelled, let self, self.visible, let screen = self.window.screen
      else { return }
      let area = screen.visibleFrame.insetBy(dx: 10, dy: 10)
      let rect = self.window.frame
      let left = rect.minX - area.minX
      let right = area.maxX - rect.maxX
      let width = min(550, max(left, right) - 16)
      let height = min(490, area.height - 46)
      guard width > 100, height > 80 else {
        self.hide()
        return
      }
      let scale = min((width - 18) / img.size.width, height / img.size.height)
      let w = min(width, max(190, img.size.width * scale + 18))
      let h = img.size.height * scale + 43
      let x = left >= right ? rect.minX - w - 10 : rect.maxX + 10
      self.bubble.setFrame(
        NSRect(x: x, y: min(area.maxY - h, max(area.minY, y - h / 2)), width: w, height: h),
        display: false)
      let v = NSHostingView(
        rootView: Magnified(image: img, name: (file.remote as NSString).lastPathComponent))
      v.sizingOptions = []
      v.frame = NSRect(origin: .zero, size: self.bubble.frame.size)
      self.bubble.contentView = v
      self.bubble.orderFrontRegardless()
    }
  }
}

private struct Thumbnail: View {
  let file: Upload
  let panel: CommandPanel
  @Local private var image: NSImage?
  @Local private var loaded = false
  var body: some View {
    HStack(spacing: 8) {
      Group {
        if let image {
          Image(nsImage: image).resizable().scaledToFill()
        } else {
          Image(systemName: "doc").foregroundStyle(.secondary)
        }
      }
      .frame(width: 48, height: 31).background(Color.secondary.opacity(0.09))
      .clipShape(RoundedRectangle(cornerRadius: 5))
      .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.secondary.opacity(0.18)))
      .contentShape(Rectangle())
      .onHover { over in
        if over { panel.preview(file, hover: true) } else if !over { panel.hide(file.id) }
      }
      VStack(alignment: .leading, spacing: 1) {
        Text((file.remote as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
        if loaded && image == nil {
          Text(tr("Solo percorso", "Path only")).font(.caption2).foregroundStyle(.secondary)
        }
      }
    }.task(id: file.id) {
      let result = await Images.read(file.local, limit: 150)
      guard !Task.isCancelled else { return }
      image = result
      loaded = true
    }.onDisappear { panel.hide(file.id) }
  }
}

private struct CommandRow: Identifiable {
  let id: String
  let title: String
  var symbol = ""
  var shortcut = ""
  var file: Upload?
}

private struct Commands: View {
  let panel: CommandPanel
  @ObservedObject private var store = Store.shared
  @ObservedObject private var engine = Uploader.shared
  @Local private var query = ""
  @Local private var selection = 0
  @FocusState private var focused: Bool
  @Environment(\.colorScheme) private var scheme
  private var files: [Upload] {
    engine.history.filter { $0.server == store.activeServer?.name }
  }
  private var actions: [CommandRow] {
    var result = [
      CommandRow(
        id: "clip", title: tr("Carica dagli appunti", "Upload from clipboard"), symbol: "clipboard",
        shortcut: store.hotkey ? "⌥⌘U" : "")
    ]
    if files.count >= 3 {
      result.append(
        CommandRow(
          id: "three", title: tr("Copia ultimi 3 percorsi", "Copy last 3 paths"),
          symbol: "square.stack", shortcut: "⌘3"))
    }
    result += [
      CommandRow(id: "latest", title: L("Upload latest screenshot"), symbol: "photo"),
      CommandRow(id: "files", title: L("Upload files…"), symbol: "folder", shortcut: "⌘O"),
      CommandRow(
        id: "folder", title: L("Open screenshots folder"), symbol: "folder.badge.gearshape"),
      CommandRow(id: "settings", title: L("Settings…"), symbol: "gearshape", shortcut: "⌘,"),
      CommandRow(id: "quit", title: L("Quit"), symbol: "power", shortcut: "⌘Q"),
    ]
    return result
  }
  private var rows: [CommandRow] {
    let all = files.map {
      CommandRow(id: $0.id, title: ($0.remote as NSString).lastPathComponent, file: $0)
    }
    let q = query.trimmingCharacters(in: .whitespaces)
    if q.isEmpty { return Array(all.prefix(5)) + actions + Array(all.dropFirst(5)) }
    return (all + actions).filter { $0.title.localizedCaseInsensitiveContains(q) }
  }
  private func run(_ row: CommandRow) {
    panel.close()
    if let file = row.file {
      engine.copy(file)
      return
    }
    let app = AppDelegate.shared
    switch row.id {
    case "clip": app?.uploadClipboard()
    case "latest": app?.uploadLatest()
    case "three": engine.copyPaths(Array(files.prefix(3)))
    case "files": app?.uploadFilesPanel()
    case "folder": app?.openFolder()
    case "settings": app?.openSettings()
    case "quit": NSApp.terminate(nil)
    default: break
    }
  }
  private func key(_ event: NSEvent, _ proxy: ScrollViewProxy) -> Bool {
    if event.modifierFlags.contains(.command) {
      let ids: [String: String] = ["3": "three", ",": "settings", "o": "files", "q": "quit"]
      if let id = ids[event.charactersIgnoringModifiers ?? ""],
        let row = actions.first(where: { $0.id == id })
      {
        run(row)
        return true
      }
      return false
    }
    if event.keyCode == 53 {
      if query.isEmpty { panel.close() } else { query = "" }
      return true
    }
    let list = rows
    guard !list.isEmpty else { return false }
    switch event.keyCode {
    case 125, 126:
      panel.hide()
      selection = (selection + (event.keyCode == 125 ? 1 : list.count - 1)) % list.count
      proxy.scrollTo(selection)
    case 36, 76:
      if list.indices.contains(selection) { run(list[selection]) }
    case 49:
      guard query.isEmpty, list.indices.contains(selection), let f = list[selection].file else {
        return false
      }
      panel.togglePreview(f)
    default: return false
    }
    return true
  }
  private func section(_ label: String) -> some View {
    Text(label.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.65)
      .foregroundStyle(.secondary).padding(.leading, 9).padding(.top, 9).padding(.bottom, 3)
  }
  private func shortAge(_ date: Date) -> String {
    let t = max(0, Int(-date.timeIntervalSinceNow))
    if t < 60 { return tr("ora", "now") }
    if t < 3600 { return String(t / 60) + " min" }
    if t < 86400 { return String(t / 3600) + " h" }
    return String(t / 86400) + tr(" g", " d")
  }
  private func entry(_ row: CommandRow, _ index: Int) -> some View {
    let selected = selection == index
    return Button {
      run(row)
    } label: {
      HStack(spacing: 10) {
        if let f = row.file {
          Thumbnail(file: f, panel: panel)
        } else {
          Image(systemName: row.symbol).frame(width: 21).foregroundStyle(.secondary)
          Text(row.title).lineLimit(1)
        }
        Spacer(minLength: 3)
        if selected || !row.shortcut.isEmpty {
          Text(
            selected
              ? (row.file == nil ? tr("Esegui ↵", "Run ↵") : tr("Copia ↵", "Copy ↵")) : row.shortcut
          )
          .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
          .padding(.horizontal, 6).padding(.vertical, 3)
          .background(.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
          .overlay(RoundedRectangle(cornerRadius: 5).stroke(.secondary.opacity(0.18)))
        } else if let f = row.file {
          Text(shortAge(f.date)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
      }.padding(.horizontal, 9).frame(height: row.file == nil ? 38 : 44)
        .background(
          selected ? violet.opacity(scheme == .dark ? 0.36 : 0.13) : .clear,
          in: RoundedRectangle(cornerRadius: 9)
        )
        .contentShape(Rectangle())
    }.buttonStyle(.plain).focusable(false)
      .onHover { entered in if entered { selection = index } }
      .accessibilityLabel(row.title)
  }
  var body: some View {
    let list = rows
    VStack(spacing: 0) {
      HStack(spacing: 11) {
        Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .medium))
          .foregroundStyle(violet)
        TextField(tr("Cerca scatti o azioni…", "Search screenshots or actions…"), text: $query)
          .textFieldStyle(.plain).font(.system(size: 17)).focused($focused)
        if !query.isEmpty {
          Button {
            query = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }.buttonStyle(.plain).foregroundStyle(.secondary)
        }
        Button {
          if let row = actions.first(where: { $0.id == "settings" }) { run(row) }
        } label: {
          Image(systemName: "gearshape").font(.system(size: 16))
        }.buttonStyle(.plain).foregroundStyle(.secondary).help(L("Settings…"))
      }.padding(.horizontal, 18).frame(height: 56)
      Divider()
      if let message = engine.busy.map({ L("Uploading %@…", $0) }) ?? engine.lastError {
        Text(message).font(.caption).foregroundStyle(
          engine.busy == nil ? Color.orange : Color.secondary
        )
        .lineLimit(2).padding(5).help(message)
      }
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 1) {
            if list.isEmpty {
              Text(tr("Nessun risultato", "No results")).foregroundStyle(.secondary).frame(
                maxWidth: .infinity
              ).padding(32)
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { i, row in
              if i == 0 || (list[i - 1].file == nil) != (row.file == nil) {
                if row.file == nil {
                  section(tr("Azioni", "Actions"))
                } else {
                  section(i == 0 ? tr("Recenti", "Recent") : tr("Precedenti", "Earlier"))
                }
              }
              entry(row, i).id(i)
            }
          }.padding(.horizontal, 10).padding(.vertical, 5)
        }
        .onAppear {
          panel.handleKey = { event in key(event, proxy) }
          DispatchQueue.main.async { focused = true }
        }
        .onChange(of: query) { _, _ in
          selection = 0
          panel.hide()
          if !rows.isEmpty { proxy.scrollTo(0, anchor: .top) }
        }
        .onChange(of: list.map(\.id)) { _, _ in
          selection = 0
          panel.hide()
        }
      }
      Divider()
      HStack(spacing: 8) {
        Menu {
          ForEach(store.servers) { server in
            Button {
              panel.hide()
              store.active = server.id
              store.save()
              AppDelegate.shared?.updateIcon()
              selection = 0
              query = ""
              focused = true
            } label: {
              if server.id == store.activeServer?.id {
                Label(server.name, systemImage: "checkmark")
              } else {
                Text(server.name)
              }
            }
          }
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "server.rack")
            Text(store.activeServer?.name ?? L("No server configured")).lineLimit(1)
            Image(systemName: "chevron.down").font(.caption2)
          }.fontWeight(.medium).foregroundStyle(.primary)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).tint(.primary).frame(
          maxWidth: 215, alignment: .leading
        ).disabled(store.servers.isEmpty)
        Spacer()
        Toggle(tr("Automatico", "Automatic"), isOn: Binding(
          get: { store.automatic.enabled },
          set: { enabled in
            if enabled && !store.automatic.hasSource {
              panel.close()
              AppDelegate.shared?.openSettings()
            } else {
              store.automatic.enabled = enabled
            }
          }))
          .toggleStyle(.switch).controlSize(.small).fixedSize()
          .help(tr("Pausa o riprendi gli upload automatici da cartella e appunti. Scegli le fonti nelle Impostazioni.",
                   "Pause or resume automatic folder and clipboard uploads. Choose sources in Settings."))
      }.padding(.horizontal, 17).frame(height: 48)
    }
    .font(.system(size: 13)).tint(violet)
    .background(Color(nsColor: .windowBackgroundColor).opacity(0.96))
    .background(violet.opacity(0.15)).clipShape(RoundedRectangle(cornerRadius: 19))
    .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(.secondary.opacity(0.25)))
  }
}
