// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BadgeBeam",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "BadgeBeam", targets: ["BadgeBeam"])],
    targets: [
        .executableTarget(name: "BadgeBeam"),
        .testTarget(name: "BadgeBeamTests", dependencies: ["BadgeBeam"])
    ],
    swiftLanguageModes: [.v6]
)
