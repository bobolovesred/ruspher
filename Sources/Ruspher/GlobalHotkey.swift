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

    /// Context passed to Carbon as an opaque pointer. It keeps a weak reference
    /// to the owner so an accidentally delayed callback can never dereference a
    /// freed `GlobalHotkey` instance.
    private final class CallbackContext {
        weak var owner: GlobalHotkey?
        init(owner: GlobalHotkey) { self.owner = owner }
    }

    private let stateLock = NSLock()
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]
    private var eventHandler: EventHandlerRef?
    private var callbackContext: Unmanaged<CallbackContext>?
    private var handlers: [UInt32: () -> Void] = [:]
    private(set) var failedBindings: Set<UInt32> = []

    /// Legacy single-hotkey hook mapped to `⌃⌥Space` toggle dictation.
    var onTrigger: (() -> Void)? {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return handlers[Self.toggleDictationID]
        }
        set {
            stateLock.lock()
            handlers[Self.toggleDictationID] = newValue
            stateLock.unlock()
        }
    }

    func setHandler(id: UInt32, handler: @escaping () -> Void) {
        stateLock.lock()
        handlers[id] = handler
        stateLock.unlock()
    }

    private func triggerHandler(id: UInt32) {
        stateLock.lock()
        let handler = handlers[id]
        stateLock.unlock()
        handler?()
    }

    func register() {
        stateLock.lock()
        defer { stateLock.unlock() }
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
            keyCode: UInt32(kVK_ANSI_Slash),
            modifiers: UInt32(optionKey)
        ))
        register(Binding(
            id: Self.scratchpadID,
            keyCode: UInt32(kVK_ANSI_N),
            modifiers: UInt32(controlKey | optionKey)
        ))
    }

    /// Must be called with `stateLock` held.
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
            let context = Unmanaged<CallbackContext>.fromOpaque(userData).takeUnretainedValue()
            guard let monitor = context.owner else { return noErr }
            let id = hotKeyID.id
            DispatchQueue.main.async { [weak monitor] in
                monitor?.triggerHandler(id: id)
            }
            return noErr
        }

        let context = Unmanaged.passRetained(CallbackContext(owner: self))
        var newHandler: EventHandlerRef?
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            context.toOpaque(),
            &newHandler
        )
        if handlerStatus == noErr {
            eventHandler = newHandler
            callbackContext = context
        } else {
            context.release()
            Log.write("global hotkey handler registration failed: \(handlerStatus)")
        }
    }

    /// Must be called with `stateLock` held.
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
        if Thread.isMainThread {
            unregisterOnMain()
        } else {
            // Carbon event handlers are invoked on the main thread; removing the
            // handler and releasing its context on main avoids racing a callback.
            DispatchQueue.main.sync {
                self.unregisterOnMain()
            }
        }
    }

    private func unregisterOnMain() {
        stateLock.lock()
        defer { stateLock.unlock() }
        for ref in hotKeyRefs.values {
            UnregisterEventHotKey(ref)
        }
        hotKeyRefs.removeAll()
        failedBindings.removeAll()
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
        if let callbackContext {
            self.callbackContext = nil
            callbackContext.release()
        }
    }

    deinit {
        unregister()
    }
}
