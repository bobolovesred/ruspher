import AppKit
import CoreGraphics

enum TriggerKey: String, CaseIterable, Identifiable, Codable {
    case rightOption
    case leftOption
    case rightCommand
    case fn
    case rightShift
    case leftControl

    var id: String { rawValue }

    var keyCode: UInt16 {
        switch self {
        case .rightOption: return 61
        case .leftOption: return 58
        case .rightCommand: return 54
        case .fn: return 63
        case .rightShift: return 60
        case .leftControl: return 59
        }
    }

    var modifierFlag: NSEvent.ModifierFlags {
        switch self {
        case .rightOption, .leftOption: return .option
        case .rightCommand: return .command
        case .fn: return .function
        case .rightShift: return .shift
        case .leftControl: return .control
        }
    }

    var title: String {
        switch self {
        case .rightOption: return L10n.tr("trigger.right_option")
        case .leftOption: return L10n.tr("trigger.left_option")
        case .rightCommand: return L10n.tr("trigger.right_command")
        case .fn: return L10n.tr("trigger.fn")
        case .rightShift: return L10n.tr("trigger.right_shift")
        case .leftControl: return L10n.tr("trigger.left_control")
        }
    }

    var shortLabel: String {
        switch self {
        case .rightOption: return L10n.tr("trigger.short.right_option")
        case .leftOption: return L10n.tr("trigger.short.left_option")
        case .rightCommand: return L10n.tr("trigger.short.right_command")
        case .fn: return L10n.tr("trigger.short.fn")
        case .rightShift: return L10n.tr("trigger.short.right_shift")
        case .leftControl: return L10n.tr("trigger.short.left_control")
        }
    }
}

/// Global hold-to-talk and double-tap hands-free on the configured modifier key, Esc to cancel.
final class HotkeyMonitor {
    var onPress: (() -> Void)?
    var onTranslatePress: (() -> Void)?
    var onUpgradeToTranslate: (() -> Void)?
    var onRelease: (() -> Void)?
    var onHandsFreeLock: (() -> Void)?
    /// Called when a non-modifier key is pressed shortly after holding the trigger key
    /// (e.g. Option+Left Arrow, Option+Backspace), so shortcuts cancel dictation cleanly.
    var onChordInterrupt: (() -> Void)?
    /// Returns true if an active dictation was cancelled (so Esc should be consumed).
    var onCancel: (() -> Bool)?
    /// Optional feedback used on the second tap of a double-tap: returns whether
    /// the press callback actually started a recording. Returning `false` prevents
    /// engaging a hands-free lock without a recording (e.g. while the coordinator
    /// is still busy transcribing the first tap). `nil` preserves legacy behaviour.
    var didStartRecording: (() -> Bool)?

    var triggerKey: TriggerKey = .rightOption {
        didSet {
            guard triggerKey != oldValue else { return }
            finishActiveSessionForReset()
        }
    }

    private var globalFlags: Any?
    private var localFlags: Any?
    private var globalKeys: Any?
    private var localKeys: Any?
    private var escapeEventTap: CFMachPort?
    private var escapeRunLoopSource: CFRunLoopSource?

    private var isDown = false
    private var isLocked = false
    private var ignoreNextRelease = false
    private var lastPressAt: Date?
    private var lastQuickTapAt: Date?
    /// Set while invoking `onRelease`. `resetLock()` is called from the
    /// coordinator's `endDictation()` during that callback; it must not erase the
    /// quick-tap timestamp that enables double-tap hands-free locking.
    private var isInReleaseCallback = false

    private let escapeKeyCode: UInt16 = 53
    private let leftShiftKeyCode: UInt16 = 56
    private let rightShiftKeyCode: UInt16 = 60
    // Must match DictationCoordinator's short-tap threshold (`duration > 0.25`),
    // otherwise a 0.26–0.32s tap is remembered as a quick tap by the monitor but
    // dropped as too short by the coordinator.
    private let maxQuickTapDuration: TimeInterval = 0.25
    private let doubleTapWindow: TimeInterval = 0.40
    private let chordInterruptWindow: TimeInterval = 0.60

    private func isTranslateModifierPresent(in flags: NSEvent.ModifierFlags) -> Bool {
        if triggerKey == .rightShift {
            return flags.contains(.option)
        }
        return flags.contains(.shift)
    }

    private func isTranslateModifierKeyCode(_ keyCode: UInt16) -> Bool {
        if triggerKey == .rightShift {
            return keyCode == TriggerKey.rightOption.keyCode || keyCode == TriggerKey.leftOption.keyCode
        }
        return keyCode == leftShiftKeyCode || keyCode == rightShiftKeyCode
    }

