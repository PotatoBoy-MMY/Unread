import Foundation

/// 文档内容始终是 Markdown。视图选择是本机偏好，不写进笔记、导出或对话上下文。
enum NoteEditorMode: String {
    case outline, map, markdown
}

struct NoteMapAppearance: Equatable {
    enum Layout: String { case logic, balanced, left, down }
    enum Palette: String { case auto, white, color, paper, night }

    var layout: Layout = .logic
    var palette: Palette = .auto
}

enum NoteEditorScope: Equatable {
    case paperNote(String)
    case project(String)

    var key: String {
        switch self {
        case .paperNote(let id): "PaperReader.notes.view.paper.\(id)"
        case .project(let id): "PaperReader.notes.view.project.\(id)"
        }
    }

    func mode(for markdown: String, defaults: UserDefaults = .standard) -> NoteEditorMode {
        if let name = defaults.string(forKey: key), let mode = NoteEditorMode(rawValue: name) { return mode }
        return markdown.isEmpty ? .outline : .markdown
    }

    func remember(_ mode: NoteEditorMode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: key)
    }

    func mapAppearance(defaults: UserDefaults = .standard) -> NoteMapAppearance {
        let saved = defaults.dictionary(forKey: key + ".map") as? [String: String]
        return NoteMapAppearance(
            layout: saved?["layout"].flatMap(NoteMapAppearance.Layout.init(rawValue:)) ?? .logic,
            palette: saved?["palette"].flatMap(NoteMapAppearance.Palette.init(rawValue:)) ?? .auto
        )
    }

    func rememberMap(_ appearance: NoteMapAppearance, defaults: UserDefaults = .standard) {
        defaults.set(["layout": appearance.layout.rawValue, "palette": appearance.palette.rawValue], forKey: key + ".map")
    }

    func forget(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: key + ".map")
    }
}
