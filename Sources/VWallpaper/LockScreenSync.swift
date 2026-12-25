import AVFoundation
import AppKit

/// Shows each display's current video on the lock screen.
///
/// macOS has no API for this. The lock screen plays the system "aerial" wallpaper, so the
/// video is registered as a custom aerial in the user's wallpaper store and selected as
/// the system wallpaper. Each new video gets a fresh asset id, so the still frames the agent
/// caches for old ids are never reused. (Clearing that cache would mean reading the agent's
/// container, which triggers macOS's "access data from other apps" prompt.)
@MainActor
final class LockScreenSync {
    private let model: AppModel
    private var lastRequest: [String: String] = [:]
    private var lastMain: String?
    private var task: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
    }

    func update(_ videos: [String: Video], mainDisplay: String?) {
        if !model.hasWallpaper { return restore() }
        let request = videos.mapValues(\.id)
        guard !videos.isEmpty, request != lastRequest || mainDisplay != lastMain else { return }
        lastRequest = request
        lastMain = mainDisplay
        task?.cancel()
        task = Task {
            // Debounce: rotation, Space switches and quick clicks settle before touching the system.
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            model.lockStatus = .syncing
            let targets = videos.map { AerialStore.Target(display: $0.key, videoID: $0.value.id, url: $0.value.url, name: $0.value.name) }
            let current = model.lockAssets
            do {
                let assets = try await AerialStore.sync(targets: targets, mainDisplay: mainDisplay, current: current)
                model.setLockAssets(assets)
                model.lockStatus = .synced
                log.notice("Lock screen synced: \(assets.mapValues(\.name), privacy: .public)")
            } catch AerialStore.SyncError.unsupported {
                model.lockStatus = .unsupported
            } catch {
                log.error("Lock screen sync failed: \(error, privacy: .public)")
                model.lockStatus = .failed(error.localizedDescription)
            }
        }
    }
}

extension LockScreenSync {
    /// No display has a video any more: give macOS back the wallpaper it had.
    private func restore() {
        guard !model.lockAssets.isEmpty else { return }
        let assets = model.lockAssets
        lastRequest = [:]
        lastMain = nil
        task?.cancel()
        do {
            try AerialStore.restore(assets)
            log.notice("System wallpaper restored")
        } catch {
            log.error("Restoring the system wallpaper failed: \(error, privacy: .public)")
        }
        model.setLockAssets([:])
        model.lockStatus = .idle
    }
}

enum AerialStore {
    enum SyncError: Error { case unsupported }

    struct Target: Sendable {
        let display: String
        let videoID: String
        let url: URL
        let name: String
    }

    static let categoryID = "6B1D3F0A-9C2E-4E7B-A5D4-2F8E1C7B9A01"
    static let subcategoryID = "6B1D3F0A-9C2E-4E7B-A5D4-2F8E1C7B9A02"

    private static let base = URL.libraryDirectory.appending(path: "Application Support/com.apple.wallpaper")
    private static let aerials = base.appending(path: "aerials")
    private static let manifest = aerials.appending(path: "manifest/entries.json")
    private static let store = base.appending(path: "Store/Index.plist")

    private static func videoFile(_ assetID: String) -> URL { aerials.appending(path: "videos/\(assetID).mov") }
    private static func thumbnailFile(_ assetID: String) -> URL { aerials.appending(path: "thumbnails/\(assetID).png") }

