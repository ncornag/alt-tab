// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AltTab",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SwitcherCore"),
        .executableTarget(name: "AltTab", dependencies: ["SwitcherCore"]),
    ],
    swiftLanguageModes: [.v5]
)
