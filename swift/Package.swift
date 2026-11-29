// swift-tools-version: 6.0
// PicDB Swift port. See docs/swift_migration_assessment.md.

import PackageDescription

let package = Package(
    name: "PicDB",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PicDBCore", targets: ["PicDBCore"]),
        .executable(name: "picdb-spike", targets: ["picdb-spike"]),
        .executable(name: "PicDBListBench", targets: ["PicDBListBench"]),
    ],
    dependencies: [
        .package(url: "https://github.com/vapor/postgres-nio.git", from: "1.24.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.6.0"),
        .package(url: "https://github.com/jpsim/Yams.git", "5.1.0"..<"7.0.0"),
    ],
    targets: [
        // Models, configuration and database access shared by all front ends.
        .target(
            name: "PicDBCore",
            dependencies: [
                .product(name: "PostgresNIO", package: "postgres-nio"),
                .product(name: "Logging", package: "swift-log"),
                .product(name: "Yams", package: "Yams"),
            ],
            // Copy of picdb/resources/config_app.yaml, the last-resort default.
            resources: [.copy("Resources/config_app.yaml")]
        ),
        // Command-line probes for the go/no-go spike (DB access, PSD previews).
        .executableTarget(
            name: "picdb-spike",
            dependencies: ["PicDBCore"]
        ),
        // Minimal SwiftUI window to judge picture-list performance.
        .executableTarget(
            name: "PicDBListBench",
            dependencies: ["PicDBCore"]
        ),
        .testTarget(
            name: "PicDBCoreTests",
            dependencies: ["PicDBCore"]
        ),
    ]
)
