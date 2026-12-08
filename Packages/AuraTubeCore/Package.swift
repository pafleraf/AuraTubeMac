// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AuraTubeCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "AuraTubeCore",
            targets: ["AuraTubeCore"]
        )
    ],
    targets: [
        .target(
            name: "AuraTubeCore"
        ),
        .testTarget(
            name: "AuraTubeCoreTests",
            dependencies: ["AuraTubeCore"]
        )
    ]
)
