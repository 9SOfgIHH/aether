// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Aether",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Aether",
            path: "Sources/Aether"
        )
    ]
)
