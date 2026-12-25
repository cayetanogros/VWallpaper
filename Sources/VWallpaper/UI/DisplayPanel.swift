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
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .overlay { Image(systemName: "photo.on.rectangle").font(.title).foregroundStyle(.secondary) }
                }
            }
            .frame(width: 240)
            .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
            if let id = model.nowShowing[display], let video = model.video(id) {
                HStack(spacing: 8) {
                    Text(video.name).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    if model.wallpaper(for: display)?.source.rotates == true {
                        Button("Next Wallpaper", systemImage: "forward.end.fill") { model.onNext?(display) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help(Text("Next Wallpaper"))
                    }
                }
                .frame(maxWidth: 240)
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

            HStack(alignment: .firstTextBaseline) {
                Text(title(for: wallpaper)).font(.title3.weight(.semibold))
                Spacer()
                if let wallpaper {
                    Menu {
                        if model.screens.count > 1 {
                            Button("Use on All Displays") { model.useOnAllDisplays(wallpaper) }
                        }
                        Button("Remove Video Wallpaper") { model.removeWallpaper(from: display) }
                    } label: {
                        Label("More Options", systemImage: "ellipsis").labelStyle(.iconOnly)
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(Text("More Options"))
                }
            }

            pauseStatus

            Toggle("Show on all Spaces", isOn: Binding(
                get: { model.displays[display]?.allSpaces ?? true },
                set: { model.setAllSpaces($0, for: display) }))
            if model.displays[display]?.allSpaces == false {
                Text("Changes apply to the current Space only.").font(.callout).foregroundStyle(.secondary)
            }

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
                        .labelsHidden()
                        .help(Text("Fill color"))
                    }
                }

                if wallpaper.source.rotates {
                    HStack(spacing: 12) {
                        Text("Change every")
                        Slider(value: Binding(
                            get: { Double(wallpaper.minutes) },
                            set: { value in model.updateWallpaper(for: display) { $0.minutes = Int(value.rounded()) } }),
                            in: Double(Wallpaper.minuteRange.lowerBound)...Double(Wallpaper.minuteRange.upperBound)) {
                            Text("Change every")
                        }
                        .labelsHidden()
                        .accessibilityValue(Text("\(wallpaper.minutes) min"))
                        .frame(maxWidth: 320)
                        Text("\(wallpaper.minutes) min").monospacedDigit().frame(width: 56, alignment: .leading)
                    }
                    Toggle("Shuffle", isOn: Binding(
                        get: { wallpaper.shuffle },
                        set: { on in model.updateWallpaper(for: display) { $0.shuffle = on } }))
                }
            } else {
                Text("Click a video below to use it as your wallpaper.").foregroundStyle(.secondary)
            }

            lockStatus.font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var pauseStatus: some View {
        switch model.pauseReason {
        case .user:
            HStack {
                Label("Paused", systemImage: "pause.circle.fill")
                Button("Resume") { model.pausedByUser = false }
            }
        case .battery: Label("Paused while on battery", systemImage: "battery.50percent").foregroundStyle(.secondary)
        case .lowPower: Label("Paused in Low Power Mode", systemImage: "leaf").foregroundStyle(.secondary)
        case nil: EmptyView()
        }
    }

    private func title(for wallpaper: Wallpaper?) -> String {
        switch wallpaper?.source {
        case .video(let id): model.video(id)?.name ?? String(localized: "Missing video")
        case .videos(let ids): String(localized: "Rotating \(ids.count) videos")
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
