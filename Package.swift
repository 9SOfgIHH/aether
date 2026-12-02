// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Aether",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Automatische Updates (MIT-Lizenz, https://sparkle-project.org)
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .executableTarget(
            name: "Aether",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/Aether",
            linkerSettings: [
                // Sparkle.framework liegt im fertigen App-Bundle unter Contents/Frameworks.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        )
    ]
)
