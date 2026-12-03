// swift-tools-version: 6.2
import PackageDescription

// Keep the optional SDK and newer manifest requirements outside the app.
let package = Package(
    name: "AlowdEngineComparison",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(name: "Alowd", path: "../.."),
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.5", traits: [])
    ],
    targets: [
        .executableTarget(name: "AlowdCompare", dependencies: [
            .product(name: "AlowdCore", package: "Alowd"),
            .product(name: "FluidAudio", package: "FluidAudio")
        ])
    ]
)
