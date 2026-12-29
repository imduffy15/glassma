// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GlassesKit",
    platforms: [.iOS("17.2")],
    products: [
        .library(name: "GlassesKit", targets: ["GlassesKit"]),
        // Links Meta's MockDeviceKit, and with it the camera and speech APIs. Keep out of shipping apps.
        .library(name: "GlassesKitMock", targets: ["GlassesKitMock"]),
    ],
    dependencies: [
        .package(url: "https://github.com/meta/meta-wearables-dat-ios", exact: "1.2.0"),
    ],
    targets: [
        .target(name: "GlassesKit", dependencies: [
            .product(name: "MWDATCore", package: "meta-wearables-dat-ios"),
            .product(name: "MWDATInputs", package: "meta-wearables-dat-ios"),
            .product(name: "MWDATSpeech", package: "meta-wearables-dat-ios"),
        ]),
        .target(name: "GlassesKitMock", dependencies: [
            "GlassesKit",
            .product(name: "MWDATMockDevice", package: "meta-wearables-dat-ios"),
        ]),
    ]
)
