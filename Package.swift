// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "TankBattle",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "TankBattleCore", targets: ["TankBattleCore"]),
        .executable(name: "TankBattleApp", targets: ["TankBattleApp"])
    ],
    dependencies: [
        .package(url: "https://github.com/Redbreva/BBCGameKit.git", from: "1.4.0"),
    ],
    targets: [
        .target(
            name: "TankBattleCore",
            path: "Sources/TankBattleCore"
        ),
        .executableTarget(
            name: "TankBattleApp",
            dependencies: [
                "TankBattleCore",
                .product(name: "BBCAppShell", package: "BBCGameKit"),
                .product(name: "BBCController", package: "BBCGameKit"),
                .product(name: "BBCFrame", package: "BBCGameKit"),
                .product(name: "BBCHighScores", package: "BBCGameKit"),
                .product(name: "BBCIconMask", package: "BBCGameKit"),
            ],
            path: "Sources/TankBattleApp",
            resources: [.copy("Resources")],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalPerformanceShaders"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("GameController"),
                .linkedFramework("CoreHaptics")
            ]
        ),
        .testTarget(
            name: "TankBattleCoreTests",
            dependencies: ["TankBattleCore"],
            path: "Tests/TankBattleCoreTests"
        )
    ]
)
