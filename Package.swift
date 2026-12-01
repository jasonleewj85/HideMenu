// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HideMenu",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "CShim", path: "Sources/CShim"),
        .executableTarget(name: "HideMenu", dependencies: ["CShim"], path: "Sources/HideMenu")
    ]
)
