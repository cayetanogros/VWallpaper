import SwiftUI

/// Settings of the selected display, like the top of System Settings > Wallpaper.
struct DisplayPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let display = model.activeDisplay {
            HStack(alignment: .top, spacing: 24) {
                preview(display: display)
                controls(display: display)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(20)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func preview(display: String) -> some View {
        VStack(spacing: 8) {
            Group {
                if let id = model.nowShowing[display], let video = model.video(id) {
                    Thumbnail(video: video, cornerRadius: 10)
                } else {
                    RoundedRectangle(cornerRadius: 10).fill(.quaternary)
                        .aspectRatio(16 / 10, contentMode: .fit)
                        .overlay { Image(systemName: "photo.on.rectangle").font(.title).foregroundStyle(.secondary) }
                }
            }
            .frame(width: 240)
            .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
            if let id = model.nowShowing[display], let video = model.video(id) {
                Text(video.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func controls(display: String) -> some View {
        let wallpaper = model.wallpaper(for: display)
        VStack(alignment: .leading, spacing: 14) {
            if model.screens.count > 1 {
                Picker("Display", selection: Binding(
                    get: { display },
                    set: { model.selectedDisplay = $0 })) {
                    ForEach(model.screens) { Text($0.name).tag($0.id) }
                }
                .fixedSize()
            }

            Text(title(for: wallpaper)).font(.title3.weight(.semibold))

            Toggle("Show on all Spaces", isOn: Binding(
                get: { model.displays[display]?.allSpaces ?? true },
                set: { model.setAllSpaces($0, for: display) }))

            if let wallpaper {
                HStack(spacing: 12) {
                    Picker("Fit", selection: Binding(
                        get: { wallpaper.fit },
                        set: { fit in model.updateWallpaper(for: display) { $0.fit = fit } })) {
                        ForEach(FitMode.allCases) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                    if wallpaper.fit.usesFillColor {
                        ColorPicker("Fill color", selection: Binding(
                            get: { Color(nsColor: wallpaper.color.nsColor) },
                            set: { color in model.updateWallpaper(for: display) { $0.color = RGBColor(NSColor(color)) } }),
                            supportsOpacity: false)
                    }
                }

                if case .collection = wallpaper.source {
                    HStack(spacing: 12) {
                        Text("Change every")
                        Slider(value: Binding(
                            get: { Double(wallpaper.minutes) },
                            set: { value in model.updateWallpaper(for: display) { $0.minutes = Int(value.rounded()) } }),
                            in: Double(Wallpaper.minuteRange.lowerBound)...Double(Wallpaper.minuteRange.upperBound))
                        .frame(maxWidth: 320)
                        Text("\(wallpaper.minutes) min").monospacedDigit().frame(width: 56, alignment: .leading)
                    }
                    Toggle("Shuffle", isOn: Binding(
                        get: { wallpaper.shuffle },
                        set: { on in model.updateWallpaper(for: display) { $0.shuffle = on } }))
                }
            } else {
                Text("Choose a video or a collection below.").foregroundStyle(.secondary)
            }

            lockStatus.font(.caption).foregroundStyle(.secondary)
        }
    }

    private func title(for wallpaper: Wallpaper?) -> String {
        switch wallpaper?.source {
        case .video(let id): model.video(id)?.name ?? String(localized: "Missing video")
        case .collection(let id): String(localized: "Rotating \(model.collection(id)?.name ?? "—")")
        case nil: String(localized: "No video wallpaper")
        }
    }

    @ViewBuilder
    private var lockStatus: some View {
        switch model.lockStatus {
        case .idle: EmptyView()
        case .syncing: Label("Updating lock screen…", systemImage: "lock.rotation")
        case .synced: Label("Lock screen shows the same video", systemImage: "lock.fill")
        case .unsupported: Label("This macOS version does not allow video on the lock screen", systemImage: "lock.slash")
        case .failed(let message): Label("Lock screen not updated: \(message)", systemImage: "exclamationmark.triangle")
        }
    }
}
