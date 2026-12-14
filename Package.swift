// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "spaces-renamer",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "spaces-renamer", type: .dynamic, targets: ["spaces-renamer"])
    ],
    targets: [
        .target(
            name: "spaces-renamer",
            path: "spaces-renamer",
            exclude: ["tests"],
            publicHeadersPath: ".",
            cSettings: [
                .unsafeFlags(["-fno-objc-arc", "-fno-objc-weak"])
            ],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("CoreText")
            ]
        )
    ]
)