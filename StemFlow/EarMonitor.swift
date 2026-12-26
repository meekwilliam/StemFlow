import CoreAudio
import Foundation

/// Notices when an AirPod goes in or out of an ear. AirPods send the same "pause" for that as
/// for a stem press, so this is the only way to tell them apart.
///
/// The AirPods' audio device reports this without any permission, but Apple does not document it.
/// If it is missing, `isAvailable` is false and every pause counts as a press.
@MainActor
final class EarMonitor {
    enum Move { case removed, inserted }

    /// Called when an AirPod moves while the AirPods stay connected.
    var onMove: ((Move) -> Void)?
    private(set) var isAvailable = false
    private(set) var lastMove: Date?

    // Undocumented property codes and values.
    private static let detectionEnabled: AudioObjectPropertySelector = 0x6965_6465 // 'iede', 1 = on
    private static let placement: AudioObjectPropertySelector = 0x6965_7362 // 'iesb', one value per AirPod
    private static let inEar: UInt32 = 1 // 2 = out of the ear, 3 = in the case

    private var timer: Timer?
    private var device: AudioObjectID?
    private var lastCount: Int?
    private var ticksUntilSearch = 0
    private var listener: AudioObjectPropertyListenerBlock?

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        forgetDevice()
    }

    private func check() {
        if device == nil {
            // Looking through all devices is more work, so do it once a second.
            ticksUntilSearch -= 1
            guard ticksUntilSearch <= 0 else { return }
            ticksUntilSearch = 10
            device = AudioOutput.read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices)?
                .first { AudioOutput.read($0, Self.detectionEnabled) == [1] }
            if let device { listen(to: device) }
        }
        guard let device, let ears = AudioOutput.read(device, Self.placement), ears.count == 2,
              AudioOutput.read(device, Self.detectionEnabled) == [1]
        else { return forgetDevice() }

        isAvailable = true
        let count = ears.filter { $0 == Self.inEar }.count
        defer { lastCount = count }
        guard let lastCount, count != lastCount else { return }
        lastMove = Date()
        onMove?(count < lastCount ? .removed : .inserted)
    }

    /// The timer alone can be a tenth of a second late, long enough to hear sound from the Mac.
    private func listen(to device: AudioObjectID) {
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.check()
            }
        }
        var address = AudioOutput.propertyAddress(Self.placement)
        AudioObjectAddPropertyListenerBlock(device, &address, .main, listener)
        self.listener = listener
    }

    private func forgetDevice() {
        if let device, let listener {
            var address = AudioOutput.propertyAddress(Self.placement)
            AudioObjectRemovePropertyListenerBlock(device, &address, .main, listener)
        }
        listener = nil
        device = nil
        lastCount = nil
        isAvailable = false
    }
}
