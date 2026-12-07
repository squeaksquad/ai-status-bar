// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AIStatusBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "AIStatusBarCore", targets: ["AIStatusBarCore"]),
        .executable(name: "AIStatusBar", targets: ["AIStatusBar"]),
    ],
    targets: [
        .target(
            name: "AIStatusBarCore",
            path: "Sources/AIStatusBarCore"
        ),
        .executableTarget(
            name: "AIStatusBar",
            dependencies: ["AIStatusBarCore"],
            path: "Sources/AIStatusBar"
        ),
        .testTarget(
            name: "AIStatusBarCoreTests",
            dependencies: ["AIStatusBarCore"],
            path: "Tests/AIStatusBarCoreTests"
        ),
    ]
)
