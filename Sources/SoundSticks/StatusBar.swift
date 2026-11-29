import AppKit
import SwiftUI

/// Status-bar item whose menu hosts the SwiftUI control panel, so the panel gets the exact
/// system menu chrome (material, corner radius, border, shadow) — like the Sound and Wi-Fi menus.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let app: AppController
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private var hostingView: NSHostingView<AnyView>?

    init(app: AppController) {
        self.app = app
    }

    static let icon: NSImage = {
        // Monochrome (homepod.fill is hierarchical by default), sized to match other status icons.
        let config = NSImage.SymbolConfiguration(pointSize: 14.75, weight: .medium, scale: .medium)
            .applying(.preferringMonochrome())
        let image = NSImage(systemSymbolName: "homepod.fill", accessibilityDescription: "SoundSticks")?
            .withSymbolConfiguration(config) ?? NSImage()
        image.isTemplate = true
        return image
    }()

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = Self.icon
        statusItem = item

        let panel = MainPanel(openSettings: { [weak self] in self?.openSettings() })
            .environment(app.model)
            .environment(app.prefs)
            .environment(app.automation)
        let hosting = NSHostingView(rootView: AnyView(panel))
        hosting.frame.size = hosting.fittingSize
        hostingView = hosting

        let panelItem = NSMenuItem()
        panelItem.view = hosting
        menu.addItem(panelItem)
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(settingsAction), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let quit = NSMenuItem(title: "Quit SoundSticks", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        menu.delegate = self
        item.menu = menu
    }

    @objc private func settingsAction() { openSettings() }

    func openSettings() {
        menu.cancelTracking()
        app.settingsWindow.show()
    }

    // MARK: NSMenuDelegate

    nonisolated func menuWillOpen(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            if let hosting = hostingView { hosting.frame.size = hosting.fittingSize }
            app.model.panelOpened()
        }
    }

    nonisolated func menuDidClose(_ menu: NSMenu) {
        MainActor.assumeIsolated { app.model.panelClosed() }
    }
}

/// Plain AppKit window hosting the SwiftUI settings (the app has no Dock icon or main menu).
@MainActor
final class SettingsWindowController {
    private let app: AppController
    private var window: NSWindow?

    init(app: AppController) {
        self.app = app
    }

    func show() {
        if window == nil {
            let view = SettingsView()
                .environment(app.model)
                .environment(app.prefs)
                .environment(app.automation)
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "SoundSticks Settings"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
