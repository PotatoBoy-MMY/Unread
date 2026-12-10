//
//  AppResourceBundle.swift
//  PaperReaderCore
//
//  作用：统一解析 PaperReaderCore 资源 Bundle，兼容 `.app` 打包形态与 SwiftPM 开发运行形态。
//  运行：由 BlockEditorRepresentable、PDFJSRuntimeService、BabelDOCPDFTranslationEngine 等资源加载方调用。
//  输入：可选传入宿主主 Bundle（默认为 `Bundle.main`）。
//  输出：优先返回 `.app/Contents/Resources/PaperReader_PaperReaderCore.bundle`，不可用时回退 `Bundle.module`。
//  注意事项：打包后的 `.app` 将资源包置于 `Contents/Resources` 下，直接使用 `Bundle.module` 在部分运行路径会定位失败。
//

import Foundation

enum AppResourceBundle {
    static func current(mainBundle: Bundle = .main) -> Bundle {
        packagedResourceBundle(in: mainBundle) ?? .module
    }

    static func packagedResourceBundle(in mainBundle: Bundle = .main) -> Bundle? {
        guard let resourceURL = mainBundle.resourceURL else {
            return nil
        }
        let bundleURL = resourceURL.appendingPathComponent("PaperReader_PaperReaderCore.bundle", isDirectory: true)
        return Bundle(url: bundleURL)
    }
}
