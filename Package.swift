// swift-tools-version:5.9
import PackageDescription

// Tests are not a SwiftPM test target: the Command Line Tools ship neither
// XCTest nor the Swift Testing macro plugin. Run them with scripts/test.sh.
let package = Package(
    name: "Trundle",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Trundle",
            path: "Sources/Trundle"
        )
    ]
)
