// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "swift-png",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
        .tvOS(.v16),
        .watchOS(.v9),
    ],
    products: [
        .library(name: "PNG", targets: ["PNG"]),
        .executable(name: "png-fuzz", targets: ["png-fuzz"]),
    ],
    dependencies: [
        // The zlib stream implementation (ROADMAP: one dependency, pinned).
        .package(url: "https://github.com/BITS-Freeware/swift-deflate", exact: "0.2.1"),
    ],
    targets: [
        .target(
            name: "PNG",
            dependencies: [
                .product(name: "Deflate", package: "swift-deflate"),
            ]
        ),
        .executableTarget(
            name: "png-fuzz",
            dependencies: ["PNG"],
            path: "Sources/png-fuzz"
        ),
        .testTarget(
            name: "PNGTests",
            dependencies: ["PNG"],
            path: "Tests/PNGTests"
        ),
        .testTarget(
            name: "Conformance",
            dependencies: ["PNG"],
            path: "Tests/Conformance",
            resources: [
                .copy("PngSuite"),
                .copy("expected.json"),
                .copy("expected-failures.txt"),
                .copy("SOURCE.md"),
            ]
        ),
    ]
)