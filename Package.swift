// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "BaarTaar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "BaarTaar",
            path: "Sources/BaarTaar",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
    ]
)
