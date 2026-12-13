// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LuLuBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LuLuBar", targets: ["LuLuBar"])
    ],
    targets: [
        .executableTarget(
            name: "LuLuBar",
            path: "Sources/LuLuBar",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Combine")
            ]
        )
    ]
)
