// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Poptrans",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "PoptransCore", targets: ["PoptransCore"]),
        .executable(name: "Poptrans", targets: ["Poptrans"]),
    ],
    targets: [
        .target(
            name: "PoptransCore",
            path: "Sources/PoptransCore"
        ),
        .executableTarget(
            name: "Poptrans",
            dependencies: ["PoptransCore"],
            path: "Sources/Poptrans"
        ),
        .testTarget(
            name: "PoptransCoreTests",
            dependencies: ["PoptransCore"],
            path: "Tests/PoptransCoreTests"
        ),
    ]
)
