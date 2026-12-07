// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "CleanSpace",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "CleanSpace",
            path: "Sources/CleanSpace",
            exclude: ["Resources/Info.plist"],
            swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]
        ),
        .testTarget(
            name: "CleanSpaceTests",
            dependencies: ["CleanSpace"],
            path: "Tests/CleanSpaceTests"
        ),
    ]
)
