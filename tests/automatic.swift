import Foundation

@main struct AutomaticTests {
    static func main() {
        let suite = "test.AutomaticUploads." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        for (files, clips) in [(true, false), (false, true), (true, true), (false, false)] {
            prefs.removePersistentDomain(forName: suite)
            prefs.set(files, forKey: "autoUpload")
            prefs.set(clips, forKey: "autoClipboard")
            var a = AutomaticUploads(prefs)
            precondition(a.enabled == files)
            a.enabled = false
            precondition(!a.watchFolder && !a.watchClipboard)
            a.save(prefs)
            var b = AutomaticUploads(prefs)
            precondition(!b.enabled && b.screenshots == files && b.clipboard == clips)
            if b.hasSource {
                b.enabled = true
                precondition(b.watchFolder == files && b.watchClipboard == clips)
                b.save(prefs)
                let resumed = AutomaticUploads(prefs)
                precondition(resumed.watchFolder == files && resumed.watchClipboard == clips)
            }
            b.clipboard = false
            b.screenshots = false
            precondition(!b.enabled)
            b.clipboard = true
            precondition(!b.enabled && !b.watchClipboard)
            b.enabled = true
            precondition(!b.watchFolder && b.watchClipboard)
        }
        let old = WatchSession()
        old.cancel()
        precondition(!old.start { fatalError("Queued upload must not run") })
        let current = WatchSession()
        precondition(current.start {})
        precondition(!old.active)
        print("Automatic switches, persistence, queue cancellation OK")
    }
}
