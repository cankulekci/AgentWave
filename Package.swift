// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CodexWave",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "CodexWave", targets: ["CodexWave"]),
        .executable(name: "codexwave-hook", targets: ["CodexWaveHook"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.9.6")
    ],
    targets: [
        .target(
            name: "CodexWaveBridge",
            dependencies: [],
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("include")
            ]
        ),
        .target(
            name: "CodexWaveCore",
            dependencies: []
        ),
        .executableTarget(
            name: "CodexWave",
            dependencies: ["CodexWaveBridge", "CodexWaveCore", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .executableTarget(
            name: "CodexWaveHook",
            dependencies: ["CodexWaveCore"]
        ),
        .testTarget(
            name: "CodexWaveCoreTests",
            dependencies: ["CodexWaveCore"]
        ),
        .testTarget(
            name: "CodexWaveAppTests",
            dependencies: ["CodexWave"]
        )
    ]
)
