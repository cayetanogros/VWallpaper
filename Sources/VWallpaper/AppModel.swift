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

    /// Called after every settings or library change, to update the desktop.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var userCollections: [UserCollectionRecord] = []
    @ObservationIgnored private(set) var lockAssets: [String: LockAsset] = [:]
    @ObservationIgnored private var catalog: [VideoCollection] = []
    @ObservationIgnored private var downloadTasks: [String: Task<Bool, Never>] = [:]
    /// Latest choice per display, so a download that finishes late can't override a newer one.
    @ObservationIgnored private var requested: [String: WallpaperSource] = [:]

    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    init() {
        if let data = try? Data(contentsOf: Paths.state),
           let state = try? JSONDecoder().decode(PersistedState.self, from: data) {
            userCollections = state.collections
            displays = state.displays
            lockAssets = state.lockAssets
        }
        if userCollections.isEmpty {
            userCollections = [UserCollectionRecord(id: UUID().uuidString, name: String(localized: "My Videos"))]
        }
        rebuildCollections()
        Task { await loadCatalog() }
    }

    // MARK: Catalog

    func isAvailable(_ video: Video) -> Bool { video.remote == nil || available.contains(video.id) }

    func missingVideos(in collection: VideoCollection) -> [Video] { collection.videos.filter { !isAvailable($0) } }

    private func loadCatalog() async {
        let collections = await Catalog.load()
        guard !collections.isEmpty else { return }
        catalog = collections
        let catalogVideos = collections.flatMap(\.videos)
        available = Set(catalogVideos.filter { FileManager.default.fileExists(atPath: $0.url.path) }.map(\.id))
        Catalog.removeFiles(notIn: Set(catalogVideos.map(\.url)))
        rebuildCollections()
        onChange?()
        for collection in collections where collection.autoDownload {
            download(collection, reportErrors: false)
        }
        // Optional videos that are already chosen as a wallpaper but aren't on disk (yet, or anymore).
        let chosen = displays.values.flatMap { [$0.shared].compactMap { $0 } + Array($0.spaces.values) }
        let missing = Set(chosen.flatMap { videos(for: $0.source) }.filter { !isAvailable($0) }).sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        Task {
            for video in missing { await download(video, reportErrors: false) }
        }
    }

    private func videos(for source: WallpaperSource) -> [Video] {
        switch source {
        case .video(let id): video(id).map { [$0] } ?? []
        case .collection(let id): collection(id)?.videos ?? []
        }
    }

    func download(_ collection: VideoCollection, reportErrors: Bool) {
        Task {
            for video in missingVideos(in: collection) {
                await download(video, reportErrors: reportErrors)
            }
        }
    }

    @discardableResult
    func download(_ video: Video, reportErrors: Bool) async -> Bool {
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
        } else if reportErrors {
            errorMessage = String(localized: "\(video.name) could not be downloaded. Check your internet connection.")
        }
        return succeeded
    }

    // MARK: Lookup

    var activeDisplay: String? {
        if let selectedDisplay, screens.contains(where: { $0.id == selectedDisplay }) { return selectedDisplay }
        return screens.first?.id
    }

    var userCollectionList: [VideoCollection] { collections.filter { !$0.isBuiltIn } }

    func collection(_ id: String) -> VideoCollection? { collections.first { $0.id == id } }

    func video(_ id: String) -> Video? {
        for collection in collections {
            if let video = collection.videos.first(where: { $0.id == id }) { return video }
        }
        return nil
    }

    func space(of display: String) -> String { spaces[display] ?? "default" }

    func wallpaper(for display: String) -> Wallpaper? {
        displays[display]?.wallpaper(space: space(of: display))
    }

    // MARK: Wallpaper settings

    /// Catalog videos that aren't on disk yet are downloaded first; the current
    /// wallpaper stays until one of them is ready.
    func assign(_ source: WallpaperSource, to display: String) {
        requested[display] = source
        let videos = videos(for: source)
        let missing = videos.filter { !isAvailable($0) }
        var applied = missing.count < videos.count || videos.isEmpty
        if applied { apply(source, to: display) }
        guard !missing.isEmpty else { return }
        Task {
            for video in missing {
                guard await download(video, reportErrors: true), !applied, requested[display] == source else { continue }
                apply(source, to: display)
                applied = true
            }
        }
    }

    private func apply(_ source: WallpaperSource, to display: String) {
        var wallpaper = self.wallpaper(for: display) ?? Wallpaper(source: source)
        wallpaper.source = source
        store(wallpaper, for: display)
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
        userCollections[index].videos.forEach { removeFiles(of: $0.id) }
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
            userCollections[index].videos.removeAll { $0.id == id }
        }
        removeFiles(of: id)
        save()
    }

    /// Copies the videos into the library, without audio, so the original files can be moved or deleted.
    func importVideos(_ urls: [URL], into collectionID: String) {
        let files = urls.filter { Self.videoExtensions.contains($0.pathExtension.lowercased()) }
        guard !files.isEmpty else { return }
        importing += files.count
        Task {
            var failed: [String] = []
            for file in files {
                let id = UUID().uuidString
                let accessing = file.startAccessingSecurityScopedResource()
                do {
                    try FileManager.default.createDirectory(at: Paths.videos, withIntermediateDirectories: true)
                    try await VideoImporter.importVideo(from: file, to: Paths.userVideo(id))
                    if let index = userCollections.firstIndex(where: { $0.id == collectionID }) {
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
        let state = PersistedState(collections: userCollections, displays: displays, lockAssets: lockAssets)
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
    }
}
