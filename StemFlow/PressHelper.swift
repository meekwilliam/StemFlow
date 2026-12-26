import Darwin
import Foundation

/// Receives AirPods presses in a second, invisible copy of StemFlow.
///
/// While a process is set up to receive play and pause, macOS may keep sending them there even
/// after it steps aside. To pause or play another app we need to be out of the way completely,
/// and closing the process that receives them is the only way that always works.
@MainActor
final class PressHelper {
    enum MediaCommand: UInt32 { case play = 0, pause = 1 }

    static let argument = "--receive-presses"

    /// Called for each single press, and also when an AirPod is taken out or put in.
    var onPress: (() -> Void)?

    private var process: Process?
    private var isWanted = false
    private var watch: Timer?
    private var playedLately = false

    /// Returns false if the helper could not start.
    @discardableResult
    func start() -> Bool {
        isWanted = true
        if watch == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.playedLately = Self.isOtherAudioPlayingNow }
            }
            RunLoop.main.add(timer, forMode: .common)
            watch = timer
        }
        return process != nil || launch()
    }

    func stop() {
        isWanted = false
        watch?.invalidate()
        watch = nil
        close()
    }

    /// Whether another app is making sound, or was within the last second.
    var isOtherAudioPlaying: Bool { playedLately || Self.isOtherAudioPlayingNow }

    /// True if macOS cannot say.
    private static var isOtherAudioPlayingNow: Bool {
        guard let playing = AudioProcesses.playingSound() else { return true }
        return !AudioProcesses.others(in: playing).isEmpty
    }

    /// macOS sends the command to the app that played last, which is the other app once the helper is gone.
    func sendToOtherApp(_ command: MediaCommand) async {
        guard isWanted, let send = Self.sendCommand else { return }
        close()
        // Send it twice in case macOS is slow to notice. Repeating play or pause changes nothing.
        for _ in 1...2 {
            try? await Task.sleep(nanoseconds: 150_000_000)
            _ = send(command.rawValue, nil)
        }
        try? await Task.sleep(nanoseconds: 200_000_000)
        if isWanted, process == nil { launch() }
    }

    @discardableResult
    private func launch() -> Bool {
        let process = Process()
        process.executableURL = Bundle.main.executableURL
        process.arguments = [Self.argument]
        process.standardInput = Pipe() // closes when we quit or crash, which ends the helper too
        let output = Pipe()
        process.standardOutput = output
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let presses = handle.availableData.count // one byte for each press
            if presses == 0 { handle.readabilityHandler = nil }
            Task { @MainActor in
                for _ in 0..<presses { self?.onPress?() }
            }
        }
        process.terminationHandler = { [weak self] ended in
            Task { @MainActor in self?.helperEnded(ended) }
        }
        do {
            try process.run()
        } catch {
            NSLog("StemFlow: helper failed: \(error)")
            return false
        }
        self.process = process
        return true
    }

    private func close() {
        guard let process else { return }
        self.process = nil
        kill(process.processIdentifier, SIGKILL)
        process.waitUntilExit()
    }

    /// Starts it again if it ended by itself.
    private func helperEnded(_ ended: Process) {
        guard ended === process else { return }
        process = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                if let self, self.isWanted, self.process == nil { self.launch() }
            }
        }
    }

    /// From a private framework, so it may be missing on some macOS versions.
    private static let sendCommand: (@convention(c) (UInt32, CFDictionary?) -> Bool)? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW),
              let symbol = dlsym(library, "MRMediaRemoteSendCommand") else { return nil }
        return unsafeBitCast(symbol, to: (@convention(c) (UInt32, CFDictionary?) -> Bool).self)
    }()

    // MARK: In the helper process

    /// Runs the helper. Never returns.
    static func runHelper() -> Never {
        let claimer = NowPlayingClaimer()
        claimer.onPress = { FileHandle.standardOutput.write(Data([1])) }
        guard claimer.claim() else { exit(1) }
        FileHandle.standardInput.readabilityHandler = { handle in
            if handle.availableData.isEmpty { exit(0) } // StemFlow is gone
        }
        RunLoop.main.run()
        exit(0)
    }
}
