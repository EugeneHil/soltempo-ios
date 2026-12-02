// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WalletCore",
    platforms: [
        .iOS(.v17),
    ],
    products: [
        .library(name: "WalletCore", targets: ["WalletCore"]),
    ],
    targets: [
        .target(
            name: "WalletCore",
            resources: [
                .copy("Resources/bip39-english.txt"),
            ]
        ),
    ]
)
