import AudioToolbox
import CoreAudio
import Foundation

/// Smoothly lowers the system output volume while dictating and restores it
/// afterwards, unless the user manually changed volume in the meantime.
final class AudioDucker {
    private struct SavedState {
        let deviceID: AudioDeviceID
        let originalVolume: Float32
        let duckedVolume: Float32
    }

    static let minimumDuckableVolume: Float32 = 0.08
    static let restoreTolerance: Float32 = 0.03

    private var saved: SavedState?
    let queue = DispatchQueue(label: "dev.ruspher.ducker", qos: .userInteractive)
    private let queueKey = DispatchSpecificKey<UInt8>()
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?

    init() {
        queue.setSpecific(key: queueKey, value: 1)
        installDefaultDeviceListener()
    }

    deinit {
        removeDefaultDeviceListener()
    }

    func duck() {
        queue.async { [weak self] in
            self?.performDuck()
        }
    }

    func restore() {
        queue.async { [weak self] in
            self?.performRestore()
        }
    }

    /// Blocks briefly so volume is restored before `_exit(0)`.
    /// Safe to call even when already executing on the ducker queue.
    func restoreSync() {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            performRestore()
        } else {
            queue.sync {
                performRestore()
            }
        }
    }

    // MARK: - Pure volume helpers (testable)

    /// Returns the ducked target volume for a given current volume, or `nil`
    /// when the current volume is already too low to duck safely.
    static func duckedVolume(for current: Float32) -> Float32? {
        guard current.isFinite, current > minimumDuckableVolume else { return nil }
        return max(0, min(1, min(current * 0.2, 0.12)))
    }

    /// Returns the volume to restore, or `nil` when the user manually changed
    /// the device volume during dictation (so we should not overwrite it).
    static func restoredVolume(
        original: Float32,
        current: Float32,
        ducked: Float32,
        tolerance: Float32 = restoreTolerance
    ) -> Float32? {
        guard current.isFinite, abs(current - ducked) <= tolerance else { return nil }
        return max(0, min(1, original))
    }

    // MARK: - Queue-confined state transitions

    private func performDuck() {
        guard saved == nil else { return }
        guard let deviceID = defaultOutputDevice() else { return }
        guard !isMuted(deviceID) else { return }
        guard let current = volume(of: deviceID),
              let target = Self.duckedVolume(for: current) else { return }
        guard setVolume(target, on: deviceID) else { return }

        saved = SavedState(
            deviceID: deviceID,
            originalVolume: current,
            duckedVolume: target
        )
        Log.write(String(format: "audio duck: %.2f -> %.2f", current, target))
    }

    private func performRestore() {
        guard let state = saved else { return }
        saved = nil

        // Respect manual volume adjustments made by the user during dictation.
        guard let current = volume(of: state.deviceID) else { return }
        guard let target = Self.restoredVolume(
            original: state.originalVolume,
            current: current,
            ducked: state.duckedVolume
        ) else {
            Log.write(String(format: "audio duck restore skipped (user changed volume to %.2f)", current))
            return
        }

        _ = setVolume(target, on: state.deviceID)
        Log.write(String(format: "audio duck restore: %.2f", target))
    }

    private func handleDefaultOutputDeviceChange() {
        guard let state = saved else { return }
        guard let currentDevice = defaultOutputDevice() else {
            performRestore()
            return
        }
        guard currentDevice != state.deviceID else { return }

        Log.write("audio duck: default output device changed; transferring duck")
        performRestore()
        performDuck()
    }

    // MARK: - CoreAudio helpers

    private func installDefaultDeviceListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.handleDefaultOutputDeviceChange()
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            queue,
            block
        )
        if status == noErr {
            defaultDeviceListener = block
        }
    }

    private func removeDefaultDeviceListener() {
        guard let block = defaultDeviceListener else { return }
        defaultDeviceListener = nil
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            queue,
            block
        )
    }

    private func defaultOutputDevice() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    private func volumeAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private func isMuted(_ deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return false }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted)
        return status == noErr && muted != 0
    }

    private func volume(of deviceID: AudioDeviceID) -> Float32? {
        var address = volumeAddress()
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private func setVolume(_ value: Float32, on deviceID: AudioDeviceID) -> Bool {
        var address = volumeAddress()
        guard AudioObjectHasProperty(deviceID, &address) else { return false }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr,
              settable.boolValue else {
            return false
        }
        var clamped = max(0, min(1, value))
        let size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &clamped) == noErr
    }
}
