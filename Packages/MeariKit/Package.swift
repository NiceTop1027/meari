// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeariKit",
    defaultLocalization: "ko",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "MeariKit", targets: ["MeariKit"]),
    ],
    targets: [
        .target(name: "MeariKit"),
        .testTarget(name: "MeariKitTests", dependencies: ["MeariKit"]),
    ]
)
