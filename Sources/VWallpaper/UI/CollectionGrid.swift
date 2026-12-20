import SwiftUI

struct CollectionGrid: View {
    @Environment(AppModel.self) private var model
    let collection: VideoCollection
    let onAdd: () -> Void
    let onRename: (Video) -> Void
    let onDelete: (Video) -> Void

    private let columns = [GridItem(.adaptive(minimum: 170, maximum: 280), spacing: 16)]

    private var source: WallpaperSource? {
        model.activeDisplay.flatMap(model.wallpaper(for:))?.source
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(collection.name).font(.title2.weight(.semibold))
                Text("\(collection.videos.count) videos").foregroundStyle(.secondary)
                Spacer()
                if !collection.isBuiltIn {
                    Button("Add Videos…", action: onAdd)
                } else if !missing.isEmpty {
                    if collection.videos.contains(where: { model.downloading.contains($0.id) }) {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            model.download(collection, reportErrors: true)
                        } label: {
                            Label("Download All (\(megabytes(missing)) MB)", systemImage: "arrow.down.circle")
                        }
                    }
                }
            }
            if let author = collection.author {
                HStack(spacing: 6) {
                    Text("Videos by \(Text(author.name).bold())").foregroundStyle(.secondary)
                    Link(destination: author.url) { Image(systemName: "arrow.up.right.square") }
                        .help(author.url.absoluteString)
                }
                .font(.callout)
            }

            if collection.videos.isEmpty {
                emptyState
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                    RotateTile(isSelected: source == .collection(collection.id)) {
                        assign(.collection(collection.id))
                    }
                    ForEach(collection.videos) { video in
                        VideoTile(video: video, isSelected: source == .video(video.id),
                                  state: model.downloading.contains(video.id) ? .downloading
                                      : model.isAvailable(video) ? .ready : .remote) {
                            assign(.video(video.id))
                        }
                        .contextMenu { menu(for: video) }
                    }
                }
            }
        }
    }

    private var missing: [Video] { model.missingVideos(in: collection) }

    private func megabytes(_ videos: [Video]) -> Int {
        Int((Double(videos.compactMap(\.remote?.size).reduce(0, +)) / 1_000_000).rounded())
    }

    @ViewBuilder
    private func menu(for video: Video) -> some View {
        Button("Set as Wallpaper") { assign(.video(video.id)) }
        if !video.isBuiltIn {
            Divider()
            Button("Rename…") { onRename(video) }
            let others = model.userCollectionList.filter { $0.id != collection.id }
            if !others.isEmpty {
                Menu("Move to") {
                    ForEach(others) { target in
                        Button(target.name) { model.moveVideo(video.id, to: target.id) }
                    }
                }
            }
            Divider()
            Button("Delete…", role: .destructive) { onDelete(video) }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "film.stack").font(.system(size: 34)).foregroundStyle(.secondary)
            Text("Drop videos here or click Add Videos.").foregroundStyle(.secondary)
            Text("MOV, MP4 or M4V. They are copied into VWallpaper without sound.")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, minHeight: 220)
        .background(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
    }

    private func assign(_ source: WallpaperSource) {
        guard let display = model.activeDisplay else { return }
        model.assign(source, to: display)
    }
}

private struct VideoTile: View {
    enum State { case ready, remote, downloading }

    let video: Video
    let isSelected: Bool
    let state: State
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Thumbnail(video: video, cornerRadius: 10)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 3)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        switch state {
                        case .ready: EmptyView()
                        case .remote:
                            Image(systemName: "icloud.and.arrow.down")
                                .padding(6).background(.ultraThinMaterial, in: Circle()).padding(8)
                                .help(Text("Downloads when you choose it"))
                        case .downloading:
                            ProgressView().controlSize(.small)
                                .padding(6).background(.ultraThinMaterial, in: Circle()).padding(8)
                        }
                    }
                Text(video.name).font(.callout).lineLimit(1).truncationMode(.middle)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct RotateTile: View {
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(.quaternary)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        VStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 26, weight: .medium))
                            Text("Rotate collection").font(.callout.weight(.medium))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 3)
                    }
                Text("Every video, one after another").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct Thumbnail: View {
    let video: Video
    var cornerRadius: CGFloat = 8
    @State private var image: NSImage?

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(.quaternary)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .task(id: video.id) { image = await Thumbnails.shared.image(for: video) }
    }
}
