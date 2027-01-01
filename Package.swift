// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ZeroKit",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(name: "ZeroKitCore", targets: ["ZeroKitCore"]),
        .library(name: "ZeroKitMac", targets: ["ZeroKitMac"]),
        .library(name: "ZeroKitIOS", targets: ["ZeroKitIOS"]),
        .library(name: "ZeroKitUI", targets: ["ZeroKitUI"]),
        .library(name: "ZeroKitAutomation", targets: ["ZeroKitAutomation"]),
        .library(name: "ZeroKitTestKit", targets: ["ZeroKitTestKit"]),
        // Internal showcase/benchmark support library (required by Benchmarks/MarkdownBench; not public framework API).
        .library(name: "ZeroKitShowcaseKit", targets: ["ZeroKitShowcaseKit"]),
        .executable(name: "ZeroKitShowcase", targets: ["ZeroKitShowcase"]),
        .executable(name: "zerokit", targets: ["ZeroKitCLI"])
    ],
    targets: [
        .target(
            name: "ZeroKitCore",
            path: "Sources/ZeroKitCore",
            resources: [
                .copy("PrivacyInfo.xcprivacy")
            ],
            linkerSettings: [
                .linkedFramework("Metal"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("CoreText"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("IOSurface")
            ]
        ),
        .target(
            name: "ZeroKitMac",
            dependencies: ["ZeroKitCore"],
            path: "Sources/ZeroKitMac",
            linkerSettings: [
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedFramework("Metal"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("SwiftUI", .when(platforms: [.macOS]))
            ]
        ),
        .target(
            name: "ZeroKitIOS",
            dependencies: ["ZeroKitCore"],
            path: "Sources/ZeroKitIOS",
            linkerSettings: [
                .linkedFramework("UIKit", .when(platforms: [.iOS])),
                .linkedFramework("Metal"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("SwiftUI", .when(platforms: [.iOS]))
            ]
        ),
        .target(
            name: "ZeroKitUI",
            dependencies: ["ZeroKitCore"],
            path: "Sources/ZeroKitUI",
            exclude: ["README.md"]
        ),
        // Internal copy-and-own Blocks target (scaffolded via `zerokit add` / `zerokit init`;
        // compiled here for Showcase, iOS Showcase, and unit tests, NOT exported as a library product).
        .target(
            name: "ZeroKitBlocks",
            dependencies: ["ZeroKitCore", "ZeroKitUI"],
            path: "Sources/ZeroKitBlocks"
        ),
        .target(
            name: "ZeroKitAutomation",
            dependencies: [
                "ZeroKitCore",
                "ZeroKitUI",
                .target(name: "ZeroKitMac", condition: .when(platforms: [.macOS]))
            ],
            path: "Sources/ZeroKitAutomation",
            linkerSettings: [
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedFramework("ImageIO"),
                .linkedFramework("Metal")
            ]
        ),
        .target(
            name: "ZeroKitLintCore",
            path: "Sources/ZeroKitLintCore"
        ),
        .target(
            name: "ZeroKitTestKit",
            dependencies: [
                "ZeroKitCore",
                "ZeroKitUI",
                "ZeroKitAutomation",
                .target(name: "ZeroKitMac", condition: .when(platforms: [.macOS]))
            ],
            path: "Sources/ZeroKitTestKit"
        ),
        .target(
            name: "ZeroKitShowcaseKit",
            dependencies: ["ZeroKitCore", "ZeroKitMac", "ZeroKitUI", "ZeroKitBlocks", "ZeroKitAutomation"],
            path: "Sources/ZeroKitShowcase",
            exclude: [
                "Resources/AppIcon.icns"
            ],
            resources: [
                .copy("Resources/Photos"),
                .copy("Resources/EraIcons")
            ],
            linkerSettings: [
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedFramework("IOKit", .when(platforms: [.macOS])),
                .linkedFramework("SwiftUI", .when(platforms: [.macOS])),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CoreMedia")
            ]
        ),
        .executableTarget(
            name: "ZeroKitShowcase",
            dependencies: ["ZeroKitCore", "ZeroKitMac", "ZeroKitUI", "ZeroKitBlocks", "ZeroKitAutomation", "ZeroKitShowcaseKit"],
            path: "Sources/ZeroKitShowcaseApp",
            linkerSettings: [
                .linkedFramework("AppKit", .when(platforms: [.macOS])),
                .linkedFramework("IOKit", .when(platforms: [.macOS])),
                .linkedFramework("SwiftUI", .when(platforms: [.macOS])),
                .linkedFramework("Metal"),
                .linkedFramework("QuartzCore")
            ]
        ),
        .executableTarget(
            name: "ZeroKitCLI",
            dependencies: ["ZeroKitCore", "ZeroKitLintCore"],
            path: "Sources/ZeroKitCLI",
            linkerSettings: [
                .linkedFramework("Metal")
            ]
        ),
        .testTarget(
            name: "ZeroKitTests",
            dependencies: ["ZeroKitCore", "ZeroKitMac", "ZeroKitUI", "ZeroKitBlocks", "ZeroKitAutomation", "ZeroKitLintCore", "ZeroKitTestKit", "ZeroKitShowcaseKit"],
            path: "Tests/ZeroKitTests"
        ),
        .testTarget(
            name: "ZeroKitIOSTests",
            dependencies: ["ZeroKitCore", "ZeroKitIOS"],
            path: "Tests/ZeroKitIOSTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
