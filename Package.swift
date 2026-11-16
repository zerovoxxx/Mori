// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Mori",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Mori", targets: ["MoriApp"]),
        .executable(name: "mori-diagnostics", targets: ["MoriDiagnostics"]),
        // Development-only compatibility products; they are not shipped in Mori.app.
        .executable(name: "AccountGuardian", targets: ["MoriApp"]),
        .executable(name: "guardian-diagnostics", targets: ["MoriDiagnostics"])
    ],
    targets: [
        .target(name: "MoriCore"),
        .executableTarget(name: "MoriApp", dependencies: ["MoriCore"]),
        .executableTarget(name: "MoriDiagnostics", dependencies: ["MoriCore"]),
        .testTarget(name: "MoriCoreTests", dependencies: ["MoriCore"]),
        .testTarget(name: "MoriAppTests", dependencies: ["MoriApp", "MoriCore"])
    ]
)
