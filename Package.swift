// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VWallpaper",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "VWallpaper",
            path: "Sources/VWallpaper",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
