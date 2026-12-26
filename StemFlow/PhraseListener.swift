import AVFoundation
import Speech

/// Listens for "press enter" at the end of what is being said.
///
/// Flow only acts on "press enter" once dictation ends, so something else has to notice the
/// words and end it. Speech is recognized on this Mac only; nothing is saved or sent.
@MainActor
final class PhraseListener {
    /// Called once when the phrase was said and nothing followed it.
    var onPhrase: (() -> Void)?

    /// How long the phrase must stay last, so "press enter to continue" does not count.
    private let settleTime: TimeInterval = 0.8

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var session: AVCaptureSession?
    private var feeder: Feeder?
    private var task: SFSpeechRecognitionTask?
    private var settle: Timer?
    private var generation = 0

    /// Asks for the two permissions if needed. Returns nil if ready, otherwise what is missing.
    static func requestAccess() async -> String? {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { return "Microphone not allowed" }
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { @Sendable in continuation.resume(returning: $0) }
        }
        return speech == .authorized ? nil : "Speech recognition not allowed"
    }

    /// Returns nil if listening, otherwise what went wrong.
    func start() -> String? {
        stop()
        // The built-in mic, never the default one: using the AirPods mic lowers their sound
        // quality and turns stem presses into mute.
        guard let mic = AVCaptureDevice.DiscoverySession(
            deviceTypes: Self.builtInTypes, mediaType: .audio, position: .unspecified
        ).devices.first(where: { $0.transportType == Self.builtInTransport }),
            let input = try? AVCaptureDeviceInput(device: mic)
        else { return "No built-in microphone" }

        guard let request = beginRecognition() else { return "On-device speech recognition unavailable" }
        let session = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        let feeder = Feeder(request: request)
        output.setSampleBufferDelegate(feeder, queue: DispatchQueue(label: "StemFlow.PhraseListener"))
        guard session.canAddInput(input), session.canAddOutput(output) else {
            stop()
            return "Could not use the microphone"
        }
        session.addInput(input)
        session.addOutput(output)
        session.startRunning()
        self.session = session
        self.feeder = feeder
        return nil
    }

    func stop() {
        generation += 1 // ignore results still on their way
        settle?.invalidate()
        settle = nil
        session?.stopRunning()
        session = nil
        feeder = nil
        task?.cancel()
        task = nil
    }

    /// Starts recognizing audio that is added to the returned request.
    func beginRecognition() -> SFSpeechAudioBufferRecognitionRequest? {
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { return nil }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.contextualStrings = ["press enter"]
        generation += 1
        let current = generation
        task = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let ended = error != nil || result?.isFinal == true
            Task { @MainActor in self?.heard(text, ended: ended, generation: current) }
        }
        return request
    }

    private func heard(_ text: String?, ended: Bool, generation: Int) {
        guard generation == self.generation else { return }
        if let text {
            settle?.invalidate()
            settle = nil
            if Self.endsWithPhrase(text) {
                let timer = Timer(timeInterval: settleTime, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.phraseSettled() }
                }
                RunLoop.main.add(timer, forMode: .common)
                settle = timer
            }
        }
        // Recognition can end by itself, for example after a long silence. Carry on.
        if ended, settle == nil, session != nil { feeder?.request = beginRecognition() }
    }

    private func phraseSettled() {
        stop()
        onPhrase?()
    }

    nonisolated static func endsWithPhrase(_ text: String) -> Bool {
        text.range(of: #"\bpress(ed)?\s+enter\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static var builtInTypes: [AVCaptureDevice.DeviceType] {
        if #available(macOS 14.0, *) { return [.microphone] }
        return [.builtInMicrophone]
    }
    private static let builtInTransport = Int32(bitPattern: 0x626C_746E) // 'bltn', kAudioDeviceTransportTypeBuiltIn

    /// Passes microphone audio to the recognizer on the capture queue.
    private final class Feeder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var current: SFSpeechAudioBufferRecognitionRequest?
        var request: SFSpeechAudioBufferRecognitionRequest? {
            get { lock.withLock { current } }
            set { lock.withLock { current = newValue } }
        }
        init(request: SFSpeechAudioBufferRecognitionRequest) { current = request }

        func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
            request?.appendAudioSampleBuffer(buffer)
        }
    }
}
