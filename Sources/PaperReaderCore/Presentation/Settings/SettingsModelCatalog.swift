import Foundation

/// 列表只提供候选项。填写模型名始终需要用户输入或选择，刷新列表不会改动表单。
@MainActor
final class SettingsModelCatalog: ObservableObject {
    @Published private(set) var models: [String] = []
    @Published private(set) var isLoading = false
    @Published private(set) var feedback: SettingsFeedback?
    private var request: Task<[String], Error>?
    private var generation = UUID()

    func clearFeedback() {
        if feedback != nil { feedback = nil }
    }

    func reset() {
        generation = UUID()
        request?.cancel()
        request = nil
        isLoading = false
        models = []
        feedback = nil
    }

    func load(
        using useCase: ListRemoteModelsUseCase,
        provider: LLMProviderKind,
        baseURL: String,
        apiKey: String
    ) async {
        guard !isLoading, !Task.isCancelled else { return }
        let token = UUID()
        generation = token
        isLoading = true
        feedback = nil
        defer {
            if token == generation {
                request = nil
                isLoading = false
            }
        }
        let task = Task {
            try Task.checkCancellation()
            return try await useCase.execute(providerKind: provider, baseURL: baseURL, apiKey: apiKey)
        }
        request = task
        do {
            let result = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            guard token == generation, !Task.isCancelled else { return }
            models = result
            if result.isEmpty {
                feedback = .warning("列表为空，请手动输入模型名。")
            }
        } catch {
            guard token == generation, !Task.isCancelled, !(error is CancellationError) else { return }
            feedback = .failure(error.localizedDescription)
        }
    }

    static func matches(_ models: [String], search: String) -> [String] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? models : models.filter { $0.localizedCaseInsensitiveContains(query) }
    }
}
