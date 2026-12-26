import CoreAudio
import Foundation

/// The Mac's sound output. Needs no permission.
@MainActor
enum AudioOutput {
    private static let mutedKey = "speakersMutedByStemFlow"

    /// Whether sound is going to a Bluetooth device such as AirPods.
    static var isBluetooth: Bool {
        guard let device = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)?.first
        else { return false }
        return read(device, kAudioDevicePropertyTransportType) == [kAudioDeviceTransportTypeBluetooth]
    }

    /// Silences the Mac's own speakers, unless they are muted already.
    static func muteSpeakers() {
        guard let speakers, read(speakers, kAudioDevicePropertyMute, output: true) == [0] else { return }
        // Remember it on disk, so the sound comes back even if StemFlow is stopped halfway.
        UserDefaults.standard.set(true, forKey: mutedKey)
        setMute(true, speakers)
    }

    /// Undoes `muteSpeakers`. Does nothing if StemFlow did not mute them.
    static func restoreSpeakers() {
        guard UserDefaults.standard.bool(forKey: mutedKey), let speakers else { return }
        setMute(false, speakers)
        UserDefaults.standard.set(false, forKey: mutedKey)
    }

    private static var speakers: AudioObjectID? {
        read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)?.first {
            read($0, kAudioDevicePropertyTransportType) == [kAudioDeviceTransportTypeBuiltIn]
                && read($0, kAudioDevicePropertyStreams, output: true) != nil
        }
    }

    private static func setMute(_ muted: Bool, _ device: AudioObjectID) {
        var address = propertyAddress(kAudioDevicePropertyMute, output: true)
        var value: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    /// Reads a property made of 32-bit numbers. Nil if the device does not have it.
    static func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, output: Bool = false) -> [UInt32]? {
        var address = propertyAddress(selector, output: output)
        var size: UInt32 = 0
        guard AudioObjectHasProperty(object, &address),
              AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size >= 4 else { return nil }
        var values = [UInt32](repeating: 0, count: Int(size) / 4)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &values) == noErr else { return nil }
        return values
    }

    static func propertyAddress(_ selector: AudioObjectPropertySelector, output: Bool = false) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }
}
