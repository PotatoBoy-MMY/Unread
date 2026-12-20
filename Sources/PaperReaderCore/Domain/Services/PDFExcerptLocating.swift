import Foundation

/// 在指定页内定位原文；只返回可信的文本位置，扫描件等未匹配情况允许退回页码。
public protocol PDFExcerptLocating: Sendable {
    func rectangles(in url: URL, pageIndex: Int, excerpt: String) async throws -> [NormalizedPDFRect]
}

/// PDFKit 和 NSTextView 都使用 UTF-16 下标。仅容忍换行及空白差异，多处命中不猜测。
package enum SourceExcerptMatch {
    package static func uniqueRange(of excerpt: String, in text: String) -> NSRange? {
        let needle = excerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, !text.isEmpty else { return nil }
        let source = text as NSString
        let fullRange = NSRange(location: 0, length: source.length)
        guard needle.utf16.count <= 512 else {
            let match = source.range(of: needle, options: .literal, range: fullRange)
            guard match.location != NSNotFound, match == source.range(of: needle, options: [.literal, .backwards], range: fullRange) else {
                return nil
            }
            return match
        }

        let pattern = needle.split(whereSeparator: \.isWhitespace)
            .map { NSRegularExpression.escapedPattern(for: String($0)) }
            .joined(separator: #"\s+"#)
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: fullRange)?.range else { return nil }
        let start = NSMaxRange(source.rangeOfComposedCharacterSequence(at: match.location))
        let remainder = NSRange(location: start, length: source.length - start)
        guard regex.firstMatch(in: text, range: remainder) == nil else { return nil }
        return match
    }
}
