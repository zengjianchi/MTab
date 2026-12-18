// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MTab",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MTabCore", targets: ["MTabCore"]),
        .executable(name: "MTab", targets: ["MTab"])
    ],
    targets: [
        .target(
            name: "MTabCore",
            dependencies: [],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .executableTarget(
            name: "MTab",
            dependencies: ["MTabCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .testTarget(
            name: "MTabCoreTests",
            dependencies: ["MTabCore"]
        )
    ]
)
