// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Redshot",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Redshot",
            path: "Sources/Redshot",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
