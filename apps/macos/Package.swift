// swift-tools-version: 5.10
import PackageDescription
import Foundation

let pkgDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let repoRoot = pkgDir.deletingLastPathComponent().deletingLastPathComponent()
let rustReleaseLibDir = repoRoot.appendingPathComponent("target/release").path

let package = Package(
    name: "RunidbgInspector",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "RunidbgInspector", targets: ["RunidbgInspector"])
    ],
    targets: [
        .target(
            name: "CRunidbgFFI",
            path: "Sources/CRunidbgFFI",
            publicHeadersPath: "include",
            linkerSettings: [
                .unsafeFlags(["-L\(rustReleaseLibDir)"]),
                .linkedLibrary("runidbg_ffi"),
                .linkedLibrary("c++")
            ]
        ),
        .executableTarget(
            name: "RunidbgInspector",
            dependencies: ["CRunidbgFFI"],
            path: "Sources/RunidbgInspector",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        )
    ]
)
