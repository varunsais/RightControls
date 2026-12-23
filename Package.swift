// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RightControls",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "RightControls", targets: ["RightControls"])
    ],
    targets: [
        .executableTarget(
            name: "RightControls",
            path: "Sources/RightControls",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)
