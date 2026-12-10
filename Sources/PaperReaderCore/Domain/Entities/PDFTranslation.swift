//
//  PDFTranslation.swift
//  PaperReaderCore
//
//  作用：定义 PDF 全文翻译所需的版面坐标、段落块、请求参数、引擎状态与译文产出等纯领域数据类型。
//  运行：在 Domain / Application / Infrastructure / Presentation 各全文翻译模块间共享传递。
//  输入：页面坐标尺寸、页码范围表达式、进度阶段与输出附件列表。
//  输出：PDFTranslationPageLayout、PDFFullTextTranslationRequest、PDFTranslationOutcome 等实体。
//  注意事项：坐标采用左下角原点以匹配 PDFKit 页面坐标，使用纯 Swift 结构体避免 Domain 依赖 CoreGraphics。
//

import Foundation

/// PDF 页面坐标空间中的矩形（原点在页面左下角，y 轴向上，与 PDFKit page space 一致）。
/// 使用自有struct避免 Domain 层依赖 CoreGraphics，也规避 CGRect 的 Sendable 边界问题。
public struct PDFLayoutRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    public var isDegenerate: Bool {
        width < 0.5 || height < 0.5
    }

    public func union(_ other: PDFLayoutRect) -> PDFLayoutRect {
        let minX = min(self.minX, other.minX)
        let minY = min(self.minY, other.minY)
        let maxX = max(self.maxX, other.maxX)
        let maxY = max(self.maxY, other.maxY)
        return PDFLayoutRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// 两矩形在 x 轴上的重叠宽度（负值表示不相交）。
    public func horizontalOverlapWidth(with other: PDFLayoutRect) -> Double {
        min(maxX, other.maxX) - max(minX, other.minX)
    }
}

/// 从 PDF 抽取的一行文本及其在页面坐标空间中的位置。
public struct PDFLayoutLine: Equatable, Sendable {
    public let text: String
    public let rect: PDFLayoutRect

    public init(text: String, rect: PDFLayoutRect) {
        self.text = text
        self.rect = rect
    }
}

/// 由若干相邻行合并成的段落级文本块，是全文翻译的最小翻译单元。
public struct PDFLayoutBlock: Identifiable, Equatable, Sendable {
    public let id: String
    public let pageIndex: Int
    public let rect: PDFLayoutRect
    /// 块内行的典型高度（中位数），用于估算译文排版字号。
    public let approximateLineHeight: Double
    public let text: String
    public var translatedText: String?

    public init(
        id: String,
        pageIndex: Int,
        rect: PDFLayoutRect,
        approximateLineHeight: Double,
        text: String,
        translatedText: String? = nil
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.rect = rect
        self.approximateLineHeight = approximateLineHeight
        self.text = text
        self.translatedText = translatedText
    }
}

/// 单个页面的布局抽取结果。
public struct PDFTranslationPageLayout: Equatable, Sendable {
    public let pageIndex: Int
    public let pageWidth: Double
    public let pageHeight: Double
    public var blocks: [PDFLayoutBlock]

    public init(pageIndex: Int, pageWidth: Double, pageHeight: Double, blocks: [PDFLayoutBlock]) {
        self.pageIndex = pageIndex
        self.pageWidth = pageWidth
        self.pageHeight = pageHeight
        self.blocks = blocks
    }
}

public enum PDFTranslationPhase: Equatable, Sendable {
    case extracting
    case translating
    case composing
    case saving
}

/// 全文翻译使用的排版引擎。
public enum PDFTranslationEngineKind: String, Equatable, Sendable {
    /// BabelDOC（PDFMathTranslate-next 内核）：版面分析 + 段落重排 + 字体嵌入。
    case babeldoc
    /// 旧版逐块覆盖：PDFKit 抽块 → 翻译 → 覆盖原文位置。
    case legacy

    public var displayName: String {
        switch self {
        case .babeldoc:
            return "高质量排版引擎"
        case .legacy:
            return "基础排版引擎"
        }
    }
}

public struct PDFTranslationProgress: Equatable, Sendable {
    public let phase: PDFTranslationPhase
    public let pagesDone: Int
    public let totalPages: Int
    public let blocksDone: Int
    public let totalBlocks: Int
    public let failedBlocks: Int
    /// 上游引擎给出的阶段名（已本地化），用于展示「分析页面版面」这类细粒度进度。
    public let stageLabel: String?
    /// 上游引擎给出的整体进度（0…1）。为 nil 时退回按块计数展示。
    public let fraction: Double?

