//
//  PDFTranslationServices.swift
//  PaperReaderCore
//
//  作用：定义 PDF 版面抽取、译文 PDF 合成、批量块翻译与高质量 BabelDOC 引擎及临时目录服务协议。
//  运行：由 Application 层 TranslatePaperFullTextUseCase 与引擎安装用例依赖并由 Infrastructure 实现。
//  输入：源 PDF URL、页版面模型与目标语言。
//  输出：异步翻译产物（双语/纯译文 PDF URL）、引擎安装状态及临时工作目录句柄。
//  注意事项：协议与具体 PDFKit / Python 子进程 / FileManager 解耦以维持清晰架构分层。
//

import Foundation

/// 从 PDF 文件抽取带位置的段落级文本块，供全文翻译使用。
public protocol PDFLayoutExtractionService: Sendable {
    func extractPageLayouts(from url: URL) async throws -> [PDFTranslationPageLayout]
}

/// 把翻译结果合成回一份新 PDF：保留原版面，用译文覆盖原文本块的位置。
public protocol TranslatedPDFComposer: Sendable {
    /// 生成新 PDF 并写入一个由实现方管理的临时文件，返回其地址。
    func compose(sourceURL: URL, pages: [PDFTranslationPageLayout]) async throws -> URL
    /// 删除 compose 返回的临时文件及其所在临时目录。
    func removeComposedDocument(at url: URL)
}

/// 全文翻译的文本块批量翻译引擎。输入与输出按顺序一一对应，翻译失败的块返回 nil。
public protocol DocumentTranslationEngine: Sendable {
    func translate(texts: [String], targetLanguage: String) async throws -> [String?]
}

/// 全文翻译过程中使用的临时工作目录。放在 Domain 里是为了让 UseCase 不直接依赖 FileManager。
public protocol TranslationWorkspaceProviding: Sendable {
    /// 创建一个唯一的临时目录。
    func makeTemporaryDirectory(prefix: String) -> URL
    /// 删除临时目录及其内容；失败时静默忽略。
    func removeDirectory(at url: URL)
}

/// 高质量排版引擎（BabelDOC / PDFMathTranslate-next 内核）的宿主服务。
///
/// 与 `DocumentTranslationEngine` 的分工：后者只翻译文本块，由客户端负责重新排版；
/// 本协议把整份 PDF 交给引擎，由引擎完成版面分析、段落重排与字体嵌入。
public protocol PDFFullTextTranslationEngineProviding: Sendable {
    /// 查询引擎是否已安装且可运行。该调用应当快速返回，不应触发安装。
    func status() async -> PDFTranslationEngineStatus

    /// 安装或修复引擎运行时（Python 虚拟环境 + 依赖 + 版面模型）。
    /// - Parameter progress: (0…1, 文案)
    func prepare(progress: @escaping @Sendable (Double, String) async -> Void) async throws

    /// 翻译整份 PDF。
    func translate(
        _ request: PDFFullTextTranslationRequest,
        progress: @escaping @Sendable (PDFTranslationProgress) async -> Void
    ) async throws -> PDFFullTextTranslationArtifacts
}
