// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CoFinder",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "CoFinderCore"),
        .executableTarget(name: "CoFinder", dependencies: ["CoFinderCore"]),
        .testTarget(name: "CoFinderCoreTests", dependencies: ["CoFinderCore"])
    ]
)
