// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ComptaFactures",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "ComptaFactures",
            path: "Sources/ComptaFactures"
        )
    ]
)
