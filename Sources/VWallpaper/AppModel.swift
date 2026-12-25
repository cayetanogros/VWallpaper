import AppKit
import Observation

/// Single source of truth: the video library, the per-display wallpaper settings
/// and what each display is showing right now.
@MainActor @Observable
final class AppModel {
    private(set) var collections: [VideoCollection] = []
    private(set) var displays: [String: DisplayConfig] = [:]
    var screens: [ScreenInfo] = []
    /// Display UUID -> id of its current desktop Space.
    var spaces: [String: String] = [:]
    /// Display UUID -> id of the video on screen.
    var nowShowing: [String: String] = [:]
    var selectedDisplay: String?
    var importing = 0
    var lockStatus: LockStatus = .idle
    var errorMessage: String?
    /// Catalog videos already on disk.
    private(set) var available: Set<String> = []
    private(set) var downloading: Set<String> = []
    private(set) var favorites: Set<String> = []
    /// No catalog: never fetched, and the network failed.
    private(set) var catalogFailed = false
    /// Set by the user, until they resume or the app restarts.
    var pausedByUser = false { didSet { onPauseChange?() } }
    var pauseReason: PauseReason?

    /// Called after every settings or library change, to update the desktop.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onPauseChange: (() -> Void)?
    /// Moves the rotation of a display on, or of every display.
    @ObservationIgnored var onNext: ((String?) -> Void)?
    @ObservationIgnored private var userCollections: [UserCollectionRecord] = []
    @ObservationIgnored private(set) var lockAssets: [String: LockAsset] = [:]
    @ObservationIgnored private var catalog: [VideoCollection] = []
    @ObservationIgnored private var downloadTasks: [String: Task<Bool, Never>] = [:]

    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    init() {
        if let data = try? Data(contentsOf: Paths.state),
           let state = try? JSONDecoder().decode(PersistedState.self, from: data) {
            userCollections = state.collections
            displays = state.displays
            lockAssets = state.lockAssets
            favorites = state.favorites ?? []
        }
        if userCollections.isEmpty {
            userCollections = [UserCollectionRecord(id: UUID().uuidString, name: String(localized: "My Videos"))]
        }
        rebuildCollections()
        Task { await loadCatalog() }
    }

    // MARK: Catalog

    func isAvailable(_ video: Video) -> Bool { video.remote == nil || available.contains(video.id) }

    /// The local file, or the published one until it is downloaded.
    func playbackURL(of video: Video) -> URL { isAvailable(video) ? video.url : video.remote?.url ?? video.url }

    func missingVideos(in collection: VideoCollection) -> [Video] { collection.videos.filter { !isAvailable($0) } }

    func retryCatalog() {
        catalogFailed = false
        Task { await loadCatalog() }
    }

    private func loadCatalog() async {
        let collections = await Catalog.load()
        catalogFailed = collections.isEmpty
        guard !collections.isEmpty else { return }
        catalog = collections
        let catalogVideos = collections.flatMap(\.videos)
        available = Set(catalogVideos.filter { FileManager.default.fileExists(atPath: $0.url.path) }.map(\.id))
        Catalog.removeFiles(notIn: Set(catalogVideos.map(\.url)))
        rebuildCollections()
        onChange?()
        for collection in collections {
            let automatic = missingVideos(in: collection).filter { $0.remote?.autoDownload == true }
            Task { await download(automatic, reportErrors: false) }
        }
        // Optional videos that are already chosen as a wallpaper but aren't on disk (yet, or anymore).
        let missing = chosenVideos.filter { !isAvailable($0) }.sortedByName()
        Task { await download(missing, reportErrors: false) }
    }

    /// Every video some display or Space uses.
    private var chosenVideos: [Video] {
        let wallpapers = displays.values.flatMap { [$0.shared].compactMap { $0 } + Array($0.spaces.values) }
        return Array(Set(wallpapers.flatMap { videos(for: $0.source) }))
    }

