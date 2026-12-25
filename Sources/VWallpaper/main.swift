import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let model = AppModel()
    private var desktop: DesktopController?
    private var window: NSWindow?
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var defaultsObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Preferences.registerDefaults()
        NSApp.mainMenu = MainMenu.make()
        desktop = DesktopController(model: model)
        registerLoginItemOnce()
        updateStatusItem()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.updateStatusItem() } }
        if !launchedAsLoginItem { showWindow() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    /// The wallpaper keeps playing with the window closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc func showWindow() {
        if window == nil {
            let hosting = NSHostingController(rootView: ContentView().environment(model))
            hosting.sceneBridgingOptions = [.toolbars, .title]
            let window = NSWindow(contentViewController: hosting)
            window.title = "VWallpaper"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 1040, height: 720))
            window.contentMinSize = NSSize(width: 760, height: 520)
            window.center()
            window.setFrameAutosaveName("MainWindow")
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView().environment(model)))
            window.title = String(localized: "Settings")
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc func find(_ sender: Any?) {
        showWindow()
        NotificationCenter.default.post(name: .searchRequested, object: nil)
    }

    @objc func openWebsite(_ sender: Any?) {
        NSWorkspace.shared.open(URL(string: "https://github.com/cayetanogros/VWallpaper")!)
    }

    // MARK: Wallpaper commands, shared by the main menu, the menu bar icon and the Dock

    @objc func nextWallpaper(_ sender: Any?) { model.onNext?(nil) }

    @objc func togglePause(_ sender: Any?) { model.pausedByUser.toggle() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(nextWallpaper):
            return model.screens.contains { model.wallpaper(for: $0.id)?.source.rotates == true }
        case #selector(togglePause):
            item.title = model.pausedByUser ? String(localized: "Resume Wallpaper") : String(localized: "Pause Wallpaper")
            return model.hasWallpaper
        default:
            return true
        }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        MainMenu.addWallpaperItems(to: menu, shortcuts: false)
        menu.items.forEach { $0.target = self }
        return menu
    }

    private func updateStatusItem() {
        guard Preferences.isOn(Preferences.menuBarIcon) else {
            statusItem = nil // removes it
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "play.rectangle.on.rectangle", accessibilityDescription: "VWallpaper")
        let menu = NSMenu()
        MainMenu.addWallpaperItems(to: menu, shortcuts: false)
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Open VWallpaper"), action: #selector(showWindow), keyEquivalent: "")
        menu.addItem(withTitle: String(localized: "Settings…"), action: #selector(showSettings), keyEquivalent: "")
        menu.items.forEach { $0.target = self }
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Quit \("VWallpaper")"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        item.menu = menu
        statusItem = item
    }

    @objc func newDocument(_ sender: Any?) {
        showWindow()
        NotificationCenter.default.post(name: .addVideosRequested, object: nil)
    }

    private var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication
            && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    /// Registers once, so turning it off in System Settings > General > Login Items sticks.
    private func registerLoginItemOnce() {
        let key = "loginItemRegistered"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        do {
            try SMAppService.mainApp.register()
            UserDefaults.standard.set(true, forKey: key)
        } catch {
            NSLog("VWallpaper: login item registration failed: \(error)")
        }
    }
}

extension Notification.Name {
    static let searchRequested = Notification.Name("VWallpaperSearchRequested")
    static let addVideosRequested = Notification.Name("VWallpaperAddVideosRequested")
}

enum MainMenu {
    @MainActor static func addWallpaperItems(to menu: NSMenu, shortcuts: Bool) {
        let next = menu.addItem(withTitle: String(localized: "Next Wallpaper"), action: #selector(AppDelegate.nextWallpaper(_:)),
                                keyEquivalent: shortcuts ? "n" : "")
        let pause = menu.addItem(withTitle: String(localized: "Pause Wallpaper"), action: #selector(AppDelegate.togglePause(_:)),
                                 keyEquivalent: shortcuts ? "p" : "")
        for item in [next, pause] where shortcuts { item.keyEquivalentModifierMask = [.command, .option] }
    }

    @MainActor static func make() -> NSMenu {
        let menu = NSMenu()
        let name = "VWallpaper"

        let app = submenu(in: menu, title: name)
        app.addItem(withTitle: String(localized: "About \(name)"),
                    action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Settings…"), action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Hide \(name)"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(withTitle: String(localized: "Hide Others"),
                                 action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: String(localized: "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Quit \(name)"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = submenu(in: menu, title: String(localized: "File"))
        file.addItem(withTitle: String(localized: "Add Videos…"), action: #selector(AppDelegate.newDocument(_:)), keyEquivalent: "o")
        file.addItem(withTitle: String(localized: "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let edit = submenu(in: menu, title: String(localized: "Edit"))
        edit.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        edit.addItem(.separator())
        edit.addItem(withTitle: String(localized: "Find…"), action: #selector(AppDelegate.find(_:)), keyEquivalent: "f")

        addWallpaperItems(to: submenu(in: menu, title: String(localized: "Wallpaper")), shortcuts: true)

        let window = submenu(in: menu, title: String(localized: "Window"))
        window.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = window

        let help = submenu(in: menu, title: String(localized: "Help"))
        help.addItem(withTitle: String(localized: "VWallpaper on GitHub"), action: #selector(AppDelegate.openWebsite(_:)), keyEquivalent: "")
        NSApp.helpMenu = help
        return menu
    }

    private static func submenu(in menu: NSMenu, title: String) -> NSMenu {
        let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: title)
        item.submenu = submenu
        return submenu
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