    func start() {
        // Idempotent: calling start() twice must not install duplicate monitors.
        guard globalFlags == nil, localFlags == nil, globalKeys == nil, localKeys == nil, escapeEventTap == nil else {
            return
        }
        globalFlags = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlags(event)
        }
        localFlags = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlags(event)
            return event
        }

        if !installEscapeEventTap() {
            globalKeys = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.processKeyDown(keyCode: event.keyCode, now: Date())
            }
            localKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return self.processKeyDown(keyCode: event.keyCode, now: Date()) ? nil : event
            }
        }
    }

    private func installEscapeEventTap() -> Bool {
        guard escapeEventTap == nil else { return true }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(userInfo).takeUnretainedValue()

            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = monitor.escapeEventTap {
                    CGEvent.tapEnable(tap: tap, enable: true)
                }
                return Unmanaged.passUnretained(event)
            }

            guard type == .keyDown else {
                return Unmanaged.passUnretained(event)
            }

            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if monitor.processKeyDown(keyCode: keyCode, now: Date()) {
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: refcon
        ) else {
            Log.write("hotkey: CGEventTap unavailable, falling back to NSEvent monitor for Esc")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        escapeEventTap = tap
        escapeRunLoopSource = source
        Log.write("hotkey: installed CGEventTap for Esc cancellation")
        return true
    }

    private func removeEscapeEventTap() {
        if let source = escapeRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            escapeRunLoopSource = nil
        }
        if let tap = escapeEventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            escapeEventTap = nil
        }
    }

    func stop() {
        stop(notifyActive: true)
    }

    private func stop(notifyActive: Bool) {
        removeEscapeEventTap()
        if let globalFlags { NSEvent.removeMonitor(globalFlags) }
        if let localFlags { NSEvent.removeMonitor(localFlags) }
        if let globalKeys { NSEvent.removeMonitor(globalKeys) }
        if let localKeys { NSEvent.removeMonitor(localKeys) }
        globalFlags = nil
        localFlags = nil
        globalKeys = nil
        localKeys = nil

        let wasActive = isDown || isLocked
        resetStateFields()
        guard notifyActive, wasActive else { return }
        // Finishing a recording that is still running when monitoring stops
        // (e.g. PermissionsCoordinator restart after granting Accessibility).
        if onCancel?() != true {
            onRelease?()
        }
    }

    deinit {
        stop(notifyActive: false)
    }

    func resetLock() {
        isLocked = false
        if isInReleaseCallback {
            if !isDown {
                ignoreNextRelease = false
            }
            return
        }
        lastPressAt = nil
        lastQuickTapAt = nil
        // If the trigger is still held when the recording is cancelled/reset,
        // suppress its eventual release so it cannot start a new quick-tap window.
        ignoreNextRelease = isDown
    }

    private func resetStateFields() {
        isDown = false
        isLocked = false
        ignoreNextRelease = false
        lastPressAt = nil
        lastQuickTapAt = nil
        isInReleaseCallback = false
    }

    private func finishActiveSessionForReset() {
        let wasActive = isDown || isLocked
        resetStateFields()
        guard wasActive else { return }
        if onCancel?() != true {
            onRelease?()
        }
    }

    /// Returns true if the key event should be consumed (Esc during active dictation).
    @discardableResult
    func processKeyDown(keyCode: UInt16, now: Date = Date()) -> Bool {
        if keyCode == escapeKeyCode {
            if onCancel?() == true {
                resetLock()
                return true
            }
            return false
        }

        // If the user presses a regular key shortly after holding the trigger modifier
        // (e.g. Option+Left Arrow, Option+Backspace, Cmd+C), abort silently without
        // consuming the shortcut and ignore the upcoming modifier release.
        if isDown,
           !isLocked,
           keyCode != triggerKey.keyCode,
           !isTranslateModifierKeyCode(keyCode),
           let pressedAt = lastPressAt,
           now.timeIntervalSince(pressedAt) <= chordInterruptWindow {
            ignoreNextRelease = true
            lastQuickTapAt = nil
            lastPressAt = nil
            onChordInterrupt?()
        }
        return false
    }

    private func handleFlags(_ event: NSEvent) {
        processFlagsChange(keyCode: event.keyCode, modifierFlags: event.modifierFlags, now: Date())
    }

    func processFlagsChange(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags, now: Date = Date()) {
        if isDown && isTranslateModifierKeyCode(keyCode) && isTranslateModifierPresent(in: modifierFlags) {
            onUpgradeToTranslate?()
            return
        }

        guard keyCode == triggerKey.keyCode else { return }
        let isDownNow = modifierFlags.contains(triggerKey.modifierFlag)
        let translateHeld = isTranslateModifierPresent(in: modifierFlags)

        if isDownNow && !isDown {
            isDown = true

            if isLocked {
                // Single tap while in hands-free mode finishes dictation immediately.
                isLocked = false
                ignoreNextRelease = true
                lastQuickTapAt = nil
                onRelease?()
                return
            }

            if let lastTap = lastQuickTapAt, now.timeIntervalSince(lastTap) <= doubleTapWindow {
                // Second tap within window engages hands-free lock, unless the
                // coordinator reports that no recording actually started.
                lastQuickTapAt = nil
                lastPressAt = nil
                if translateHeld, let onTranslatePress {
                    onTranslatePress()
                } else {
                    onPress?()
                }
                if let didStartRecording, !didStartRecording() {
                    ignoreNextRelease = true
                    return
                }
                isLocked = true
                onHandsFreeLock?()
                return
            }

            lastPressAt = now
            if translateHeld, let onTranslatePress {
                onTranslatePress()
            } else {
                onPress?()
            }
        } else if !isDownNow && isDown {
            isDown = false

            if ignoreNextRelease {
                ignoreNextRelease = false
                return
            }

            if isLocked {
                // Releasing the second tap keeps recording running hands-free.
                return
            }

            if let pressedAt = lastPressAt, now.timeIntervalSince(pressedAt) <= maxQuickTapDuration {
                lastQuickTapAt = now
            } else {
                lastQuickTapAt = nil
            }
            lastPressAt = nil
            isInReleaseCallback = true
            onRelease?()
            isInReleaseCallback = false
        }
    }
}
