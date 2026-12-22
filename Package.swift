// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CliCla",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "CliClaCore", targets: ["CliClaCore"]),
        .executable(name: "clicla", targets: ["clicla"]),
        .executable(name: "CliClaApp", targets: ["CliClaApp"])
    ],
    targets: [
        .target(
            name: "CliClaCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "clicla",
            dependencies: ["CliClaCore"]
        ),
        .executableTarget(
            name: "CliClaApp",
            dependencies: ["CliClaCore"]
        ),
        .testTarget(
            name: "CliClaAppTests",
            dependencies: ["CliClaApp", "CliClaCore"]
        ),
        .testTarget(
            name: "CliClaCoreTests",
            dependencies: ["CliClaCore"]
        )
    ]
)
