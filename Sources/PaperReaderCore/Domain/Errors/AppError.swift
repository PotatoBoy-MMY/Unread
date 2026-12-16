import Foundation

public enum AppError: LocalizedError, Equatable {
    case database(String)
    case fileStorage(String)
    case missingAttachment
    case invalidPDF
    case notFound(String)
    case validation(String)
    case llm(String)
    case credential(String)
    /// 论文被项目引用，无法删除
    case paperReferencedByProjects(projectNames: [String])

    public var errorDescription: String? {
        switch self {
        case .database(let message):
            return "数据库错误：\(message)"
        case .fileStorage(let message):
            return "文件存储错误：\(message)"
        case .missingAttachment:
            return "该论文没有可读取的 PDF 附件。"
        case .invalidPDF:
            return "无法打开 PDF，请检查文件格式、完整性或密码保护。"
        case .notFound(let message):
            return message
        case .validation(let message):
            return message
        case .llm(let message):
            return "LLM 错误：\(message)"
        case .credential(let message):
            return "凭据错误：\(message)"
        case .paperReferencedByProjects(let names):
            return "该论文被以下项目引用：\(names.joined(separator: "、"))。请先从这些项目中移除后再删除。"
        }
    }
}
