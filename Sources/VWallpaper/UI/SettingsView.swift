import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Preferences.menuBarIcon) private var menuBarIcon = true
    @AppStorage(Preferences.pauseOnBattery) private var pauseOnBattery = false
    @AppStorage(Preferences.pauseInLowPower) private var pauseInLowPower = false
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: setOpensAtLogin))
                Toggle("Show in the menu bar", isOn: $menuBarIcon)
            }
            Section {
                Toggle("Pause on battery", isOn: $pauseOnBattery)
                Toggle("Pause in Low Power Mode", isOn: $pauseInLowPower)
            } header: {
                Text("Energy")
            } footer: {
                Text("The wallpaper always pauses when windows cover the desktop or the display sleeps.")
                    .foregroundStyle(.secondary)
            }
            Section("Storage") {
                LabeledContent("Downloads you are not using") {
                    HStack {
                        Text(Int64(model.unusedDownloadBytes), format: .byteCount(style: .file)).foregroundStyle(.secondary)
                        Button("Remove") { model.removeUnusedDownloads() }.disabled(model.unusedDownloadBytes == 0)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func setOpensAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            model.errorMessage = error.localizedDescription
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}
