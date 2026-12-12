// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "itsypad",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "Packages/Bonsplit"),
    ],
    targets: [
        .target(
            name: "ItsypadCore",
            dependencies: [
                .product(name: "Bonsplit", package: "Bonsplit"),
            ],
            path: "Sources",
            exclude: ["Info.plist", "Info-Direct.plist", "itsypad.entitlements", "itsypad-direct.entitlements"],
            resources: [.process("Resources")],
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker", "Sources/Info.plist"])
            ]
        ),
        .executableTarget(
            name: "Itsypad",
            dependencies: ["ItsypadCore"],
            path: "Executable"
        ),
        .testTarget(
            name: "ItsypadTests",
            dependencies: ["ItsypadCore"],
            path: "Tests"
        ),
    ]
)
