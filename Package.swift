// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AgeUI",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "AgeUI", targets: ["AgeUI"])
    ],
    targets: [
        .target(
            name: "CAgePTY",
            path: "Sources/CAgePTY",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "AgeUI",
            dependencies: ["CAgePTY"],
            path: "Sources/AgeUI"
        )
    ]
)
