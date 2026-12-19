// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Ruspher",
    platforms: [
        .macOS(.v14)
    ],
    dependencies: [
        .package(
            url: "https://github.com/Beingpax/Transcribe-cpp-swift.git",
            revision: "b1cc5c80eb7409f29648baa72b9e785d06055810"
        )
    ],
    targets: [
        .executableTarget(
            name: "Ruspher",
            dependencies: [
                .product(name: "TranscribeCpp", package: "transcribe-cpp-swift")
            ],
            path: "Sources/Ruspher"
        ),
        .testTarget(
            name: "RuspherTests",
            dependencies: ["Ruspher"],
            path: "Tests/RuspherTests"
        )
    ]
)
