import AppKit
import SwiftUI

/// Status-bar item whose menu hosts the SwiftUI control panel, so the panel gets the exact
/// system menu chrome (material, corner radius, border, shadow) — like the Sound and Wi-Fi menus.
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private let app: AppController
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private let panelItem = NSMenuItem()
    private var isMenuOpen = false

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

        // The panel view is built when the menu opens and released when it closes,
        // so the SwiftUI view graph only occupies memory while it is visible.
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
        // Accessory (LSUIElement) app: activate first so the Settings window comes to the front.
        NSApp.activate()
        app.openSettingsAction?()
    }

    // MARK: NSMenuDelegate

    private func makePanelView() -> NSView {
        let panel = MainPanel()
            .environment(app.model)
            .environment(app.prefs)
            .environment(app.automation)
        let hosting = NSHostingView(rootView: panel)
        hosting.frame.size = hosting.fittingSize
        return hosting
    }

    nonisolated func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            if panelItem.view == nil { panelItem.view = makePanelView() }
        }
    }

    nonisolated func menuWillOpen(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            isMenuOpen = true
            app.model.panelOpened()
        }
    }

    nonisolated func menuDidClose(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            isMenuOpen = false
            app.model.panelClosed()
            // Release after menu tracking fully unwinds.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isMenuOpen else { return }
                self.panelItem.view = nil
            }        }
    }
}
