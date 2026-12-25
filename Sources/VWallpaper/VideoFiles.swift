import AVFoundation
import AppKit

enum VideoImporter {
    enum ImportError: Error { case noVideoTrack, exportUnavailable }

    /// Rewrites the file as .mov with only its video track: wallpapers never play sound,
    /// and the lock screen expects a QuickTime movie. Passthrough, so no quality loss.
    static func importVideo(from source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw ImportError.noVideoTrack }
        let (range, transform) = try await track.load(.timeRange, .preferredTransform)
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw ImportError.exportUnavailable }
        try videoTrack.insertTimeRange(range, of: track, at: .zero)
        videoTrack.preferredTransform = transform
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
        else { throw ImportError.exportUnavailable }
        try await export.export(to: destination, as: .mov)
    }

    /// Length and size of the video track. Rewriting the container doesn't change them, so two
    /// files that match hold the same footage.
    static func fingerprint(of url: URL) async -> [Int64]? {
        guard let track = try? await AVURLAsset(url: url).loadTracks(withMediaType: .video).first,
              let (range, bytes) = try? await track.load(.timeRange, .totalSampleDataLength), bytes > 0 else { return nil }
        return [Int64((range.duration.seconds * 1000).rounded()), bytes]
    }

    static func frame(of url: URL, maxSize: CGSize) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maxSize
        return try await generator.image(at: CMTime(seconds: 1, preferredTimescale: 600)).image
    }
}

/// Library thumbnails, cached in memory and on disk.
@MainActor
final class Thumbnails {
    static let shared = Thumbnails()
    private var cache: [String: NSImage] = [:]

    func image(for video: Video) async -> NSImage? {
        if let image = cache[video.id] { return image }
        let file = Self.file(for: video.id)
        if let image = NSImage(contentsOf: file) {
            cache[video.id] = image
            return image
        }
        // Catalog videos may not be downloaded yet: use their published thumbnail.
        if let remote = video.remote, !FileManager.default.fileExists(atPath: video.url.path) {
            guard let (data, _) = try? await URLSession.shared.data(from: remote.thumbnail),
                  let image = NSImage(data: data) else { return nil }
            try? FileManager.default.createDirectory(at: Paths.thumbnails, withIntermediateDirectories: true)
            try? data.write(to: file)
            cache[video.id] = image
            return image
        }
        guard let frame = try? await VideoImporter.frame(of: video.url, maxSize: CGSize(width: 640, height: 640)) else { return nil }
        let bitmap = NSBitmapImageRep(cgImage: frame)
        if let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) {
            try? FileManager.default.createDirectory(at: Paths.thumbnails, withIntermediateDirectories: true)
            try? data.write(to: file)
        }
        let image = NSImage(cgImage: frame, size: .zero)
        cache[video.id] = image
        return image
    }

    func remove(_ videoID: String) {
        cache[videoID] = nil
        try? FileManager.default.removeItem(at: Self.file(for: videoID))
    }

    private static func file(for videoID: String) -> URL {
        let safe = String(videoID.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? $0 : "_" })
        return Paths.thumbnails.appending(path: "\(safe).jpg")
    }
}
