import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let helper = PressHelper()
    private let phraseListener = PhraseListener()
    private let earMonitor = EarMonitor()
    private var pausedOtherAudio = false
    private var moveTask: Task<Void, Never>?
    private var phraseProblem: String?
    private var flowWatch: Timer?
    private var lastPress: String?
    private var audioFailed = false
    private var messageTimer: Timer?

    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let enabledItem = NSMenuItem(title: "Enabled", action: #selector(AppDelegate.toggleEnabled), keyEquivalent: "")
    private let phraseItem = NSMenuItem(title: "Stop When I Say “Press Enter”", action: #selector(AppDelegate.togglePhrase), keyEquivalent: "")

    private var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "enabled") }
        set { UserDefaults.standard.set(newValue, forKey: "enabled") }
    }

    private var stopsOnPhrase: Bool {
        get { UserDefaults.standard.bool(forKey: "stopsOnPhrase") }
        set { UserDefaults.standard.set(newValue, forKey: "stopsOnPhrase") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["enabled": true, "stopsOnPhrase": true])
        AudioOutput.restoreSpeakers() // in case StemFlow was stopped while they were muted
        buildMenu()

        helper.onPress = { [weak self] in self?.stemPressed() }
        earMonitor.onMove = { [weak self] move in self?.airPodMoved(move) }
        phraseListener.onPhrase = { [weak self] in self?.phraseHeard() }

        // Playing audio keeps a Mac from idle sleeping, so stop while the display is off.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(screensSlept), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screensWoke), name: NSWorkspace.screensDidWakeNotification, object: nil)

        applyEnabled()
        if stopsOnPhrase { requestPhraseAccess() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        phraseListener.stop()
        helper.stop()
        AudioOutput.restoreSpeakers()
    }

    // MARK: Actions

    private func stemPressed() {
        guard earMonitor.isAvailable else { return acceptPress() }
        // The move can be reported just before or just after the command it causes.
        let received = Date()
        Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if let move = earMonitor.lastMove, move > received.addingTimeInterval(-1.5) { return }
            acceptPress()
        }
    }

    private func acceptPress() {
        lastPress = "Last press at \(Self.time)"
        pausedOtherAudio = false
        toggleFlow()
    }

    /// Does what macOS would do without us: pause on the way out, resume on the way back in.
    private func airPodMoved(_ move: EarMonitor.Move) {
        switch move {
        case .removed:
            guard helper.isOtherAudioPlaying else { return }
            pausedOtherAudio = true
            // macOS moves the sound to the Mac's speakers before the pause takes effect.
            AudioOutput.muteSpeakers()
        case .inserted:
            guard pausedOtherAudio else { return }
            pausedOtherAudio = false
        }
        let previous = moveTask // one at a time, so a quick out-and-in ends up playing
        moveTask = Task {
            await previous?.value
            if move == .removed {
                await helper.sendToOtherApp(.pause)
                AudioOutput.restoreSpeakers()
            } else {
                await waitForAirPodsSound()
                await helper.sendToOtherApp(.play)
            }
        }
    }

    /// Sound can take a moment to move back to the AirPods. Gives up after 3 seconds.
    private func waitForAirPodsSound() async {
        for _ in 0..<30 where !AudioOutput.isBluetooth {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    private static var time: String {
        DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
    }

    /// Shows a message next to the icon for a few seconds. A beep is easy to miss.
    private func showInMenuBar(_ message: String) {
        statusItem.length = NSStatusItem.variableLength
        statusItem.button?.title = " " + message
        messageTimer?.invalidate()
        messageTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.statusItem.button?.title = ""
                self?.statusItem.length = NSStatusItem.squareLength
            }
        }
    }

    @objc private func toggleFlow() {
        if FlowControl.isListening {
            stopListeningForPhrase()
            FlowControl.stop()
        } else {
            FlowControl.start()
            if stopsOnPhrase, phraseProblem == nil { listenForPhrase() }
        }
    }

    // MARK: "Press enter"

    private func listenForPhrase() {
        if let problem = phraseListener.start() {
            showInMenuBar(problem)
            return
        }
        // Flow can be stopped without us, so let go of the microphone when it does.
        let started = Date()
        flowWatch?.invalidate()
        flowWatch = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                // Give Flow a moment to open the microphone first.
                if Date().timeIntervalSince(started) > 3, !FlowControl.isListening { self?.stopListeningForPhrase() }
            }
        }
    }

    private func stopListeningForPhrase() {
        flowWatch?.invalidate()
        flowWatch = nil
        phraseListener.stop()
    }

    private func phraseHeard() {
        stopListeningForPhrase()
        FlowControl.stop()
        lastPress = "Stopped by “press enter” at \(Self.time)"
    }

    private func requestPhraseAccess() {
        Task {
            phraseProblem = await PhraseListener.requestAccess()
            if let phraseProblem { showInMenuBar(phraseProblem) }
        }
    }

    @objc private func togglePhrase() {
        stopsOnPhrase.toggle()
        if stopsOnPhrase { requestPhraseAccess() } else { stopListeningForPhrase() }
    }

    @objc private func toggleEnabled() {
        isEnabled.toggle()
        applyEnabled()
    }

    @objc private func screensSlept() { helper.stop() }
    @objc private func screensWoke() { applyEnabled() }

    private func applyEnabled() {
        if isEnabled {
            audioFailed = !helper.start()
            earMonitor.start()
        } else {
            helper.stop()
            earMonitor.stop()
            audioFailed = false
        }
        statusItem.button?.appearsDisabled = !isEnabled
    }

    // MARK: Menu

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(systemSymbolName: "airpodspro", accessibilityDescription: "StemFlow")
            ?? NSImage(systemSymbolName: "headphones", accessibilityDescription: "StemFlow")
        statusItem.button?.image = image
        statusItem.button?.imagePosition = .imageLeading

        let toggleItem = NSMenuItem(title: "Start or Stop Flow Now", action: #selector(AppDelegate.toggleFlow), keyEquivalent: "")
        let menu = NSMenu()
        menu.delegate = self
        menu.items = [
            statusLine, .separator(),
            enabledItem, phraseItem, .separator(),
            toggleItem, .separator(),
        ]
        for item in menu.items where item.action != nil { item.target = self }
        menu.addItem(withTitle: "Quit StemFlow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        enabledItem.state = isEnabled ? .on : .off
        phraseItem.state = stopsOnPhrase ? .on : .off

        if !FlowControl.isInstalled {
            statusLine.title = "Wispr Flow is not installed"
        } else if !isEnabled {
            statusLine.title = "Off"
        } else if audioFailed {
            statusLine.title = "Could not start silent audio"
        } else if stopsOnPhrase, let phraseProblem {
            statusLine.title = phraseProblem
        } else if let lastPress {
            statusLine.title = lastPress
        } else {
            statusLine.title = "On, no press received yet"
        }
    }
}
