// swift-tools-version: 5.10
import Foundation
import PackageDescription

let vaultLibrary: [LinkerSetting]
if let archive = ProcessInfo.processInfo.environment["VAULTA_RUST_ARCHIVE"] {
    vaultLibrary = [.unsafeFlags(["-Xlinker", archive])]
} else {
    vaultLibrary = [
        .unsafeFlags(["-L", "../../target/debug", "-lvault_ffi"], .when(configuration: .debug)),
        .unsafeFlags(["-L", "../../target/release", "-lvault_ffi"], .when(configuration: .release)),
    ]
}

let package = Package(
    name: "Vaulta",
    platforms: [.macOS(.v14)],
    targets: [
        .systemLibrary(name: "vault_ffiFFI", path: "Sources/vault_ffiFFI"),
        .target(
            name: "VaultBridge", dependencies: ["vault_ffiFFI"],
            linkerSettings: vaultLibrary),
        .executableTarget(name: "Vaulta", dependencies: ["VaultBridge"]),
        .testTarget(name: "VaultaTests", dependencies: ["Vaulta"]),
    ]
)