    func videos(for source: WallpaperSource) -> [Video] {
        switch source {
        case .video(let id): video(id).map { [$0] } ?? []
        case .videos(let ids): ids.compactMap(video).sortedByName()
        case .collection(let id): collection(id)?.videos ?? []
        }
    }

    func download(_ collection: VideoCollection, reportErrors: Bool) {
        Task { await download(missingVideos(in: collection), reportErrors: reportErrors) }
    }

    /// One after another, with a single message at the end if any failed.
    private func download(_ videos: [Video], reportErrors: Bool) async {
        var failed: [Video] = []
        for video in videos where await !download(video) { failed.append(video) }
        guard reportErrors, let first = failed.first else { return }
        errorMessage = failed.count == 1
            ? String(localized: "\(first.name) could not be downloaded. Check your internet connection.")
            : String(localized: "\(failed.count) videos could not be downloaded. Check your internet connection.")
    }

    private func download(_ video: Video) async -> Bool {
        guard let remote = video.remote, !available.contains(video.id) else { return true }
        if let task = downloadTasks[video.id] { return await task.value }
        let task = Task { () -> Bool in
            do {
                try await Catalog.download(remote, to: video.url)
                return true
            } catch {
                log.error("Download of \(video.id, privacy: .public) failed: \(error, privacy: .public)")
                return false
            }
        }
        downloadTasks[video.id] = task
        downloading.insert(video.id)
        let succeeded = await task.value
        downloadTasks[video.id] = nil
        downloading.remove(video.id)
        if succeeded {
            available.insert(video.id)
            onChange?()
        }
        return succeeded
    }

    // MARK: Storage

    /// Optional catalog videos on disk that no display uses.
    private var unusedDownloads: [Video] {
        let chosen = Set(chosenVideos)
        return allVideos.videos.filter { $0.remote?.autoDownload == false && isAvailable($0) && !chosen.contains($0) }
    }

    var unusedDownloadBytes: Int { unusedDownloads.compactMap(\.remote?.size).reduce(0, +) }

    /// They stay in the catalog and download again when chosen.
    func removeUnusedDownloads() {
        for video in unusedDownloads where (try? FileManager.default.removeItem(at: video.url)) != nil {
            available.remove(video.id)
        }
        onChange?()
    }

    // MARK: Lookup

    var activeDisplay: String? {
        if let selectedDisplay, screens.contains(where: { $0.id == selectedDisplay }) { return selectedDisplay }
        return screens.first?.id
    }

    var userCollectionList: [VideoCollection] { collections.filter { !$0.isBuiltIn } }

    /// Every collection together. It can rotate like any other, and so can the favorites.
    private(set) var allVideos = VideoCollection(id: "all", name: "", isBuiltIn: true, videos: [])

    var favoriteVideos: VideoCollection {
        VideoCollection(id: "favorites", name: String(localized: "Favorites"), isBuiltIn: true,
                        videos: allVideos.videos.filter { favorites.contains($0.id) })
    }

    /// What the active display shows, whichever collections it comes from.
    var selectedVideos: VideoCollection {
        VideoCollection(id: "selected", name: String(localized: "Selected"), isBuiltIn: true,
                        videos: activeDisplay.flatMap(wallpaper(for:)).map { videos(for: $0.source) } ?? [])
    }

    func collection(_ id: String) -> VideoCollection? {
        switch id {
        case allVideos.id: allVideos
        case "favorites": favoriteVideos
        case "selected": selectedVideos
        default: collections.first { $0.id == id }
        }
    }

    func video(_ id: String) -> Video? { allVideos.videos.first { $0.id == id } }

    func toggleFavorite(_ video: Video) {
        if favorites.remove(video.id) == nil { favorites.insert(video.id) }
        save()
    }

    func space(of display: String) -> String { spaces[display] ?? "default" }

    func wallpaper(for display: String) -> Wallpaper? {
        displays[display]?.wallpaper(space: space(of: display))
    }

    // MARK: Wallpaper settings