    /// Returns the lock screen assets now in place, per display.
    static func sync(targets: [Target], mainDisplay: String?, current: [String: LockAsset]) async throws -> [String: LockAsset] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: manifest.path), fm.fileExists(atPath: store.path) else { throw SyncError.unsupported }
        try backupOriginals()

        removeLeftovers(keeping: Set(current.values.map(\.assetID)))
        var assets = current
        var changed = false
        for target in targets {
            if let asset = assets[target.display], asset.videoID == target.videoID,
               fm.fileExists(atPath: videoFile(asset.assetID).path) { continue }
            let assetID = UUID().uuidString
            // Noted before the copy exists, so quitting halfway can't leak it.
            createdAssets.append(assetID)
            try fm.createDirectory(at: videoFile(assetID).deletingLastPathComponent(), withIntermediateDirectories: true)
            try await VideoImporter.importVideo(from: target.url, to: videoFile(assetID)) // drops any sound
            try await writeThumbnail(of: target.url, to: thumbnailFile(assetID))
            if let old = assets[target.display] { removeFiles(of: old.assetID) }
            assets[target.display] = LockAsset(assetID: assetID, videoID: target.videoID, name: target.name)
            changed = true
        }
        // Displays that are gone or have no video keep their asset only while it is still on disk.
        assets = assets.filter { fm.fileExists(atPath: videoFile($0.value.assetID).path) }

        let ordered = assets.sorted { $0.key < $1.key }
        changed = try writeManifest(ordered.map(\.value)) || changed
        let mainAsset = mainDisplay.flatMap { assets[$0] } ?? ordered.first?.value
        if let mainAsset {
            changed = try writeStore(main: mainAsset.assetID, perDisplay: assets.mapValues(\.assetID)) || changed
        }
        if changed { restartWallpaperAgent() }
        return assets
    }

    /// Removes our videos and brings back the wallpaper from before the first sync,
    /// unless another one has been chosen in System Settings since.
    static func restore(_ assets: [String: LockAsset]) throws {
        let ours = Set(assets.values.map(\.assetID))
        let root = try PropertyListSerialization.propertyList(from: Data(contentsOf: store), format: nil) as? [String: Any]
        if let current = assetID(of: root?["AllSpacesAndDisplays"]), ours.contains(current) {
            try Data(contentsOf: Paths.backup.appending(path: store.lastPathComponent)).write(to: store, options: .atomic)
        }
        // The next sync backs up whatever is in place by then.
        try? FileManager.default.removeItem(at: Paths.backup)
        _ = try writeManifest([])
        ours.forEach(removeFiles)
        restartWallpaperAgent()
    }

    // MARK: entries.json

    private static func writeManifest(_ assets: [LockAsset]) throws -> Bool {
        let data = try Data(contentsOf: manifest)
        guard var root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        var entries = root["assets"] as? [[String: Any]] ?? []
        var categories = root["categories"] as? [[String: Any]] ?? []

        let ours = entries.filter { ($0["categories"] as? [String])?.contains(categoryID) == true }
        let present = Set(ours.compactMap { $0["id"] as? String })
        let listed = categories.contains { $0["id"] as? String == categoryID }
        if present == Set(assets.map(\.assetID)), listed == !assets.isEmpty {
            return false
        }

        entries.removeAll { ($0["categories"] as? [String])?.contains(categoryID) == true }
        for (order, asset) in assets.enumerated() {
            entries.append([
                "id": asset.assetID,
                "shotID": "VWALLPAPER_\(order)",
                "localizedNameKey": asset.name,
                "accessibilityLabel": asset.name,
                "showInTopLevel": true,
                "includeInShuffle": false,
                "preferredOrder": order,
                "categories": [categoryID],
                "subcategories": [subcategoryID],
                "pointsOfInterest": ["0": "VWALLPAPER_\(order)"],
                "previewImage": thumbnailFile(asset.assetID).absoluteString,
                "url-4K-SDR-240FPS": videoFile(asset.assetID).absoluteString,
            ])
        }
        categories.removeAll { $0["id"] as? String == categoryID }
        if let representative = assets.first?.assetID { categories.append([
            "id": categoryID,
            "localizedNameKey": "VWallpaper",
            "localizedDescriptionKey": "VWallpaper",
            "preferredOrder": 99,
            "previewImage": "",
            "representativeAssetID": representative,
            "subcategories": [[
                "id": subcategoryID,
                "localizedNameKey": "VWallpaper",
                "localizedDescriptionKey": "VWallpaper",
                "preferredOrder": 0,
                "previewImage": "",
                "representativeAssetID": representative,
            ]],
        ]) }
        root["assets"] = entries
        root["categories"] = categories
        try JSONSerialization.data(withJSONObject: root).write(to: manifest, options: .atomic)
        return true
    }

    // MARK: Index.plist

    private static func writeStore(main: String, perDisplay: [String: String]) throws -> Bool {
        let data = try Data(contentsOf: store)
        guard var root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return false }

        var changed = false
        func set(_ entry: inout Any?, to target: String) {
            guard assetID(of: entry) != target else { return }
            entry = storeEntry(assetID: target)
            changed = true
        }

        var all: Any? = root["AllSpacesAndDisplays"]
        set(&all, to: main)
        root["AllSpacesAndDisplays"] = all

        // Every per-display entry, including ones for displays macOS remembers but that are unplugged.
        var displays = root["Displays"] as? [String: Any] ?? [:]
        for key in Set(displays.keys).union(perDisplay.keys) {
            var entry: Any? = displays[key]
            set(&entry, to: perDisplay[key] ?? main)
            displays[key] = entry
        }
        root["Displays"] = displays

        // Spaces can carry their own per-display choices, which would win over the ones above.
        var spaces = root["Spaces"] as? [String: Any] ?? [:]
        for (spaceKey, value) in spaces {
            guard var space = value as? [String: Any] else { continue }
            if space["Default"] != nil {
                var entry: Any? = space["Default"]
                set(&entry, to: main)
                space["Default"] = entry
            }
            if var spaceDisplays = space["Displays"] as? [String: Any] {
                for key in spaceDisplays.keys {
                    var entry: Any? = spaceDisplays[key]
                    set(&entry, to: perDisplay[key] ?? main)
                    spaceDisplays[key] = entry
                }
                space["Displays"] = spaceDisplays
            }
            spaces[spaceKey] = space
        }
        root["Spaces"] = spaces

        guard changed else { return false }
        let output = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        try output.write(to: store, options: .atomic)
        return true
    }

    /// "linked" makes the desktop, screen saver and lock screen share the choice.
    private static func storeEntry(assetID: String) -> [String: Any] {
        let configuration = (try? PropertyListSerialization.data(
            fromPropertyList: ["assetID": assetID], format: .binary, options: 0)) ?? Data()
        let choice: [String: Any] = [
            "Provider": "com.apple.wallpaper.choice.aerials",
            "Files": [Any](),
            "Configuration": configuration,
        ]
        let now = Date()
        return ["Type": "linked", "Linked": ["Content": ["Choices": [choice]], "LastSet": now, "LastUse": now]]
    }

    private static func assetID(of entry: Any?) -> String? {
        guard let entry = entry as? [String: Any], entry["Type"] as? String == "linked",
              let linked = entry["Linked"] as? [String: Any],
              let content = linked["Content"] as? [String: Any],
              let choice = (content["Choices"] as? [[String: Any]])?.first,
              choice["Provider"] as? String == "com.apple.wallpaper.choice.aerials",
              let data = choice["Configuration"] as? Data,
              let configuration = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return configuration["assetID"] as? String
    }

    // MARK: Files and processes

    /// Keeps the user's wallpaper settings from before VWallpaper first changed them.
    private static func backupOriginals() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Paths.backup, withIntermediateDirectories: true)
        for file in [store, manifest] {
            let copy = Paths.backup.appending(path: file.lastPathComponent)
            if !fm.fileExists(atPath: copy.path) { try fm.copyItem(at: file, to: copy) }
        }
    }

    private static func writeThumbnail(of video: URL, to file: URL) async throws {
        let frame = try await VideoImporter.frame(of: video, maxSize: CGSize(width: 480, height: 480))
        guard let png = NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:]) else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: file, options: .atomic)
    }

    /// Every asset copied into the system folder that may still be there.
    private static var createdAssets: [String] {
        get { UserDefaults.standard.stringArray(forKey: "lockScreenAssets") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "lockScreenAssets") }
    }

    private static func removeLeftovers(keeping current: Set<String>) {
        createdAssets.filter { !current.contains($0) }.forEach(removeFiles)
        createdAssets.removeAll { !current.contains($0) }
    }

    private static func removeFiles(of assetID: String) {
        try? FileManager.default.removeItem(at: videoFile(assetID))
        try? FileManager.default.removeItem(at: thumbnailFile(assetID))
    }

    /// The agent reads the store at launch; launchd starts it again at once.
    private static func restartWallpaperAgent() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["WallpaperAgent"]
        try? process.run()
        process.waitUntilExit()
    }
}
