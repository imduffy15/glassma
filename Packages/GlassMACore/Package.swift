// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "GlassMACore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "GlassMACore",
            targets: ["GlassMACore"]
        ),
    ],
    targets: [
        .target(
            name: "GlassMACore"
        ),
        .testTarget(
            name: "GlassMACoreTests",
            dependencies: ["GlassMACore"]
        ),
    ]
)