    func assign(_ source: WallpaperSource, to display: String) {
        var wallpaper = self.wallpaper(for: display) ?? Wallpaper(source: source)
        wallpaper.source = source
        store(wallpaper, for: display)
        // It plays from the network meanwhile. The copy saves streaming it again on every
        // loop, and the lock screen needs a file.
        let missing = videos(for: source).filter { !isAvailable($0) }
        Task { await download(missing, reportErrors: true) }
    }

    /// Whether any display has a video wallpaper.
    var hasWallpaper: Bool { displays.values.contains { $0.shared != nil || !$0.spaces.isEmpty } }

    /// Back to the macOS wallpaper on this display, on all its Spaces.
    func removeWallpaper(from display: String) {
        displays[display] = DisplayConfig(allSpaces: displays[display]?.allSpaces ?? true)
        save()
    }

    func useOnAllDisplays(_ wallpaper: Wallpaper) {
        for screen in screens { displays[screen.id] = DisplayConfig(shared: wallpaper) }
        save()
    }

    /// Adds the video to the ones that rotate on the display, or takes it out. The last one stays.
    func toggle(_ video: Video, on display: String) {
        var ids = wallpaper(for: display).map { videos(for: $0.source).map(\.id) } ?? []
        if let index = ids.firstIndex(of: video.id) {
            guard ids.count > 1 else { return }
            ids.remove(at: index)
        } else {
            ids.append(video.id)
        }
        assign(ids.count == 1 ? .video(ids[0]) : .videos(ids), to: display)
    }

    func updateWallpaper(for display: String, _ change: (inout Wallpaper) -> Void) {
        guard var wallpaper = wallpaper(for: display) else { return }
        change(&wallpaper)
        store(wallpaper, for: display)
    }

    func setAllSpaces(_ on: Bool, for display: String) {
        var config = displays[display] ?? DisplayConfig()
        guard config.allSpaces != on else { return }
        if on {
            // Like macOS: the wallpaper of the current Space becomes the one for every Space.
            config.shared = config.wallpaper(space: space(of: display))
            config.spaces = [:]
        }
        config.allSpaces = on
        displays[display] = config
        save()
    }

    private func store(_ wallpaper: Wallpaper, for display: String) {
        var config = displays[display] ?? DisplayConfig()
        if config.allSpaces {
            config.shared = wallpaper
        } else {
            config.spaces[space(of: display)] = wallpaper
            // Spaces without their own choice fall back to the shared one.
            if config.shared == nil { config.shared = wallpaper }
        }
        displays[display] = config
        save()
    }

    // MARK: Library

    @discardableResult
    func createCollection(named name: String) -> String {
        let record = UserCollectionRecord(id: UUID().uuidString, name: name)
        userCollections.append(record)
        save()
        return record.id
    }

    func renameCollection(_ id: String, to name: String) {
        guard let index = userCollections.firstIndex(where: { $0.id == id }) else { return }
        userCollections[index].name = name
        save()
    }

    func deleteCollection(_ id: String) {
        guard let index = userCollections.firstIndex(where: { $0.id == id }) else { return }
        userCollections[index].videos.forEach(trash)
        userCollections.remove(at: index)
        if userCollections.isEmpty {
            userCollections = [UserCollectionRecord(id: UUID().uuidString, name: String(localized: "My Videos"))]
        }
        save()
    }

    func renameVideo(_ id: String, to name: String) {
        mutateVideo(id) { $0.name = name }
        save()
    }

    func moveVideo(_ id: String, to collectionID: String) {
        guard let from = userCollections.firstIndex(where: { $0.videos.contains { $0.id == id } }),
              let to = userCollections.firstIndex(where: { $0.id == collectionID }), from != to,
              let record = userCollections[from].videos.first(where: { $0.id == id }) else { return }
        userCollections[from].videos.removeAll { $0.id == id }
        userCollections[to].videos.append(record)
        save()
    }

    func deleteVideo(_ id: String) {
        for index in userCollections.indices {
            userCollections[index].videos.filter { $0.id == id }.forEach(trash)
            userCollections[index].videos.removeAll { $0.id == id }
        }
        save()
    }

