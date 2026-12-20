import AppKit

/// Puts a video window behind the desktop icons of every display and keeps it in step
/// with the settings, the current Space, collection rotation and the lock screen.
@MainActor
final class DesktopController {
    private struct Rotation {
        var collectionID: String
        var shuffle: Bool
        var order: [String]
        var index: Int
        var changedAt: Date

        var current: String { order[index] }
    }

    private let model: AppModel
    private let lockScreen: LockScreenSync
    private var screens: [String: DesktopWindow] = [:]
    /// Keyed by display UUID + settings slot, so each Space resumes its own rotation.
    private var rotations: [String: Rotation] = [:]
    private var timers: [String: Timer] = [:]
    private var displaysAsleep = false
    private var observers: [NSObjectProtocol] = []

    init(model: AppModel) {
        self.model = model
        lockScreen = LockScreenSync(model: model)
        model.onChange = { [weak self] in self?.refresh() }

        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { $0.refresh() }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.setDisplaysAsleep(true) }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.setDisplaysAsleep(false) }
        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { $0.refresh() }
        refresh()
    }

    func refresh() {
        let systemSpaces = SystemSpaces.current()
        var screenInfos: [ScreenInfo] = []
        var lockVideos: [String: Video] = [:]

        for screen in NSScreen.screens {
            let display = screen.displayUUID
            screenInfos.append(ScreenInfo(id: display, name: screen.localizedName))
            // A full-screen app hides the desktop: keep the wallpaper of the last desktop Space.
            if let space = systemSpaces[display] ?? systemSpaces["Main"], !space.isFullscreen,
               model.spaces[display] != space.id {
                log.notice("Display \(display, privacy: .public) is on Space \(space.id, privacy: .public)")
                model.spaces[display] = space.id
            }
            let space = model.space(of: display)

            guard let config = model.displays[display], let wallpaper = config.wallpaper(space: space),
                  let video = resolveVideo(display: display, slot: config.slot(space: space), wallpaper: wallpaper)
            else {
                removeWindow(for: display)
                continue
            }
            let window = screens[display] ?? DesktopWindow(screen: screen, asleep: displaysAsleep)
            screens[display] = window
            window.place(on: screen)
            window.view.show(url: video.url, fit: wallpaper.fit, color: wallpaper.color.nsColor)
            if model.nowShowing[display] != video.id {
                log.notice("Display \(display, privacy: .public) shows \(video.id, privacy: .public)")
                model.nowShowing[display] = video.id
            }
            lockVideos[display] = video
        }

        let connected = Set(screenInfos.map(\.id))
        for display in screens.keys where !connected.contains(display) { removeWindow(for: display) }
        if model.screens != screenInfos { model.screens = screenInfos }
        lockScreen.update(lockVideos, mainDisplay: screenInfos.first?.id)
    }

    // MARK: Rotation

    private func resolveVideo(display: String, slot: String, wallpaper: Wallpaper) -> Video? {
        switch wallpaper.source {
        case .video(let id):
            timers.removeValue(forKey: display)?.invalidate()
            return model.video(id).flatMap { model.isAvailable($0) ? $0 : nil }
        case .collection(let collectionID):
            // Only downloaded videos rotate; the rest join as they arrive.
            let ids = model.collection(collectionID)?.videos.filter(model.isAvailable).map(\.id) ?? [] // alphabetical
            guard !ids.isEmpty else { return nil }
            let key = "\(display)|\(slot)"
            var rotation: Rotation
            if let existing = rotations[key], existing.collectionID == collectionID {
                rotation = existing
                if rotation.shuffle != wallpaper.shuffle || Set(rotation.order) != Set(ids) {
                    // Keep the video on screen when the order or the collection's contents change.
                    let order = wallpaper.shuffle ? ids.shuffled() : ids
                    rotation.order = order
                    rotation.index = order.firstIndex(of: existing.current) ?? 0
                    rotation.shuffle = wallpaper.shuffle
                }
            } else {
                let order = wallpaper.shuffle ? ids.shuffled() : ids
                rotation = Rotation(collectionID: collectionID, shuffle: wallpaper.shuffle, order: order, index: 0, changedAt: .now)
            }
            let interval = TimeInterval(wallpaper.minutes * 60)
            if Date.now.timeIntervalSince(rotation.changedAt) >= interval {
                advance(&rotation)
            }
            rotations[key] = rotation
            schedule(display: display, at: rotation.changedAt.addingTimeInterval(interval))
            return model.video(rotation.current)
        }
    }

    private func advance(_ rotation: inout Rotation) {
        rotation.index += 1
        if rotation.index >= rotation.order.count {
            rotation.index = 0
            if rotation.shuffle, rotation.order.count > 1 {
                // Reshuffle without showing the same video twice in a row.
                let last = rotation.order.last
                repeat { rotation.order.shuffle() } while rotation.order.first == last
            }
        }
        rotation.changedAt = .now
    }

    private func schedule(display: String, at date: Date) {
        timers[display]?.invalidate()
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        timers[display] = timer
    }

    // MARK: Helpers

    private func removeWindow(for display: String) {
        timers.removeValue(forKey: display)?.invalidate()
        screens.removeValue(forKey: display)?.close()
        if model.nowShowing[display] != nil { model.nowShowing[display] = nil }
    }

    private func setDisplaysAsleep(_ asleep: Bool) {
        displaysAsleep = asleep
        screens.values.forEach { $0.asleep = asleep }
        if !asleep { refresh() }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping (DesktopController) -> Void) {
        observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                action(self)
            }
        })
    }
}

/// A borderless window at desktop level, under the icons, on every Space.
@MainActor
private final class DesktopWindow {
    let window: NSWindow
    let view: VideoWallpaperView
    private var occlusionObserver: NSObjectProtocol?

    var asleep: Bool { didSet { updatePlayback() } }

    init(screen: NSScreen, asleep: Bool) {
        self.asleep = asleep
        view = VideoWallpaperView(frame: CGRect(origin: .zero, size: screen.frame.size))
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.isOpaque = true
        window.backgroundColor = .black
        window.animationBehavior = .none
        window.contentView = view
        window.setFrame(screen.frame, display: false)
        window.orderFrontRegardless()
        // Pause when nothing of the desktop is visible: covering windows, full-screen apps, lock screen.
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePlayback() }
        }
        updatePlayback()
    }

    func place(on screen: NSScreen) {
        if window.frame != screen.frame { window.setFrame(screen.frame, display: true) }
    }

    func close() {
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        view.stop()
        window.orderOut(nil)
    }

    private func updatePlayback() {
        view.setPaused(asleep || !window.occlusionState.contains(.visible))
    }
}
