import AppKit
import SwiftUI

@MainActor
final class AppController {
    static let shared = AppController()
    let prefs = Preferences()
    let model = SpeakerModel()
    lazy var automation = Automation(model: model, prefs: prefs)
    let location = LocationProvider()
    lazy var statusBar = StatusBarController(app: self)
    lazy var settingsWindow = SettingsWindowController(app: self)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            Log.info("App launched")
            let app = AppController.shared
            app.statusBar.install()
            app.automation.start()
            if CommandLine.arguments.contains("--selftest") {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                    await app.model.refresh()
                    Log.info("Selftest state: \(app.model.state) error=\(app.model.lastError ?? "none")")
                }
            }
        }
    }
}

@main
struct SoundSticksApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    // The UI lives in the status-bar menu (StatusBarController) and the settings window controller.
    var body: some Scene {
        Settings { EmptyView() }
    }
}
