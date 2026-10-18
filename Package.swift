// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FormatCapsule",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "CapsuleCore", targets: ["CapsuleCore"]),
        .executable(name: "FormatCapsule", targets: ["CapsuleApp"])
    ],
    targets: [
        .target(name: "CapsuleCore"),
        .executableTarget(name: "CapsuleApp", dependencies: ["CapsuleCore"]),
        .testTarget(name: "CapsuleCoreTests", dependencies: ["CapsuleCore"]),
        .testTarget(name: "CapsuleAppTests", dependencies: ["CapsuleApp", "CapsuleCore"])
    ],
    swiftLanguageModes: [.v5]
)
