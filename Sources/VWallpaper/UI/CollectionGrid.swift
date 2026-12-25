import SwiftUI

struct CollectionGrid: View {
    @Environment(AppModel.self) private var model
    let collection: VideoCollection
    let search: String
    let onAdd: () -> Void
    let onRename: (Video) -> Void
    let onDelete: (Video) -> Void

    private let columns = [GridItem(.adaptive(minimum: 170, maximum: 280), spacing: 16)]

    private var source: WallpaperSource? {
        model.activeDisplay.flatMap(model.wallpaper(for:))?.source
    }

    private var videos: [Video] {
        search.isEmpty ? collection.videos : collection.videos.filter { $0.name.localizedStandardContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                header
                if let author = collection.author {
                    HStack(spacing: 6) {
                        Text("Videos by \(Text(author.name).bold())").foregroundStyle(.secondary)
                        Link(destination: author.url) { Image(systemName: "arrow.up.right.square") }
                            .help(author.url.absoluteString)
                            .accessibilityLabel(Text(author.url.absoluteString))
                    }
                    .font(.callout)
                }
                if !videos.isEmpty, source?.rotates != true {
                    Text("Select several videos to rotate them.").font(.callout).foregroundStyle(.secondary)
                }
            }

            if videos.isEmpty {
                emptyState
            } else {
                let selected = Set(source.map(model.videos(for:))?.map(\.id) ?? [])
                let onScreen = model.activeDisplay.flatMap { model.nowShowing[$0] }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                    ForEach(videos) { video in
                        VideoTile(video: video, isSelected: selected.contains(video.id), isOnScreen: onScreen == video.id) {
                            guard let display = model.activeDisplay else { return }
                            model.toggle(video, on: display)
                        }
                        .contextMenu { menu(for: video) }
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            (search.isEmpty ? Text(collection.name) : Text("Results")).font(.title2.weight(.semibold)).lineLimit(1)
            Text("\(videos.count) videos").foregroundStyle(.secondary).fixedSize()
            Spacer()
            if !missing.isEmpty, search.isEmpty {
                if missing.contains(where: { model.downloading.contains($0.id) }) {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Download All (\(megabytes(missing)) MB)", systemImage: "arrow.down.circle") {
                        model.download(collection, reportErrors: true)
                    }
                    .help(Text("Keeps them on this Mac, to use them offline"))
                }
            }
            if collection.videos.count > 1, search.isEmpty, collection.id != "selected" {
                if source == .collection(collection.id) {
                    Button("Keep Only the Current One", systemImage: "checkmark.circle") {
                        if let current = model.activeDisplay.flatMap({ model.nowShowing[$0] }) { assign(.video(current)) }
                    }
                } else {
                    Button("Rotate All", systemImage: "arrow.triangle.2.circlepath") { assign(.collection(collection.id)) }
                        .help(Text("Shows every video of this collection, one after another"))
                }
            }
            if !collection.isBuiltIn { Button("Add Videos…", action: onAdd) }
        }
    }

    private var missing: [Video] { model.missingVideos(in: collection) }

    private func megabytes(_ videos: [Video]) -> Int {
        Int((Double(videos.compactMap(\.remote?.size).reduce(0, +)) / 1_000_000).rounded())
    }

