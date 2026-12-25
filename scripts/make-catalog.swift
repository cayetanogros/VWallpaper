// Builds Catalog/catalog.json and the thumbnails from Catalog/collections.json:
//   swift scripts/make-catalog.swift
// Then publish the Catalog folder with scripts/upload-catalog.sh.
import AVFoundation
import AppKit
import CryptoKit

struct Source: Decodable {
    let id: String
    let name: [String: String]
    let folder: String
    let prefix: String
    let autoDownload: Bool
    let author: Author?
    /// Videos already published elsewhere, listed as they go in the catalog. `file` is a full URL.
    let videos: [Entry]?
}

struct Author: Codable { let name: String; let url: String }
struct Entry: Codable { let name, file, thumbnail: String; let size: Int; let sha256: String; var autoDownload: Bool? }
struct Collection: Encodable {
    let id: String
    let name: [String: String]
    let autoDownload: Bool
    let author: Author?
    let videos: [Entry]
}
struct Manifest: Encodable { let version: Int; let collections: [Collection] }

let root = URL(fileURLWithPath: "Catalog", isDirectory: true)
let fm = FileManager.default
let sources = try JSONDecoder().decode([Source].self, from: Data(contentsOf: root.appending(path: "collections.json")))

func sha256(_ url: URL) throws -> String {
    SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
}

func writeThumbnail(of video: URL, to file: URL) async throws {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: video))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 640, height: 640)
    let frame = try await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
    let data = NSBitmapImageRep(cgImage: frame).representation(using: .jpeg, properties: [.compressionFactor: 0.8])!
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: file)
}

var collections: [Collection] = []
for source in sources {
    let folder = root.appending(path: source.folder)
    let files = try fm.contentsOfDirectory(atPath: folder.path)
        .filter { $0.hasPrefix(source.prefix) && ["mp4", "mov", "m4v"].contains(($0 as NSString).pathExtension.lowercased()) }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    var entries: [Entry] = []
    for file in files {
        let url = folder.appending(path: file)
        let name = (file as NSString).deletingPathExtension
        let thumbnail = "\(source.folder)/thumbnails/\(name).jpg"
        try await writeThumbnail(of: url, to: root.appending(path: thumbnail))
        let size = try fm.attributesOfItem(atPath: url.path)[.size] as! Int
        entries.append(Entry(name: name, file: "\(source.folder)/\(file)", thumbnail: thumbnail, size: size, sha256: try sha256(url)))
    }
    entries += source.videos ?? []
    print("\(source.id): \(entries.count) videos")
    collections.append(Collection(id: source.id, name: source.name, autoDownload: source.autoDownload,
                                  author: source.author, videos: entries))
}

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
try encoder.encode(Manifest(version: 1, collections: collections)).write(to: root.appending(path: "catalog.json"))
print("Wrote Catalog/catalog.json")
