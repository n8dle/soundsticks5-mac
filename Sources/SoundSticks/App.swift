import AppKit
import SwiftUI

@MainActor
final class AppController {
    static let shared = AppController()
    let prefs = Preferences()
    let model = SpeakerModel()
    lazy var automation = Automation(model: model, prefs: prefs)
    let location = LocationProvider()
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            Log.info("App launched")
            AppController.shared.automation.start()
            if CommandLine.arguments.contains("--selftest") {
                Task { @MainActor in
                    let model = AppController.shared.model
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                    await model.refresh()
                    Log.info("Selftest state: \(model.state) error=\(model.lastError ?? "none")")
                }
            }
        }
    }
}

@main
struct SoundSticksApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let app = AppController.shared

    private static let menuBarIcon: NSImage = {
        // Larger than the default menu-bar size so its visual weight matches other status icons.
        let config = NSImage.SymbolConfiguration(pointSize: 14.75, weight: .medium, scale: .medium)
            .applying(.preferringMonochrome())
        let image = NSImage(systemSymbolName: "homepod.fill", accessibilityDescription: "SoundSticks")?
            .withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = true
        return image
    }()

    var body: some Scene {
        MenuBarExtra {
            MainPanel()
                .environment(app.model)
                .environment(app.prefs)
                .environment(app.automation)
        } label: {
            // Force monochrome: homepod.fill otherwise draws with hierarchical layers.
            Image(nsImage: Self.menuBarIcon)
        }
        .menuBarExtraStyle(.window)

        Window("SoundSticks Settings", id: "settings") {
            SettingsView()
                .environment(app.model)
                .environment(app.prefs)
                .environment(app.automation)
        }
        .windowResizability(.contentSize)
    }
}