    @ViewBuilder
    private func menu(for video: Video) -> some View {
        Button("Show Only This Video") { assign(.video(video.id)) }
        Button(model.favorites.contains(video.id) ? "Remove from Favorites" : "Add to Favorites") { model.toggleFavorite(video) }
        if !video.isBuiltIn {
            Divider()
            Button("Rename…") { onRename(video) }
            let others = model.userCollectionList.filter { !$0.videos.contains(video) }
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

    @ViewBuilder
    private var emptyState: some View {
        if !search.isEmpty {
            ContentUnavailableView.search(text: search).frame(maxWidth: .infinity, minHeight: 240)
        } else if collection.id == "favorites" {
            ContentUnavailableView("No Favorites Yet", systemImage: "heart",
                                   description: Text("Click the heart on a video to find it here."))
                .frame(maxWidth: .infinity, minHeight: 240)
        } else if collection.id == "selected" {
            ContentUnavailableView("No video wallpaper", systemImage: "checkmark.circle",
                                   description: Text("Click a video in any collection to use it as your wallpaper."))
                .frame(maxWidth: .infinity, minHeight: 240)
        } else if collection.isBuiltIn {
            if model.catalogFailed {
                ContentUnavailableView {
                    Label("The Catalog Could Not Be Loaded", systemImage: "wifi.slash")
                } description: {
                    Text("Check your internet connection. You can add your own videos meanwhile.")
                } actions: {
                    Button("Try Again") { model.retryCatalog() }
                }
                .frame(maxWidth: .infinity, minHeight: 240)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 240)
            }
        } else {
            ContentUnavailableView {
                Label("Drop Videos Here", systemImage: "film.stack")
            } description: {
                Text("MOV, MP4 or M4V. They are copied into VWallpaper without sound.")
            } actions: {
                Button("Add Videos…", action: onAdd)
            }
            .frame(maxWidth: .infinity, minHeight: 240)
            .background(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary, style: StrokeStyle(lineWidth: 2, dash: [8, 6])))
        }
    }

    private func assign(_ source: WallpaperSource) {
        guard let display = model.activeDisplay else { return }
        model.assign(source, to: display)
    }
}

private struct VideoTile: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var isPreviewing = false

    let video: Video
    let isSelected: Bool
    let isOnScreen: Bool
    let action: () -> Void

    private var isFavorite: Bool { model.favorites.contains(video.id) }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Thumbnail(video: video, cornerRadius: 10)
                    .overlay {
                        if isPreviewing {
                            VideoPreview(url: model.playbackURL(of: video))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 3)
                    }
                    .overlay(alignment: .topLeading) {
                        if isSelected || isHovered {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(.white, isSelected ? Color.accentColor : .white)
                                .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                                .padding(8)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) { downloadBadge }
                HStack(spacing: 5) {
                    Text(video.name).lineLimit(1).truncationMode(.middle)
                    if isOnScreen {
                        Image(systemName: "display").foregroundStyle(Color.accentColor)
                            .help(Text("On screen now"))
                    }
                }
                .font(.callout)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(video.name))
        .accessibilityValue(isOnScreen ? Text("On screen now") : Text(verbatim: ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .overlay(alignment: .topTrailing) { favoriteButton }
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.15)) { isHovered = hovering }
        }
        .task(id: isHovered) {
            // Only a pointer that stays gets a preview, not one passing by.
            guard isHovered, !reduceMotion, (try? await Task.sleep(for: .milliseconds(400))) != nil else {
                isPreviewing = false
                return
            }
            isPreviewing = true
        }
    }

    private var favoriteButton: some View {
        Button { model.toggleFavorite(video) } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isFavorite ? Color.pink : .white)
                .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                .padding(10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isFavorite || isHovered ? 1 : 0)
        .help(isFavorite ? Text("Remove from Favorites") : Text("Add to Favorites"))
        .accessibilityLabel(isFavorite ? Text("Remove from Favorites") : Text("Add to Favorites"))
    }

    @ViewBuilder
    private var downloadBadge: some View {
        if model.downloading.contains(video.id) {
            ProgressView().controlSize(.small)
                .padding(6).background(.regularMaterial, in: Circle()).padding(8)
        } else if !model.isAvailable(video) {
            Image(systemName: "icloud.and.arrow.down")
                .padding(6).background(.regularMaterial, in: Circle()).padding(8)
                .help(Text("Downloads when you choose it"))
        }
    }
}

/// Plays a video, muted, over its thumbnail.
private struct VideoPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> VideoWallpaperView {
        let view = VideoWallpaperView(frame: .zero)
        view.fadeDuration = 0.25
        return view
    }

    func updateNSView(_ view: VideoWallpaperView, context: Context) {
        view.show(url: url, fit: .fill, color: .clear)
    }

    static func dismantleNSView(_ view: VideoWallpaperView, coordinator: ()) { view.stop() }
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
