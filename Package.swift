// swift-tools-version: 6.0
//
//  Package.swift
//  PaperReader
//
//  作用：定义「不读论文」（内部标识 PaperReader）的 Swift Package 工程目标、平台最低版本与资源打包规则。
//  运行：由 SwiftPM（swift build / swift test / swift run PaperReader）自动解析。
//  输入：Sources 与 Tests 目录下的源码，以及 pdfjs、block-editor、pdf-translation 资源目录。
//  输出：PaperReader 可执行文件、PaperReaderCore 核心库与 PaperReaderSmokeTests 冒烟测试可执行文件。
//  注意事项：第一行 `swift-tools-version: 6.0` 必须保持在文件首行。
//
import PackageDescription

let package = Package(
    name: "PaperReader",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "PaperReader", targets: ["PaperReader"]),
        .executable(name: "PaperReaderSmokeTests", targets: ["PaperReaderSmokeTests"]),
        .library(name: "PaperReaderCore", targets: ["PaperReaderCore"])
    ],
    targets: [
        .target(
            name: "PaperReaderCore",
            resources: [
                .copy("Resources/pdfjs"),
                .copy("Resources/block-editor"),
                .copy("Resources/pdf-translation"),
                .copy("Resources/branding")
            ]
        ),
        .executableTarget(
            name: "PaperReader",
            dependencies: ["PaperReaderCore"]
        ),
        .executableTarget(
            name: "PaperReaderSmokeTests",
            dependencies: ["PaperReaderCore"]
        ),
        .testTarget(
            name: "PaperReaderCoreTests",
            dependencies: ["PaperReaderCore"]
        )
    ]
)
