import AppKit

/// Global hold-to-talk on the right Option key, Esc to cancel.
final class HotkeyMonitor {
    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?
    var onCancel: (() -> Void)?

    private var globalFlags: Any?
    private var localFlags: Any?
    private var globalKeys: Any?
    private var localKeys: Any?
    private var isDown = false

    // Right Option only. Left Option must stay available for normal macOS input.
    private let triggerKeyCode: UInt16 = 61
    private let escapeKeyCode: UInt16 = 53

    func start() {
        globalFlags = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlags(event)
        }
        localFlags = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlags(event)
            return event
        }

        globalKeys = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == self.escapeKeyCode else { return }
            self.onCancel?()
        }
        localKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == self.escapeKeyCode else { return event }
            self.onCancel?()
            return nil
        }
    }

    func stop() {
        if let globalFlags { NSEvent.removeMonitor(globalFlags) }
        if let localFlags { NSEvent.removeMonitor(localFlags) }
        if let globalKeys { NSEvent.removeMonitor(globalKeys) }
        if let localKeys { NSEvent.removeMonitor(localKeys) }
        globalFlags = nil
        localFlags = nil
        globalKeys = nil
        localKeys = nil
        isDown = false
    }

    private func handleFlags(_ event: NSEvent) {
        guard event.keyCode == triggerKeyCode else { return }
        let isDownNow = event.modifierFlags.contains(.option)

        if isDownNow && !isDown {
            isDown = true
            onPress?()
        } else if !isDownNow && isDown {
            isDown = false
            onRelease?()
        }
    }
}
