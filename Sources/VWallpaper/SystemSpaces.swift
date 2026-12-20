import Foundation

struct SpaceInfo: Equatable {
    let id: String
    let isFullscreen: Bool
}

/// Reads the current Space of each display through private SkyLight calls.
/// Public APIs only report that the Space changed, not which one is active.
enum SystemSpaces {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopyManagedDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private static let functions: (MainConnection, CopyManagedDisplaySpaces)? = {
        let defaultHandle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let connection = dlsym(defaultHandle, "CGSMainConnectionID"),
              let copySpaces = dlsym(defaultHandle, "CGSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connection, to: MainConnection.self),
                unsafeBitCast(copySpaces, to: CopyManagedDisplaySpaces.self))
    }()

    /// Keyed by display UUID, or by "Main" when "Displays have separate Spaces" is off.
    static func current() -> [String: SpaceInfo] {
        guard let (connection, copySpaces) = functions,
              let displays = copySpaces(connection())?.takeRetainedValue() as? [[String: Any]] else { return [:] }
        var result: [String: SpaceInfo] = [:]
        for display in displays {
            guard let key = display["Display Identifier"] as? String,
                  let space = display["Current Space"] as? [String: Any] else { continue }
            let uuid = space["uuid"] as? String ?? ""
            // The first desktop of a display has an empty uuid; type 4 is a full-screen app.
            result[key] = SpaceInfo(id: uuid.isEmpty ? "default" : uuid, isFullscreen: space["type"] as? Int == 4)
        }
        return result
    }
}
