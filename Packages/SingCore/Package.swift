// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SingCore",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [.library(name: "SingCore", targets: ["SingCore"])],
    targets: [
        .target(name: "SingCore"),
        .testTarget(name: "SingCoreTests", dependencies: ["SingCore"]),
    ]
)
