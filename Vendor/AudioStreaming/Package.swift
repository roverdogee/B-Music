// swift-tools-version:5.9

import PackageDescription

let package = Package(
    name: "AudioStreaming",
    platforms: [
        .iOS(.v12),
        .macOS(.v13),
        .tvOS(.v16)
    ],
    products: [
        .library(
            name: "AudioStreaming",
            targets: ["AudioStreaming"]
        ),
    ],
    targets: [
        .target(
            name: "AudioStreaming",
            path: "AudioStreaming",
            exclude: ["Info.plist", "AudioStreaming.h"]
        )
    ]
)
