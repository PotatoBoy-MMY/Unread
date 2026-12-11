//
//  TranslationTextNormalizer.swift
//  PaperReaderCore
//
//  作用：提供翻译结果文本空白与换行归一化以及严格表单 URL 编码等共享辅助函数。
//  运行：由 GoogleTranslationProvider、MicrosoftTranslationProvider 等翻译提供者调用。
//  输入：原始译文字符串或表单键值数组。
//  输出：去除 PDF 断行残留空白后的自然段落文本，或安全编码的 UTF-8 表单数据。
//  注意事项：仅在相邻 ASCII 单词之间保留空格，避免中文字符之间产生多余空格。
//

import Foundation

enum TranslationTextNormalizer {
    static func normalize(_ text: String) -> String {
        var normalized = ""
        var previousNonWhitespace: Unicode.Scalar?
        var pendingSpace = false

        for scalar in text.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                pendingSpace = true
                continue
            }

            if pendingSpace,
               !normalized.isEmpty,
               shouldKeepSpace(between: previousNonWhitespace, and: scalar) {
                normalized.append(" ")
            }

            normalized.unicodeScalars.append(scalar)
            previousNonWhitespace = scalar
            pendingSpace = false
        }

        return normalized.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let cjkNoTrailingSpacePunctuation: Set<Unicode.Scalar> = Set(
        "，。；：！？、（）《》【】「」『』".unicodeScalars
    )

    private static let asciiOperatorScalars: Set<Unicode.Scalar> = Set(
        "&+-*/=<>|^~".unicodeScalars
    )

    static func shouldKeepSpace(between left: Unicode.Scalar?, and right: Unicode.Scalar) -> Bool {
        guard let left else {
            return false
        }
        if cjkNoTrailingSpacePunctuation.contains(left) {
            return false
        }
        if asciiOperatorScalars.contains(right) && left.isASCII {
            return true
        }
        if CharacterSet.punctuationCharacters.contains(right) {
            return false
        }
        return isASCIIWordScalar(left) || isASCIIWordScalar(right)
    }

    static func isASCIIWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && CharacterSet.alphanumerics.contains(scalar)
    }

    static func formURLEncodedData(_ parameters: [(String, String)]) -> Data {
        let encodedPairs = parameters.map { key, value in
            "\(percentEncodeFormComponent(key))=\(percentEncodeFormComponent(value))"
        }
        return Data(encodedPairs.joined(separator: "&").utf8)
    }

    static func percentEncodeFormComponent(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
