// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EkranAsistani",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.4"),
    ],
    targets: [
        .executableTarget(
            name: "EkranAsistani",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/EkranAsistani",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "EkranAsistaniTests",
            dependencies: ["EkranAsistani"],
            path: "Tests/EkranAsistaniTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
