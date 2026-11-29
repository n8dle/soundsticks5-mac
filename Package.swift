// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SoundSticks",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SoundSticks",
            path: "Sources/SoundSticks"
        )
    ]
)
