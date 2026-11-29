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
    /// Captured from the panel's SwiftUI environment; opens the Settings scene.
    var openSettingsAction: OpenSettingsAction?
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

    // The control panel lives in the status-bar menu (StatusBarController).
    var body: some Scene {
        Settings {
            SettingsView()
                .environment(AppController.shared.model)
                .environment(AppController.shared.prefs)
                .environment(AppController.shared.automation)
        }
    }
}
