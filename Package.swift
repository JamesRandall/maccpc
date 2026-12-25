// swift-tools-version: 6.2
import PackageDescription

// The core is Rust: scripts/build-core.sh makes build/lib/libcpc.a first
// (scripts/build-app.sh does everything).
let package = Package(
    name: "MacCPC",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "maccpc-mcp", targets: ["maccpc-mcp"]),
        .executable(name: "MacCPC", targets: ["MacCPC"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        .systemLibrary(name: "CCPC", path: "ffi/include"),
        .target(name: "CPCKit", dependencies: ["CCPC"], path: "Apps/CPCKit",
                linkerSettings: [.unsafeFlags(["-L\(Context.packageDirectory)/build/lib"])]),
        .target(name: "CPCAgent", dependencies: ["CPCKit"], path: "Tools/CPCAgent"),
        .executableTarget(name: "maccpc-mcp", dependencies: ["CPCAgent"], path: "Tools/maccpc-mcp"),
        .executableTarget(
            name: "MacCPC",
            dependencies: ["CPCKit", "CPCAgent", .product(name: "Sparkle", package: "Sparkle")],
            path: "Apps/MacCPC",
            exclude: ["Info.plist", "Resources"],
            // Sparkle.framework is embedded in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "CPCAgentTests", dependencies: ["CPCAgent"], path: "Tests/CPCAgentTests"),
    ],
    swiftLanguageModes: [.v5]
)
