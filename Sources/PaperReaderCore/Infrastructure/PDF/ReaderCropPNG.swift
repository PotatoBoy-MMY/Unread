import Foundation

extension VisualContextProvider {
    /// 原生截图取不到位图时的单页回退。即使读取损坏、超限或已取消也释放临时文件。
    func readerCropPNG(
        paperID: String, attachmentID: String?, pageIndex: Int, normalizedRect: NormalizedPDFRect
    ) async throws -> Data {
        try Task.checkCancellation()
        let asset = try await renderPDFRegion(
            paperID: paperID, attachmentID: attachmentID, pageIndex: pageIndex, normalizedRect: normalizedRect
        )
        let data = Result {
            try Task.checkCancellation()
            return try LocalFileStorageService.readAttachment(
                at: URL(fileURLWithPath: asset.filePath), limit: 32 * 1024 * 1024
            )
        }
        await release(asset: asset)
        return try data.get()
    }
}
