// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CodexWave",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "CodexWave", targets: ["CodexWave"]),
        .executable(name: "codexwave-hook", targets: ["CodexWaveHook"])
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
            dependencies: ["CodexWaveBridge", "CodexWaveCore"]
        ),
        .executableTarget(
            name: "CodexWaveHook",
            dependencies: ["CodexWaveCore"]
        ),
        .testTarget(
            name: "CodexWaveCoreTests",
            dependencies: ["CodexWaveCore"]
        )
    ]
)
