import Carbon.HIToolbox
import AppKit

/// Reliable system-wide hotkeys via Carbon `RegisterEventHotKey`.
/// Works without Input Monitoring; only Accessibility is needed for insertion.
final class GlobalHotkey {
    struct Binding {
        let id: UInt32
        let keyCode: UInt32
        let modifiers: UInt32
    }

    static let toggleDictationID: UInt32 = 1
    static let pasteLastID: UInt32 = 2
    static let quickHistoryID: UInt32 = 3
    static let translateDictationID: UInt32 = 4
    static let commandModeID: UInt32 = 5
    static let scratchpadID: UInt32 = 6

    private static let signature: OSType = 0x52535048 // 'RSPH'

    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var eventHandler: EventHandlerRef?
    private var handlers: [UInt32: () -> Void] = [:]
    private(set) var failedBindings: Set<UInt32> = []

    /// Legacy single-hotkey hook mapped to `⌃⌥Space` toggle dictation.
    var onTrigger: (() -> Void)? {
        get { handlers[Self.toggleDictationID] }
        set { handlers[Self.toggleDictationID] = newValue }
    }

    func setHandler(id: UInt32, handler: @escaping () -> Void) {
        handlers[id] = handler
    }

    func register() {
        ensureHandlerInstalled()
        failedBindings.removeAll()
        register(Binding(
            id: Self.toggleDictationID,
            keyCode: UInt32(kVK_Space),
            modifiers: UInt32(controlKey | optionKey)
        ))
        register(Binding(
            id: Self.pasteLastID,
            keyCode: UInt32(kVK_ANSI_V),
            modifiers: UInt32(controlKey | optionKey)
        ))
        register(Binding(
            id: Self.quickHistoryID,
            keyCode: UInt32(kVK_ANSI_H),
            modifiers: UInt32(controlKey | optionKey)
        ))
        register(Binding(
            id: Self.translateDictationID,
            keyCode: UInt32(kVK_ANSI_T),
            modifiers: UInt32(controlKey | optionKey)
        ))
        register(Binding(
            id: Self.commandModeID,
            keyCode: UInt32(kVK_ANSI_E),
            modifiers: UInt32(controlKey | optionKey)
        ))
        register(Binding(
            id: Self.scratchpadID,
            keyCode: UInt32(kVK_ANSI_N),
            modifiers: UInt32(controlKey | optionKey)
        ))
    }

    private func ensureHandlerInstalled() {
        guard eventHandler == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, event, userData -> OSStatus in
            guard let userData, let event else { return noErr }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == GlobalHotkey.signature else {
                return noErr
            }
            let monitor = Unmanaged<GlobalHotkey>.fromOpaque(userData).takeUnretainedValue()
            let id = hotKeyID.id
            DispatchQueue.main.async {
                monitor.handlers[id]?()
            }
            return noErr
        }

        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )
        if handlerStatus != noErr {
            Log.write("global hotkey handler registration failed: \(handlerStatus)")
        }
    }

    private func register(_ binding: Binding) {
        guard hotKeyRefs[binding.id] == nil else { return }
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: binding.id)
        let status = RegisterEventHotKey(
            binding.keyCode,
            binding.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRefs[binding.id] = ref
            failedBindings.remove(binding.id)
        } else {
            failedBindings.insert(binding.id)
            Log.write("global hotkey registration failed id=\(binding.id) status=\(status)")
        }
    }

    func unregister() {
        for ref in hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        failedBindings.removeAll()
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
    }
}
