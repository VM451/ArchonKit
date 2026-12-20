// swift-tools-version: 6.4

import Foundation
import PackageDescription

let environment = ProcessInfo.processInfo.environment
let activeDeveloperDir = environment["DEVELOPER_DIR"]
    ?? environment["SDKROOT"]
    ?? (try? FileManager.default.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link"))
    ?? ""
let isLocalForStubs = environment["GITHUB_ACTIONS"] != "true"
    && activeDeveloperDir.contains("/CommandLineTools")
let localStubSettings: [SwiftSetting] = isLocalForStubs ? [.define("LOCAL_STUB", .when(platforms: [.macOS]))] : []
let swiftSettings: [SwiftSetting] = [.enableUpcomingFeature("StrictConcurrency")] + localStubSettings

let package = Package(
    name: "ArchonKit",
    platforms: [
        .iOS(.v27),
        .macOS(.v27),
        .visionOS(.v27)
    ],
    products: [
        .library(name: "ArchonCore", targets: ["ArchonCore"]),
        .library(name: "ArchonContext", targets: ["ArchonContext"]),
        .library(name: "ArchonMemory", targets: ["ArchonMemory"]),
        .library(name: "ArchonSearch", targets: ["ArchonSearch"])
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", "6.29.3" ..< "8.0.0")
    ],
    targets: [
        .target(
            name: "ArchonCore",
            path: "Sources/ArchonCore",
            swiftSettings: swiftSettings
        ),
        .target(
            name: "ArchonContext",
            dependencies: ["ArchonCore"],
            path: "Sources/ArchonContext",
            swiftSettings: swiftSettings
        ),
        .target(
            name: "ArchonMemory",
            dependencies: ["ArchonCore", "ArchonContext", .product(name: "GRDB", package: "GRDB.swift")],
            path: "Sources/ArchonMemory",
            exclude: ["Documentation.docc"],
            swiftSettings: swiftSettings
        ),
        .target(
            name: "ArchonSearch",
            dependencies: ["ArchonCore", .product(name: "GRDB", package: "GRDB.swift")],
            path: "Sources/ArchonSearch",
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "ArchonCoreTests",
            dependencies: ["ArchonCore"],
            path: "Tests/ArchonCoreTests",
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "ArchonContextTests",
            dependencies: ["ArchonContext"],
            path: "Tests/ArchonContextTests",
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "ArchonMemoryTests",
            dependencies: ["ArchonMemory", "ArchonContext"],
            path: "Tests/ArchonMemoryTests",
            resources: [.process("Fixtures")],
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "ArchonSearchTests",
            dependencies: ["ArchonSearch"],
            path: "Tests/ArchonSearchTests",
            resources: [.process("Fixtures")],
            swiftSettings: swiftSettings
        )
    ],
    swiftLanguageModes: [.v6]
)
