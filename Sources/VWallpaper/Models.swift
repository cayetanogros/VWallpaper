import AppKit
import OSLog
import SwiftUI

let log = Logger(subsystem: "com.vwallpaper.VWallpaper", category: "app")

enum FitMode: String, Codable, CaseIterable, Identifiable {
    case fill, fit, stretch, center

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .fill: "Fill Screen"
        case .fit: "Fit to Screen"
        case .stretch: "Stretch to Fill Screen"
        case .center: "Center"
        }
    }

    /// Fit and Center leave part of the screen uncovered, painted with the fill color.
    var usesFillColor: Bool { self == .fit || self == .center }
}

struct RGBColor: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double

    static let black = RGBColor(red: 0, green: 0, blue: 0)

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(_ color: NSColor) {
        let rgb = color.usingColorSpace(.sRGB) ?? .black
        self.init(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
    }

    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
}

enum WallpaperSource: Codable, Hashable {
    case video(String)
    /// Videos picked one by one, from any collection, that rotate.
    case videos([String])
    case collection(String)

    var rotates: Bool {
        if case .video = self { false } else { true }
    }
}

struct Wallpaper: Codable, Equatable {
    var source: WallpaperSource
    var fit: FitMode = .fill
    var color: RGBColor = .black
    /// Rotation interval, only used when `source` is a collection.
    var minutes: Int = 10
    var shuffle = false

    static let minuteRange = 1...90
}

/// Mirrors System Settings > Wallpaper: one wallpaper for every Space of a display,
/// or one per Space, with `shared` as the fallback for Spaces that have none.
struct DisplayConfig: Codable, Equatable {
    var allSpaces = true
    var shared: Wallpaper?
    var spaces: [String: Wallpaper] = [:]

    /// The settings slot that applies to `space`: the Space itself or "all".
    func slot(space: String) -> String {
        !allSpaces && spaces[space] != nil ? space : "all"
    }

    func wallpaper(space: String) -> Wallpaper? {
        slot(space: space) == "all" ? shared : spaces[space]
    }
}

struct Video: Identifiable, Hashable {
    let id: String
    var name: String
    /// Local file. For catalog videos it only exists once downloaded.
    let url: URL
    /// Catalog videos can't be renamed, moved or deleted.
    let isBuiltIn: Bool
    var remote: RemoteFile? = nil
}

/// Where a catalog video is downloaded from, and how to check it arrived intact.
struct RemoteFile: Hashable {
    let url: URL
    let thumbnail: URL
    let size: Int
    let sha256: String
    /// Downloaded on its own at launch; other catalog videos download when chosen.
    let autoDownload: Bool
}

struct Author: Codable, Hashable {
    let name: String
    let url: URL
}

struct VideoCollection: Identifiable, Hashable {
    let id: String
    var name: String
    let isBuiltIn: Bool
    var videos: [Video]
    var author: Author? = nil
}

struct ScreenInfo: Identifiable, Equatable {
    let id: String
    let name: String
}

/// The copy of a display's current video that macOS shows on the lock screen.
struct LockAsset: Codable, Equatable {
    var assetID: String
    var videoID: String
    var name: String
}

/// Why the wallpaper is standing still although the desktop is visible.
enum PauseReason: Equatable {
    case user
    case battery
    case lowPower
}

enum LockStatus: Equatable {
    case idle
    case syncing
    case synced
    case unsupported
    case failed(String)
}

// MARK: - Persistence

struct UserVideoRecord: Codable, Equatable {
    var id: String
    var name: String
}

struct UserCollectionRecord: Codable, Equatable {
    var id: String
    var name: String
    var videos: [UserVideoRecord] = []
}

struct PersistedState: Codable {
    var collections: [UserCollectionRecord] = []
    var displays: [String: DisplayConfig] = [:]
    var lockAssets: [String: LockAsset] = [:]
    /// Optional: files written by earlier versions don't have it.
    var favorites: Set<String>?
}

enum Paths {
    static let support = URL.applicationSupportDirectory.appending(path: "VWallpaper", directoryHint: .isDirectory)
    static let videos = support.appending(path: "Videos", directoryHint: .isDirectory)
    static let thumbnails = support.appending(path: "Thumbnails", directoryHint: .isDirectory)
    static let backup = support.appending(path: "Backup", directoryHint: .isDirectory)
    static let state = support.appending(path: "state.json")
    static let catalog = support.appending(path: "Catalog", directoryHint: .isDirectory)
    static let catalogCache = support.appending(path: "catalog.json")

    static func userVideo(_ id: String) -> URL { videos.appending(path: "\(id).mov") }
}

extension Array where Element == Video {
    func sortedByName() -> [Video] {
        sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Stable across reboots and reconnections, the same identifier macOS uses for Spaces.
    var displayUUID: String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else {
            return String(displayID)
        }
        return CFUUIDCreateString(nil, uuid) as String
    }
}
