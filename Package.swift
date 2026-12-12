// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "SnapX",
    platforms: [
        .macOS(.v26),
    ],
    products: [
        .executable(
            name: "SnapX",
            targets: ["SnapX"]
        ),
    ],
    targets: [
        .target(name: "SnapXCore"),
        .testTarget(name: "SnapXCoreTests", dependencies: ["SnapXCore"]),
        .executableTarget(
            name: "SnapX",
            dependencies: ["SnapXCore"],
            path: "Sources/SnapX"
        ),
        .testTarget(name: "SnapXTests", dependencies: ["SnapX"]),
    ]
)
