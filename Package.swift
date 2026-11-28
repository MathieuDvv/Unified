// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Unified",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Unified",
            path: "Sources/Unified",
            swiftSettings: [
                .unsafeFlags(["-Osize"], .when(configuration: .release)),
            ],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-dead_strip"], .when(configuration: .release)),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
