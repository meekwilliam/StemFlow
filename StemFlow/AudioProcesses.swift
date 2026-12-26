import CoreAudio
import Foundation

/// Asks macOS which apps are using a microphone or playing sound. Needs no permission.
/// Results are nil before macOS 14.2, which cannot report this.
enum AudioProcesses {
    static func usingMicrophone() -> Set<String>? {
        guard #available(macOS 14.2, *) else { return nil }
        return bundleIDs(where: kAudioProcessPropertyIsRunningInput)
    }

    static func playingSound() -> Set<String>? {
        guard #available(macOS 14.2, *) else { return nil }
        return bundleIDs(where: kAudioProcessPropertyIsRunningOutput)
    }

    /// Leaves out ourselves, Flow and system sounds.
    static func others(in playing: Set<String>) -> Set<String> {
        playing.filter {
            $0 != Bundle.main.bundleIdentifier && !$0.hasPrefix(FlowControl.bundlePrefix) && $0 != "systemsoundserverd"
        }
    }

    @available(macOS 14.2, *)
    private static func bundleIDs(where running: AudioObjectPropertySelector) -> Set<String>? {
        var address = propertyAddress(kAudioHardwarePropertyProcessObjectList)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return nil }
        return Set(processes.filter { isOn(running, $0) }.map(bundleID))
    }

    private static func isOn(_ selector: AudioObjectPropertySelector, _ process: AudioObjectID) -> Bool {
        var address = propertyAddress(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    @available(macOS 14.2, *)
    private static func bundleID(_ process: AudioObjectID) -> String {
        var address = propertyAddress(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr else { return "" }
        return (value?.takeRetainedValue() as String?) ?? ""
    }

    private static func propertyAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }
}
