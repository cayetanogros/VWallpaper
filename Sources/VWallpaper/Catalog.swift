import CryptoKit
import Foundation

/// catalog.json, published next to the videos it lists. Paths are relative to it.
struct CatalogManifest: Codable {
    struct Collection: Codable {
        let id: String
        /// Language code -> name.
        let name: [String: String]
        let autoDownload: Bool
        let author: Author?
        let videos: [Entry]
    }

    struct Entry: Codable {
        let name: String
        let file: String
        let thumbnail: String
        let size: Int
        let sha256: String
        /// Overrides the collection's autoDownload, for videos too large to fetch unasked.
        let autoDownload: Bool?
    }

    let version: Int
    let collections: [Collection]
}

enum Catalog {
    /// `defaults write com.vwallpaper.VWallpaper catalogURL <url>` overrides Info.plist, for testing.
    static var url: URL? {
        let value = UserDefaults.standard.string(forKey: "catalogURL")
            ?? Bundle.main.object(forInfoDictionaryKey: "VWCatalogURL") as? String
        guard let value, !value.isEmpty else { return nil }
        return URL(string: value)
    }

    /// The published catalog, or the last copy fetched, so downloaded videos keep working offline.
    static func load() async -> [VideoCollection] {
        if let url, let (data, response) = try? await URLSession.shared.data(from: url),
           (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
           let manifest = try? JSONDecoder().decode(CatalogManifest.self, from: data) {
            try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
            try? data.write(to: Paths.catalogCache, options: .atomic)
            UserDefaults.standard.set(url.absoluteString, forKey: cachedBaseKey)
            return collections(from: manifest, base: url)
        }
        guard let base = UserDefaults.standard.string(forKey: cachedBaseKey).flatMap(URL.init(string:)),
              let data = try? Data(contentsOf: Paths.catalogCache),
              let manifest = try? JSONDecoder().decode(CatalogManifest.self, from: data) else { return [] }
        return collections(from: manifest, base: base)
    }

    private static let cachedBaseKey = "cachedCatalogURL"

    /// Downloads to a temporary file and moves it into place only if the checksum matches.
    static func download(_ remote: RemoteFile, to destination: URL) async throws {
        let (temporary, response) = try await URLSession.shared.download(from: remote.url)
        defer { try? FileManager.default.removeItem(at: temporary) }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        guard try sha256(of: temporary) == remote.sha256 else { throw URLError(.cannotDecodeContentData) }
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: destination)
        try fm.moveItem(at: temporary, to: destination)
    }

    /// Deletes downloads the catalog no longer lists, such as replaced videos.
    static func removeFiles(notIn keep: Set<URL>) {
        let fm = FileManager.default
        guard let files = fm.enumerator(at: Paths.catalog, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        let kept = Set(keep.map(\.standardizedFileURL.path))
        for case let file as URL in files where (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            if !kept.contains(file.standardizedFileURL.path) { try? fm.removeItem(at: file) }
        }
    }

    private static func collections(from manifest: CatalogManifest, base: URL) -> [VideoCollection] {
        manifest.collections.map { collection in
            let title = localized(collection.name)
            let videos = collection.videos.compactMap { entry -> Video? in
                guard let file = URL(string: entry.file, relativeTo: base)?.absoluteURL,
                      let thumbnail = URL(string: entry.thumbnail, relativeTo: base)?.absoluteURL else { return nil }
                // Named after the checksum, so a replaced video is downloaded again.
                let local = Paths.catalog.appending(path: collection.id)
                    .appending(path: "\(entry.sha256.prefix(16)).\(file.pathExtension)")
                return Video(id: "catalog:\(collection.id)/\(entry.file)", name: displayName(entry.name, in: collection.id, titled: title), url: local, isBuiltIn: true,
                             remote: RemoteFile(url: file, thumbnail: thumbnail, size: entry.size, sha256: entry.sha256,
                                                autoDownload: entry.autoDownload ?? collection.autoDownload))
            }
            return VideoCollection(id: "catalog:\(collection.id)", name: title, isBuiltIn: true,
                                   videos: videos.sortedByName(), author: collection.author)
        }
    }

    /// "espacio-1" reads "Espacio 1" or "Space 1".
    private static func displayName(_ name: String, in collection: String, titled title: String) -> String {
        guard name.hasPrefix(collection + "-"), let number = Int(name.dropFirst(collection.count + 1)) else { return name }
        return "\(title) \(number)"
    }

    private static func localized(_ names: [String: String]) -> String {
        for language in Locale.preferredLanguages {
            if let code = Locale.Language(identifier: language).languageCode?.identifier, let name = names[code] {
                return name
            }
        }
        return names["en"] ?? names.values.first ?? ""
    }

    private static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
