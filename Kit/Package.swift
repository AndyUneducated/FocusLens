// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FocusLensKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "FocusLensKit", targets: ["FocusLensKit"])
    ],
    targets: [
        .target(
            name: "FocusLensKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "FocusLensKitTests",
            dependencies: ["FocusLensKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
