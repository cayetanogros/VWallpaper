import AppKit

/// Puts a video window behind the desktop icons of every display and keeps it in step
/// with the settings, the current Space, collection rotation and the lock screen.
@MainActor
final class DesktopController {
    private struct Rotation {
        /// What rotates: a collection id, or "videos" for videos picked one by one.
        var group: String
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
        model.onPauseChange = { [weak self] in self?.updatePause() }
        model.onNext = { [weak self] in self?.next(on: $0) }
        Power.observe { [weak self] in self?.updatePause() }

        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { $0.refresh() }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.setDisplaysAsleep(true) }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.setDisplaysAsleep(false) }
        observe(NotificationCenter.default, .NSProcessInfoPowerStateDidChange) { $0.updatePause() }
        observe(NotificationCenter.default, UserDefaults.didChangeNotification) { $0.updatePause() }
        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { $0.refresh() }
        updatePause()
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
            let window = screens[display] ?? DesktopWindow(screen: screen, halted: isHalted)
            screens[display] = window
            window.place(on: screen)
            window.view.show(url: model.playbackURL(of: video), fit: wallpaper.fit, color: wallpaper.color.nsColor)
            if model.nowShowing[display] != video.id {
                log.notice("Display \(display, privacy: .public) shows \(video.id, privacy: .public)")
                model.nowShowing[display] = video.id
            }
            if model.isAvailable(video) { lockVideos[display] = video }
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
            return model.video(id)
        case .videos, .collection:
            let group = if case .collection(let id) = wallpaper.source { id } else { "videos" }
            // Downloaded videos rotate and the rest join as they arrive. With none yet, stream them.
            let videos = model.videos(for: wallpaper.source) // alphabetical
            let downloaded = videos.filter(model.isAvailable)
            let ids = (downloaded.isEmpty ? videos : downloaded).map(\.id)
            guard !ids.isEmpty else { return nil }
            let key = "\(display)|\(slot)"
            var rotation: Rotation
            if let existing = rotations[key], existing.group == group {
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
                // Start from the video on screen if it is one of them.
                let index = model.nowShowing[display].flatMap(order.firstIndex) ?? 0
                rotation = Rotation(group: group, shuffle: wallpaper.shuffle, order: order, index: index, changedAt: .now)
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

    private func next(on display: String?) {
        for id in display.map({ [$0] }) ?? Array(screens.keys) {
            guard let config = model.displays[id] else { continue }
            let key = "\(id)|\(config.slot(space: model.space(of: id)))"
            guard var rotation = rotations[key], rotation.order.count > 1 else { continue }
            advance(&rotation)
            rotations[key] = rotation
        }
        refresh()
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
        updatePause()
        if !asleep { refresh() }
    }

    private var isHalted: Bool { displaysAsleep || model.pauseReason != nil }

    private func updatePause() {
        let reason: PauseReason? = if model.pausedByUser { .user }
            else if Preferences.isOn(Preferences.pauseOnBattery), Power.isOnBattery { .battery }
            else if Preferences.isOn(Preferences.pauseInLowPower), ProcessInfo.processInfo.isLowPowerModeEnabled { .lowPower }
            else { nil }
        if model.pauseReason != reason { model.pauseReason = reason }
        for window in screens.values where window.halted != isHalted { window.halted = isHalted }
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

    /// Paused whatever is on top of it.
    var halted: Bool { didSet { updatePlayback() } }

    init(screen: NSScreen, halted: Bool) {
        self.halted = halted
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
        view.setPaused(halted || !window.occlusionState.contains(.visible))
    }
}
