// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "Sideload",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Sideload", targets: ["Sideload"])
    ],
    targets: [
        .executableTarget(
            name: "Sideload",
            path: "Sources",
            swiftSettings: [
                .unsafeFlags(["-swift-version", "5"])
            ]
        )
    ]
)
