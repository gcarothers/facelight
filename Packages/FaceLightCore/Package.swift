// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FaceLightCore",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "FaceLightCore", targets: ["FaceLightCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/NordicSemiconductor/IOS-nRF-Mesh-Library.git", from: "4.8.0"),
    ],
    targets: [
        .target(
            name: "FaceLightCore",
            dependencies: [.product(name: "NordicMesh", package: "IOS-nRF-Mesh-Library")]
        ),
        .testTarget(
            name: "FaceLightCoreTests",
            dependencies: ["FaceLightCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
