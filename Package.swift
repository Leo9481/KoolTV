// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "KoolTVCore",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "KoolTVCore", path: "Sources",
                exclude: ["KoolTV.swift", "PlayerScreen.swift", "SettingsScreen.swift", "Theme.swift", "PreviewPlayer.swift", "iOS"]),
        .testTarget(name: "CoreTests", dependencies: ["KoolTVCore"], path: "Tests", exclude: ["FixtureServer"])
    ]
)
