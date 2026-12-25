// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Lamha", platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "Lamha", path: "Sources/Lamha")])
