// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Yappy",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Yappy", targets: ["Yappy"])
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "0.9.0")
    ],
    targets: [
        .executableTarget(
            name: "Yappy",
            dependencies: [
                .product(name: "WhisperKit", package: "WhisperKit")
            ],
            path: "Sources/Yappy"
        )
    ]
)
