// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VirtualScrollKit",
    platforms: [
        .iOS(.v13)
    ],
    products: [
        .library(
            name: "VirtualScrollKit",
            targets: ["VirtualScrollKit"]
        )
    ],
    targets: [
        .target(
            name: "VirtualScrollKit",
            path: "Sources/VirtualScrollKit"
        )
    ],
    swiftLanguageVersions: [
        .v5
    ]
)
