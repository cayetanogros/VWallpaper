import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: String?
    @State private var showImporter = false
    @State private var renaming: RenameTarget?
    @State private var renameText = ""
    @State private var deleting: DeleteTarget?

    private var selectedCollection: VideoCollection? {
        selection.flatMap(model.collection) ?? model.collections.first
    }

    /// Imports go into the selected collection, or the first of the user's own.
    private var importTarget: VideoCollection? {
        if let selected = selectedCollection, !selected.isBuiltIn { return selected }
        return model.userCollectionList.first
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    DisplayPanel()
                    if let collection = selectedCollection {
                        CollectionGrid(
                            collection: collection,
                            onAdd: { showImporter = true },
                            onRename: { beginRename(.video($0.id), current: $0.name) },
                            onDelete: { deleting = .video($0) })
                    }
                }
                .padding(24)
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let target = importTarget else { return false }
                importVideos(urls, into: target)
                return true
            }
        }
        .toolbar {
            ToolbarItem {
                if model.importing > 0 {
                    ProgressView().controlSize(.small)
                        .help(Text("Importing \(model.importing) videos…"))
                }
            }
            ToolbarItem {
                Button("Add Videos", systemImage: "plus") { showImporter = true }
                    .help(Text("Add videos to a collection"))
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.movie], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, let target = importTarget {
                importVideos(urls, into: target)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .addVideosRequested)) { _ in showImporter = true }
        .alert(renameTitle, isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { commitRename() }
        }
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { commitDelete() }
        } message: {
            Text("This removes the copy stored by VWallpaper. Your original file is not affected.")
        }
        .alert("Something went wrong",
               isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var sidebar: some View {
        List(selection: $selection) {
            Section("Collections") {
                ForEach(model.collections) { collection in
                    Label(collection.name, systemImage: collection.isBuiltIn ? "film.stack" : "folder")
                        .badge(collection.videos.count)
                        .tag(collection.id)
                        .contextMenu {
                            if !collection.isBuiltIn {
                                Button("Rename…") { beginRename(.collection(collection.id), current: collection.name) }
                                Button("Delete Collection…", role: .destructive) { deleting = .collection(collection) }
                            }
                        }
                        .dropDestination(for: URL.self) { urls, _ in
                            guard !collection.isBuiltIn else { return false }
                            importVideos(urls, into: collection)
                            return true
                        }
                }
            }
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 220)
        .safeAreaInset(edge: .bottom) {
            Button {
                let id = model.createCollection(named: String(localized: "New Collection"))
                selection = id
                beginRename(.collection(id), current: String(localized: "New Collection"))
            } label: {
                Label("New Collection", systemImage: "plus")
            }
            .buttonStyle(.borderless)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .onAppear { if selection == nil { selection = model.collections.first?.id } }
    }

    private func importVideos(_ urls: [URL], into collection: VideoCollection) {
        selection = collection.id
        model.importVideos(urls, into: collection.id)
    }

    // MARK: Rename and delete

    private enum RenameTarget {
        case collection(String)
        case video(String)
    }

    private enum DeleteTarget {
        case collection(VideoCollection)
        case video(Video)
    }

    private var renameTitle: LocalizedStringKey {
        if case .video = renaming { return "Rename Video" }
        return "Rename Collection"
    }

    private var deleteTitle: String {
        switch deleting {
        case .collection(let c): String(localized: "Delete the collection \"\(c.name)\" and its videos?")
        case .video(let v): String(localized: "Delete \"\(v.name)\"?")
        case nil: ""
        }
    }

    private func beginRename(_ target: RenameTarget, current: String) {
        renameText = current
        renaming = target
    }

    private func commitRename() {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let target = renaming else { return }
        switch target {
        case .collection(let id): model.renameCollection(id, to: name)
        case .video(let id): model.renameVideo(id, to: name)
        }
    }

    private func commitDelete() {
        switch deleting {
        case .collection(let c):
            model.deleteCollection(c.id)
            selection = model.collections.first?.id
        case .video(let v):
            model.deleteVideo(v.id)
        case nil:
            break
        }
    }
}
