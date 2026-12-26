import AVFoundation
import MediaPlayer

/// Makes this app the system's "now playing" app, so AirPods presses come here.
///
/// macOS gives that spot to the app that most recently started playing audio, so we loop
/// a silent clip and report ourselves as playing. Other apps take the spot when they start or
/// resume, so we announce ourselves again when that may have happened.
///
/// This runs in the helper process, see `PressHelper`.
@MainActor
final class NowPlayingClaimer {
    /// Called on the main actor for each single press, and also when an AirPod is taken out.
    var onPress: (() -> Void)?

    private var player: AVAudioPlayer?
    private var keepSpotTimer: Timer?
    private var othersPlaying: Set<String> = []
    private var secondsSinceAnnounce = 0
    private var lastPress: TimeInterval = 0

    /// One physical press can arrive as more than one command; ignore repeats this close together.
    private let debounce: TimeInterval = 0.4

    /// Takes the now playing spot. Safe to call again to take it back from another app.
    /// Returns false if the silent audio could not start.
    @discardableResult
    func claim() -> Bool {
        release()

        do {
            let player = try AVAudioPlayer(data: Self.silentWAV())
            player.numberOfLoops = -1
            guard player.play() else { return false }
            self.player = player
        } catch {
            NSLog("StemFlow: silent audio failed: \(error)")
            return false
        }

        // AirPods may send toggle, play or pause depending on what they think is happening.
        let center = MPRemoteCommandCenter.shared()
        for command in [center.togglePlayPauseCommand, center.playCommand, center.pauseCommand] {
            command.isEnabled = true
            // The system does not promise which thread this runs on, so hop to the main actor.
            command.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in self?.handlePress() }
                return .success
            }
        }
        // AirPods send "next track" for a double press. Accept it and do nothing; if it is
        // unavailable, a double press starts or stops Flow instead.
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { @Sendable _ in .success }
        publishPlaying()

        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkSpot() }
        }
        RunLoop.main.add(timer, forMode: .common) // also while the menu is open
        keepSpotTimer = timer
        return true
    }

    /// Gives the spot up, so presses go to Music and other apps again.
    func release() {
        keepSpotTimer?.invalidate()
        keepSpotTimer = nil
        let center = MPRemoteCommandCenter.shared()
        for command in [center.togglePlayPauseCommand, center.playCommand, center.pauseCommand, center.nextTrackCommand] {
            command.removeTarget(nil)
            command.isEnabled = false
        }
        player?.stop()
        player = nil
        let info = MPNowPlayingInfoCenter.default()
        info.nowPlayingInfo = nil
        info.playbackState = .stopped
    }

    /// macOS does not say who has the spot, so go by which other apps are making sound:
    /// announce when that changes, and now and then while they play in case one paused and resumed.
    private func checkSpot() {
        secondsSinceAnnounce += 1
        guard let playing = AudioProcesses.playingSound() else {
            if secondsSinceAnnounce >= 5 { announce() }
            return
        }
        let others = AudioProcesses.others(in: playing)
        if others != othersPlaying || (!others.isEmpty && secondsSinceAnnounce >= 5) { announce() }
        othersPlaying = others
    }

    /// Going from paused to playing is what makes macOS hand the spot back.
    private func announce() {
        secondsSinceAnnounce = 0
        if player?.isPlaying == false { player?.play() }
        MPNowPlayingInfoCenter.default().playbackState = .paused
        publishPlaying()
    }

    private func handlePress() {
        guard player != nil else { return } // released while the command was in flight
        // Never really pause: staying in "playing" keeps the spot for the next press.
        if player?.isPlaying == false { player?.play() }
        publishPlaying()

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPress > debounce else { return }
        lastPress = now
        onPress?()
    }

    private func publishPlaying() {
        let info = MPNowPlayingInfoCenter.default()
        info.nowPlayingInfo = [
            MPMediaItemPropertyTitle: "StemFlow",
            MPMediaItemPropertyArtist: "AirPods press controls Wispr Flow",
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
        ]
        info.playbackState = .playing
    }

    /// Two seconds of 16-bit mono silence as an in-memory WAV file.
    private static func silentWAV() -> Data {
        let sampleRate: UInt32 = 44_100
        let byteCount = sampleRate * 2 * 2
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: "RIFF".utf8)
        append(36 + byteCount)
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))             // fmt chunk size
        append(UInt16(1))              // PCM
        append(UInt16(1))              // channels
        append(sampleRate)
        append(sampleRate * 2)         // bytes per second
        append(UInt16(2))              // bytes per frame
        append(UInt16(16))             // bits per sample
        data.append(contentsOf: "data".utf8)
        append(byteCount)
        data.append(Data(count: Int(byteCount)))
        return data
    }
}
