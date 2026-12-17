import Foundation

struct AutomaticUploads {
    var screenshots: Bool { didSet { if !hasSource { enabled = false } } }
    var clipboard: Bool { didSet { if !hasSource { enabled = false } } }
    var enabled: Bool
    var hasSource: Bool { screenshots || clipboard }
    var watchFolder: Bool { enabled && screenshots }
    var watchClipboard: Bool { enabled && clipboard }

    init(_ defaults: UserDefaults = .standard) {
        let folder = defaults.object(forKey: "autoUpload") as? Bool ?? true
        let copied = defaults.bool(forKey: "autoClipboard")
        screenshots = folder
        clipboard = copied
        // The previous panel switch controlled autoUpload only. Respect an explicit Off.
        enabled = (folder || copied) && (defaults.object(forKey: "automaticEnabled") as? Bool ?? folder)
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(enabled && hasSource, forKey: "automaticEnabled")
        defaults.set(screenshots, forKey: "autoUpload")
        defaults.set(clipboard, forKey: "autoClipboard")
    }
}

// A new session on every enable prevents old queued work from starting after a quick off/on.
final class WatchSession {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.withLock { cancelled = true } }
    var active: Bool { lock.withLock { !cancelled } }
    func start(_ action: () throws -> Void) rethrows -> Bool {
        try lock.withLock {
            guard !cancelled else { return false }
            try action()
            return true
        }
    }
}
