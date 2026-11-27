// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacPanel",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacPanel", targets: ["MacPanel"]),
        .executable(name: "FanHelper", targets: ["FanHelper"]),
    ],
    targets: [
        .target(
            name: "PanelProtocol",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "FanHelper",
            dependencies: ["PanelProtocol"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .executableTarget(
            name: "MacPanel",
            dependencies: ["PanelProtocol"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("IOKit")]
        ),
    ]
)
