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

    private var saved: SavedState?
    private let queue = DispatchQueue(label: "dev.ruspher.ducker", qos: .userInteractive)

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
    func restoreSync() {
        queue.sync {
            performRestore()
        }
    }

    private func performDuck() {
        guard saved == nil else { return }
        guard let deviceID = defaultOutputDevice() else { return }
        guard !isMuted(deviceID) else { return }
        guard let current = volume(of: deviceID), current > 0.08 else { return }

        let target = min(current * 0.2, 0.12)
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
        if let current = volume(of: state.deviceID),
           abs(current - state.duckedVolume) > 0.03 {
            Log.write(String(format: "audio duck restore skipped (user changed volume to %.2f)", current))
            return
        }

        _ = setVolume(state.originalVolume, on: state.deviceID)
        Log.write(String(format: "audio duck restore: %.2f", state.originalVolume))
    }

    // MARK: - CoreAudio helpers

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