    /// Copies the videos into the library, without audio, so the original files can be moved or deleted.
    func importVideos(_ urls: [URL], into collectionID: String) {
        let files = urls.filter { Self.videoExtensions.contains($0.pathExtension.lowercased()) }
        guard !files.isEmpty else { return }
        importing += files.count
        Task {
            var failed: [String] = []
            var repeated = 0
            for file in files {
                let id = UUID().uuidString
                let accessing = file.startAccessingSecurityScopedResource()
                do {
                    try FileManager.default.createDirectory(at: Paths.videos, withIntermediateDirectories: true)
                    try await VideoImporter.importVideo(from: file, to: Paths.userVideo(id))
                    if await isInLibrary(Paths.userVideo(id)) {
                        repeated += 1
                        removeFiles(of: id)
                    } else if let index = userCollections.firstIndex(where: { $0.id == collectionID }) {
                        userCollections[index].videos.append(
                            UserVideoRecord(id: id, name: file.deletingPathExtension().lastPathComponent))
                        save()
                    } else {
                        removeFiles(of: id)
                    }
                } catch {
                    try? FileManager.default.removeItem(at: Paths.userVideo(id))
                    failed.append(file.lastPathComponent)
                }
                if accessing { file.stopAccessingSecurityScopedResource() }
                importing -= 1
            }
            if !failed.isEmpty {
                errorMessage = String(localized: "These files could not be imported: \(failed.joined(separator: ", "))")
            } else if repeated > 0 {
                errorMessage = String(localized: "\(repeated) videos were already in the library and were not added again.")
            }
        }
    }

    func setLockAssets(_ assets: [String: LockAsset]) {
        guard assets != lockAssets else { return }
        lockAssets = assets
        writeState()
    }

    // MARK: Private

    private func mutateVideo(_ id: String, _ change: (inout UserVideoRecord) -> Void) {
        for c in userCollections.indices {
            if let v = userCollections[c].videos.firstIndex(where: { $0.id == id }) {
                change(&userCollections[c].videos[v])
            }
        }
    }

    /// Whether the library already has this footage, under any name.
    private func isInLibrary(_ file: URL) async -> Bool {
        guard let new = await VideoImporter.fingerprint(of: file) else { return false }
        for video in allVideos.videos where isAvailable(video) {
            if await VideoImporter.fingerprint(of: video.url) == new { return true }
        }
        return false
    }

    /// The Trash gets the file under the name it has in the app.
    private func trash(_ record: UserVideoRecord) {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appending(path: record.id)
        let named = folder.appending(path: record.name.replacing("/", with: "-") + ".mov")
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if (try? fm.moveItem(at: Paths.userVideo(record.id), to: named)) != nil {
            if (try? fm.trashItem(at: named, resultingItemURL: nil)) == nil {
                log.error("Could not move \(record.id, privacy: .public) to the Trash")
            }
        }
        try? fm.removeItem(at: folder)
        removeFiles(of: record.id)
        favorites.remove(record.id)
    }

    private func removeFiles(of id: String) {
        try? FileManager.default.removeItem(at: Paths.userVideo(id))
        Thumbnails.shared.remove(id)
    }

    private func save() {
        rebuildCollections()
        writeState()
        onChange?()
    }

    private func writeState() {
        let state = PersistedState(collections: userCollections, displays: displays, lockAssets: lockAssets, favorites: favorites)
        do {
            try FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(state).write(to: Paths.state, options: .atomic)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func rebuildCollections() {
        let user = userCollections.map { record in
            VideoCollection(
                id: record.id, name: record.name, isBuiltIn: false,
                videos: record.videos.map {
                    Video(id: $0.id, name: $0.name, url: Paths.userVideo($0.id), isBuiltIn: false)
                }.sortedByName())
        }
        collections = catalog + user
        allVideos = VideoCollection(id: "all", name: String(localized: "All Videos"), isBuiltIn: true,
                                    videos: collections.flatMap(\.videos).sortedByName())
    }
}
