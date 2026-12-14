// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SnipBoard",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SnipBoard",
            path: "Sources/Snipper",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedFramework("Carbon"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AVKit"),
                .linkedFramework("UniformTypeIdentifiers"),
                // Image Playground exists from macOS 15.1; weak-linked so the app still starts on macOS 14.
                .unsafeFlags(["-Xlinker", "-weak_framework", "-Xlinker", "ImagePlayground", "-Xlinker", "-weak_framework", "-Xlinker", "FoundationModels"]),
            ]
        )
    ]
)
