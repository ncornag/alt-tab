// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "FastSwitcher",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SwitcherCore"),
        .executableTarget(name: "FastSwitcher", dependencies: ["SwitcherCore"]),
    ],
    swiftLanguageModes: [.v5]
)
