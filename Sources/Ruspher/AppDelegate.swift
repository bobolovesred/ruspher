import AppKit

/// Thin NSApplicationDelegate facade over `AppComposition`.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let composition = AppComposition()

    func applicationDidFinishLaunching(_ notification: Notification) {
        composition.start()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        composition.open(urls: urls)
    }

    func applicationWillTerminate(_ notification: Notification) {
        composition.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        composition.handleReopen(hasVisibleWindows: flag)
    }
}
