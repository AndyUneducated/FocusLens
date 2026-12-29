// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FocusLensKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "FocusLensKit", targets: ["FocusLensKit"])
    ],
    targets: [
        // LibRaw 0.22.0, vendored unmodified, behind a small C wrapper (see Sources/CLibRaw).
        .target(
            name: "CLibRaw",
            exclude: [
                "LibRaw/src/postprocessing/postprocessing_ph.cpp",
                "LibRaw/src/preprocessing/preprocessing_ph.cpp",
                "LibRaw/src/write/write_ph.cpp",
                "LibRaw/LICENSE.LGPL", "LibRaw/LICENSE.CDDL", "LibRaw/COPYRIGHT", "LibRaw/VENDORED.md",
            ],
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("LibRaw"),
                .define("USE_ZLIB"),
                .unsafeFlags(["-w"]),
            ],
            linkerSettings: [.linkedLibrary("z")]
        ),
        .target(
            name: "FocusLensKit",
            dependencies: ["CLibRaw"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "FocusLensKitTests",
            dependencies: ["FocusLensKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ],
    cxxLanguageStandard: .cxx17
)