    public init(
        phase: PDFTranslationPhase,
        pagesDone: Int = 0,
        totalPages: Int = 0,
        blocksDone: Int = 0,
        totalBlocks: Int = 0,
        failedBlocks: Int = 0,
        stageLabel: String? = nil,
        fraction: Double? = nil
    ) {
        self.phase = phase
        self.pagesDone = pagesDone
        self.totalPages = totalPages
        self.blocksDone = blocksDone
        self.totalBlocks = totalBlocks
        self.failedBlocks = failedBlocks
        self.stageLabel = stageLabel
        self.fraction = fraction
    }

    public static let initial = PDFTranslationProgress(phase: .extracting)

    public var displayText: String {
        if let stageLabel {
            if let fraction {
                return "\(stageLabel) \(Int((fraction * 100).rounded()))%"
            }
            return stageLabel
        }
        switch phase {
        case .extracting:
            return "正在抽取 PDF 文本…"
        case .translating:
            return "翻译中 \(blocksDone)/\(max(totalBlocks, 1)) 段"
        case .composing:
            return "正在生成译文 PDF…"
        case .saving:
            return "正在保存译文…"
        }
    }
}

public struct PDFTranslationOutcome: Equatable, Sendable {
    public let attachment: Attachment
    /// 除主附件外的其他产物（例如纯译文 PDF）。
    public let extraAttachments: [Attachment]
    public let pageCount: Int
    public let translatedBlockCount: Int
    public let failedBlockCount: Int
    public let skippedBlockCount: Int
    public let engine: PDFTranslationEngineKind

    public init(
        attachment: Attachment,
        extraAttachments: [Attachment] = [],
        pageCount: Int,
        translatedBlockCount: Int,
        failedBlockCount: Int,
        skippedBlockCount: Int,
        engine: PDFTranslationEngineKind = .legacy
    ) {
        self.attachment = attachment
        self.extraAttachments = extraAttachments
        self.pageCount = pageCount
        self.translatedBlockCount = translatedBlockCount
        self.failedBlockCount = failedBlockCount
        self.skippedBlockCount = skippedBlockCount
        self.engine = engine
    }

    public var allAttachments: [Attachment] {
        [attachment] + extraAttachments
    }

    public var summaryText: String {
        switch engine {
        case .babeldoc:
            let names = allAttachments.map { "「\($0.fileName)」" }.joined(separator: "、")
            return "共 \(pageCount) 页，已用高质量排版引擎生成 \(names)。"
        case .legacy:
            var parts = [
                "共 \(pageCount) 页，成功翻译 \(translatedBlockCount) 段。"
            ]
            if failedBlockCount > 0 {
                parts.append("\(failedBlockCount) 段翻译失败，已保留原文。")
            }
            if skippedBlockCount > 0 {
                parts.append("另有 \(skippedBlockCount) 个页码/页眉页脚等小块未翻译。")
            }
            return parts.joined()
        }
    }
}

/// 高质量排版引擎的一次翻译任务。
public struct PDFFullTextTranslationRequest: Equatable, Sendable {
    public let sourceURL: URL
    public let outputDirectory: URL
    public let targetLanguage: String
    /// 形如 "1-5,8" 的页码表达式；nil 表示整篇。
    public let pages: String?

    public init(sourceURL: URL, outputDirectory: URL, targetLanguage: String, pages: String? = nil) {
        self.sourceURL = sourceURL
        self.outputDirectory = outputDirectory
        self.targetLanguage = targetLanguage
        self.pages = pages
    }
}

/// 高质量排版引擎的产物。路径指向 outputDirectory 内的最终文件。
public struct PDFFullTextTranslationArtifacts: Equatable, Sendable {
    public let dualPDFURL: URL?
    public let monoPDFURL: URL?
    public let pageCount: Int
    public let seconds: Double

    public init(dualPDFURL: URL?, monoPDFURL: URL?, pageCount: Int, seconds: Double) {
        self.dualPDFURL = dualPDFURL
        self.monoPDFURL = monoPDFURL
        self.pageCount = pageCount
        self.seconds = seconds
    }
}

/// 高质量排版引擎的安装/可用状态。
public struct PDFTranslationEngineStatus: Equatable, Sendable {
    public enum State: String, Equatable, Sendable {
        case ready
        case notInstalled
        case broken
    }

    public let state: State
    public let version: String?
    public let detail: String

    public init(state: State, version: String? = nil, detail: String) {
        self.state = state
        self.version = version
        self.detail = detail
    }

    public var isReady: Bool { state == .ready }
}

