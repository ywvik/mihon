// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Mihon",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(name: "ArchiveKit"),
        .executableTarget(name: "Mihon", dependencies: ["ArchiveKit"]),
        .testTarget(name: "MihonTests", dependencies: ["Mihon"]),
    ]
)
