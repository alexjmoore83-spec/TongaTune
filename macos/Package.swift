// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "TongaTune",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "TongaTune", targets: ["TongaTune"])
    ],
    targets: [
        .executableTarget(
            name: "TongaTune",
            path: "Sources/Fanongo"
        )
    ]
)
