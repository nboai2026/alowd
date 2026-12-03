// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Alowd",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AlowdCore", targets: ["AlowdCore"]),
        .executable(name: "AlowdApp", targets: ["AlowdApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", from: "0.9.0"),
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.5", traits: [])
    ],
    targets: [
        .target(
            name: "AlowdCore",
            dependencies: [
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
                .product(name: "FluidAudio", package: "FluidAudio")
            ]
        ),
        .executableTarget(
            name: "AlowdApp",
            dependencies: ["AlowdCore"]
        ),
        .executableTarget(
            name: "AlowdBench",
            dependencies: [
                "AlowdCore",
                .product(name: "WhisperKit", package: "argmax-oss-swift")
            ]
        ),
        .testTarget(
            name: "AlowdCoreTests",
            dependencies: ["AlowdCore"]
        )
    ]
)
