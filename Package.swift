// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "MacPortfolioDashboard",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MacPortfolioDashboard", targets: ["MacPortfolioDashboard"]),
        .executable(name: "MacUpdateInstaller", targets: ["MacUpdateInstaller"])
    ],
    targets: [
        .target(name: "UpdateCore"),
        .executableTarget(name: "MacUpdateInstaller", dependencies: ["UpdateCore"]),
        .executableTarget(
            name: "MacPortfolioDashboard",
            dependencies: ["UpdateCore"],
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "MacPortfolioDashboardTests",
            dependencies: ["MacPortfolioDashboard", "UpdateCore"]
        )
    ]
)
