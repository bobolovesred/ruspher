// swift-tools-version: 5.9
import Foundation
import PackageDescription

let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path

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
        .target(
            name: "CTinyASR",
            path: "Vendor/TinyASR",
            sources: ["src/bridge.c"],
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("tinyasr"),
                .linkedLibrary("z"),
                .unsafeFlags(["-L\(packageDir)/Vendor/TinyASR/lib"])
            ]
        ),
        .executableTarget(
            name: "Ruspher",
            dependencies: [
                .product(name: "TranscribeCpp", package: "transcribe-cpp-swift"),
                "CTinyASR"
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
