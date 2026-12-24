// swift-tools-version: 6.2
// Copyright 2026 Gavin Carothers
// SPDX-License-Identifier: Apache-2.0
import PackageDescription

let package = Package(
    name: "FaceLightCore",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "FaceLightCore", targets: ["FaceLightCore"]),
        .executable(name: "facelight-check", targets: ["facelight-check"]),
    ],
    dependencies: [
        .package(url: "https://github.com/NordicSemiconductor/IOS-nRF-Mesh-Library.git", from: "4.8.0"),
    ],
    targets: [
        .target(
            name: "FaceLightCore",
            dependencies: [.product(name: "NordicMesh", package: "IOS-nRF-Mesh-Library")]
        ),
        .executableTarget(
            name: "facelight-check",
            dependencies: ["FaceLightCore"],
            exclude: ["Info.plist"],
            linkerSettings: [
                // CoreBluetooth aborts a process that has no Bluetooth usage description, so embed one.
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                              "-Xlinker", Context.packageDirectory + "/Sources/facelight-check/Info.plist"]),
            ]
        ),
        .testTarget(
            name: "FaceLightCoreTests",
            dependencies: ["FaceLightCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
