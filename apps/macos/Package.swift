// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Vaulta",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(name: "vault_ffiFFI", path: "Sources/vault_ffiFFI"),
        .target(
            name: "VaultBridge", dependencies: ["vault_ffiFFI"],
            linkerSettings: [
                .unsafeFlags(["-L", "../../target/debug", "-lvault_ffi"], .when(configuration: .debug)),
                .unsafeFlags(["-L", "../../target/release", "-lvault_ffi"], .when(configuration: .release)),
            ]),
        .executableTarget(name: "Vaulta", dependencies: ["VaultBridge"]),
        .testTarget(name: "VaultaTests", dependencies: ["Vaulta"]),
    ]
)
