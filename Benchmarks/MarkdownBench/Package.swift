// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MarkdownBench",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "BenchGenFixtures", targets: ["BenchGenFixtures"]),
        .executable(name: "BenchZeroKit", targets: ["BenchZeroKit"]),
        .executable(name: "BenchAppKit", targets: ["BenchAppKit"]),
        .executable(name: "BenchSwiftUI", targets: ["BenchSwiftUI"])
    ],
    dependencies: [
        .package(name: "ZeroKit", path: "../..")
    ],
    targets: [
        .target(
            name: "BenchShared",
            path: "Sources/BenchShared"
        ),
        .executableTarget(
            name: "BenchGenFixtures",
            dependencies: ["BenchShared"],
            path: "Sources/BenchGenFixtures"
        ),
        .executableTarget(
            name: "BenchZeroKit",
            dependencies: [
                "BenchShared",
                .product(name: "ZeroKitCore", package: "ZeroKit"),
                .product(name: "ZeroKitMac", package: "ZeroKit"),
                .product(name: "ZeroKitRecipes", package: "ZeroKit"),
                .product(name: "ZeroKitShowcaseKit", package: "ZeroKit")
            ],
            path: "Sources/BenchZeroKit"
        ),
        .executableTarget(
            name: "BenchAppKit",
            dependencies: ["BenchShared"],
            path: "Sources/BenchAppKit"
        ),
        .executableTarget(
            name: "BenchSwiftUI",
            dependencies: ["BenchShared"],
            path: "Sources/BenchSwiftUI"
        )
    ]
)
