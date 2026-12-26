import AppKit

/// Starts and stops Wispr Flow's hands-free mode by opening Flow's own links.
/// Unlike simulated key presses, this needs no permission to control the Mac.
@MainActor
enum FlowControl {
    nonisolated static let bundlePrefix = "com.electron.wispr-flow"
    private static let startLink = URL(string: "wispr-flow://start-hands-free")!
    private static let stopLink = URL(string: "wispr-flow://stop-hands-free")!

    /// Only used where macOS cannot tell us whether Flow is listening.
    private static var assumedListening = false

    static var isInstalled: Bool { NSWorkspace.shared.urlForApplication(toOpen: startLink) != nil }

    /// Whether Flow is using a microphone. Asking each time keeps us right when Flow was
    /// started or stopped some other way.
    static var isListening: Bool {
        AudioProcesses.usingMicrophone()?.contains { $0.hasPrefix(bundlePrefix) } ?? assumedListening
    }

    static func start() { open(startLink, listening: true) }
    static func stop() { open(stopLink, listening: false) }

    private static func open(_ link: URL, listening: Bool) {
        assumedListening = listening
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false // keep the cursor where the user is typing
        configuration.addsToRecentItems = false
        NSWorkspace.shared.open(link, configuration: configuration) { _, error in
            if let error { NSLog("StemFlow: could not open Flow link: \(error)") }
        }
    }
}
