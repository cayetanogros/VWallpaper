import Foundation
import IOKit.ps

/// Switches of the Settings window, stored in UserDefaults.
enum Preferences {
    static let pauseOnBattery = "pauseOnBattery"
    static let pauseInLowPower = "pauseInLowPowerMode"
    static let menuBarIcon = "menuBarIcon"

    static func registerDefaults() {
        // Pausing to save energy is opt-in: by default only a covered desktop pauses.
        UserDefaults.standard.register(defaults: [pauseOnBattery: false, pauseInLowPower: false, menuBarIcon: true])
    }

    static func isOn(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
}

enum Power {
    static var isOnBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return source as String == kIOPSBatteryPowerValue
    }

    /// Calls `action` on the main thread whenever the power source or its charge changes, for the life of the app.
    @MainActor static func observe(_ action: @escaping @MainActor () -> Void) {
        onChange = action
        guard let source = IOPSNotificationCreateRunLoopSource({ _ in
            MainActor.assumeIsolated { Power.onChange?() }
        }, nil)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    @MainActor private static var onChange: (@MainActor () -> Void)?
}
