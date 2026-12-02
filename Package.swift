// swift-tools-version: 6.0
// OCRft コアロジック（OCR・レイアウト構造化エンジン）用の Swift Package 定義

import PackageDescription

let package = Package(
    name: "OCRftCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "OCRftCore",
            targets: ["OCRftCore"]
        )
    ],
    targets: [
        .target(
            name: "OCRftCore",
            path: "Sources/OCRftCore"
        ),
        .testTarget(
            name: "OCRftCoreTests",
            dependencies: ["OCRftCore"],
            path: "Tests/OCRftCoreTests",
            resources: [
                .copy("Fixtures")
            ]
        )
    ]
)
