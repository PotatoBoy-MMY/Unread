import Foundation

public struct TranslateSelectionUseCase: Sendable {
    private let translationProvider: TranslationProvider
    private let defaultTargetLanguage: String

    public init(
        translationProvider: TranslationProvider,
        defaultTargetLanguage: String = "zh-Hans"
    ) {
        self.translationProvider = translationProvider
        self.defaultTargetLanguage = defaultTargetLanguage
    }

    public func execute(
        selection: PDFSelectionContext,
        targetLanguage: String? = nil,
        serviceKindOverride: TranslationServiceKind? = nil
    ) async throws -> TranslationResult {
        let text = selection.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw AppError.validation("选中文本为空。")
        }
        guard TranslationTextPolicy.isWithinSourceLimit(text) else {
            throw AppError.validation(TranslationTextPolicy.overLimitMessage)
        }

        return try await translationProvider.translate(request: TranslationRequest(
            text: text,
            targetLanguage: targetLanguage?.trimmingCharacters(in: .whitespacesAndNewlines).emptyAsNil ?? defaultTargetLanguage,
            serviceKindOverride: serviceKindOverride,
            paperID: selection.paperID,
            attachmentID: selection.attachmentID,
            pageRange: selection.pageRange
        ))
    }
}

private extension String {
    var emptyAsNil: String? {
        isEmpty ? nil : self
    }
}
