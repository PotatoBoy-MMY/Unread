import Foundation

public enum LLMJSONValue: Equatable, Codable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: LLMJSONValue])
    case array([LLMJSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([LLMJSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: LLMJSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value):
            try container.encode(value)
        case .number(let value):
            try container.encode(value)
        case .bool(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .null:
            try container.encodeNil()
        }
    }

    public var stringValue: String? {
        if case .string(let value) = self {
            return value
        }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .number(let value):
            guard value.rounded(.towardZero) == value else {
                return nil
            }
            return Int(value)
        case .string(let value):
            return Int(value)
        default:
            return nil
        }
    }

    public var objectValue: [String: LLMJSONValue]? {
        if case .object(let value) = self {
            return value
        }
        return nil
    }

    public var arrayValue: [LLMJSONValue]? {
        if case .array(let value) = self {
            return value
        }
        return nil
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self {
            return value
        }
        return nil
    }

    public var jsonString: String {
        guard let data = try? JSONEncoder().encode(self),
              let text = String(data: data, encoding: .utf8) else {
            return "null"
        }
        return text
    }
}

public struct LLMTool: Equatable, Codable, Sendable {
    public let name: String
    public let description: String
    public let parameters: LLMJSONValue
    public let strict: Bool

    public init(name: String, description: String, parameters: LLMJSONValue, strict: Bool = true) {
        self.name = name
        self.description = description
        self.parameters = parameters
        self.strict = strict
    }
}

public struct LLMToolCall: Equatable, Codable, Sendable {
    public let id: String
    public let name: String
    public let arguments: [String: LLMJSONValue]
    public let metadata: [String: LLMJSONValue]

    public init(
        id: String,
        name: String,
        arguments: [String: LLMJSONValue],
        metadata: [String: LLMJSONValue] = [:]
    ) {
        self.id = id
        self.name = name
        self.arguments = arguments
        self.metadata = metadata
    }

    public var argumentsJSONString: String {
        LLMJSONValue.object(arguments).jsonString
    }

    public static func decodeArguments(_ text: String?) -> [String: LLMJSONValue] {
        guard let text,
              let data = text.data(using: .utf8),
              let value = try? JSONDecoder().decode(LLMJSONValue.self, from: data),
              let object = value.objectValue else {
            return [:]
        }
        return object
    }
}

public struct LLMToolResult: Equatable, Codable, Sendable {
    public let toolCallID: String
    public let toolName: String
    public let content: String
    public let isError: Bool

    public init(toolCallID: String, toolName: String, content: String, isError: Bool = false) {
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.content = content
        self.isError = isError
    }
}
