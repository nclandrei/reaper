// swift-tools-version:5.9
// Builds Reaper with the Command Line Tools alone; Scripts/build.sh packs it into build/Reaper.app.
// CI and releases still build Reaper.xcodeproj from project.yml with Xcode.
import PackageDescription

let package = Package(
    name: "Reaper",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", from: "2.0.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .executableTarget(
            name: "Reaper",
            dependencies: ["KeyboardShortcuts", "Sparkle"],
            path: "Reaper",
            exclude: ["Info.plist", "Reaper.entitlements", "Assets.xcassets"],
            swiftSettings: [.unsafeFlags(["-swift-version", "5"])],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
    ]
)
