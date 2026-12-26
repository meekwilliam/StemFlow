import AppKit

@main
@MainActor
enum AppMain {
    // NSApplication.delegate is weak, so keep a strong reference here.
    private static let delegate = AppDelegate()

    static func main() {
        if CommandLine.arguments.contains(PressHelper.argument) { PressHelper.runHelper() }
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
        app.run()
    }
}
