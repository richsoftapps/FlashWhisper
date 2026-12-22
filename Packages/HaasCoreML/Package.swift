// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "HaasCoreML",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "HaasCoreML", targets: ["HaasCoreML"]),
    ],
    targets: [
        .target(
            name: "HaasCoreML",
            resources: [.copy("PrivacyInfo.xcprivacy"), .copy("LICENSE")]
        ),
    ],
    swiftLanguageModes: [.v5]
)
