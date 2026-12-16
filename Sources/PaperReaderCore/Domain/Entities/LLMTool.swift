//
//  LLMTool.swift
//  PaperReaderCore
//
//  作用：定义通用 JSON 值类型、大模型工具声明（LLMTool）、工具调用（LLMToolCall）、结果载体及跨服务商 Schema 规范化工具。
//  运行：由 Domain、Application 与各 Infrastructure/LLMProvider 及 MCP 模块共同调用。
//  输入：工具名、JSON Schema 参数树、模型调用参数文本与响应数据。
//  输出：统一的工具模型、严格度判定、Gemini 清洗后 Schema 及安全的工具名称映射。
//  注意事项：外接 MCP 工具可能返回空 `{}` 或带 `$schema`/`anyOf` 等关键字的 JSON Schema，需经本模块规范化后方可提交给模型接口。
//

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

public enum LLMToolSchemaNormalizer {
    private static let geminiUnsupportedKeywords: Set<String> = [
        "$schema",
        "$id",
        "$defs",
        "definitions",
        "additionalProperties",
        "default",
        "title",
        "examples",
        "const",
        "pattern",
        "minLength",
        "maxLength",
        "minimum",
        "maximum",
        "exclusiveMinimum",
        "exclusiveMaximum",
        "minItems",
        "maxItems",
        "uniqueItems",
        "multipleOf",
        "propertyNames",
        "dependencies",
        "$comment",
        "$ref"
    ]

    public static func normalizedObjectSchema(_ schema: LLMJSONValue) -> LLMJSONValue {
        guard var object = schema.objectValue else {
            return .object([
                "type": .string("object"),
                "properties": .object([:])
            ])
        }
        let typeString = object["type"]?.stringValue
        if typeString == nil {
            object["type"] = .string("object")
        }
        if object["type"]?.stringValue == "object", object["properties"]?.objectValue == nil {
            object["properties"] = .object([:])
        }
        return .object(object)
    }

    public static func isOpenAIStrictCompatible(_ schema: LLMJSONValue, isRoot: Bool = true) -> Bool {
        guard let object = schema.objectValue else {
            return false
        }
        if object["oneOf"] != nil || object["patternProperties"] != nil {
            return false
        }
        if let anyOf = object["anyOf"]?.arrayValue {
            guard !anyOf.isEmpty, anyOf.allSatisfy({ isOpenAIStrictCompatible($0, isRoot: false) }) else {
                return false
            }
        }
        if let allOf = object["allOf"]?.arrayValue {
            guard !allOf.isEmpty, allOf.allSatisfy({ isOpenAIStrictCompatible($0, isRoot: false) }) else {
                return false
            }
        }
        let typeValue = object["type"]?.stringValue
        let hasObjectType = typeValue == "object" || (object["type"]?.arrayValue?.contains(.string("object")) == true)
        if isRoot && !hasObjectType {
            return false
        }
        if hasObjectType {
            guard object["additionalProperties"]?.boolValue == false else {
                return false
            }
            let properties = object["properties"]?.objectValue ?? [:]
            let requiredKeys = Set(object["required"]?.arrayValue?.compactMap(\.stringValue) ?? [])
            guard Set(properties.keys).isSubset(of: requiredKeys) else {
                return false
            }
            for (_, propertySchema) in properties {
                if !isOpenAIStrictCompatible(propertySchema, isRoot: false) {
                    return false
                }
            }
            return true
        }
        if typeValue == "array", let items = object["items"] {
            return isOpenAIStrictCompatible(items, isRoot: false)
        }
        return true
    }

    public static func sanitizedGeminiSchema(_ schema: LLMJSONValue) -> LLMJSONValue {
        let baseSchema = normalizedObjectSchema(schema)
        return sanitizeGeminiNode(baseSchema)
    }

    private static func sanitizeGeminiNode(_ node: LLMJSONValue) -> LLMJSONValue {
        guard var object = node.objectValue else {
            return node
        }

        if let union = (object["anyOf"]?.arrayValue ?? object["oneOf"]?.arrayValue),
           let flattened = flattenNullableUnion(union) {
            object.removeValue(forKey: "anyOf")
            object.removeValue(forKey: "oneOf")
            for (k, v) in flattened {
                if object[k] == nil {
                    object[k] = v
                }
            }
        } else {
            object.removeValue(forKey: "anyOf")
            object.removeValue(forKey: "oneOf")
        }
        object.removeValue(forKey: "allOf")

        for keyword in geminiUnsupportedKeywords {
            object.removeValue(forKey: keyword)
        }

        if let type = object["type"] {
            object["type"] = normalizeGeminiType(type)
        }

        if case .array(let enumValues)? = object["enum"] {
            let values = enumValues.filter { $0 != .null }
            if values.isEmpty {
                object.removeValue(forKey: "enum")
            } else {
                object["enum"] = .array(values)
            }
        }

        if let properties = object["properties"]?.objectValue {
            let sanitizedProperties = properties.mapValues(sanitizeGeminiNode)
            object["properties"] = .object(sanitizedProperties)
            if case .array(let requiredValues)? = object["required"] {
                let required = requiredValues.compactMap(\.stringValue).filter { key in
                    sanitizedProperties[key] != nil && !isNullableSchema(properties[key])
                }
                object["required"] = .array(required.map(LLMJSONValue.string))
            }
        } else if object["type"]?.stringValue == "object" {
            object["properties"] = .object([:])
        }

        if let items = object["items"] {
            object["items"] = sanitizeGeminiNode(items)
        }

        return .object(object)
    }

    private static func flattenNullableUnion(_ variants: [LLMJSONValue]) -> [String: LLMJSONValue]? {
        let nonNull = variants.filter { variant in
            guard let obj = variant.objectValue else { return true }
            return obj["type"]?.stringValue != "null"
        }
        guard nonNull.count == 1, let first = nonNull.first else {
            return nil
        }
        return sanitizeGeminiNode(first).objectValue
    }

    private static func normalizeGeminiType(_ value: LLMJSONValue) -> LLMJSONValue {
        guard case .array(let values) = value else {
            return value
        }
        return values.first { $0.stringValue != "null" } ?? .string("string")
    }

    private static func isNullableSchema(_ value: LLMJSONValue?) -> Bool {
        guard case .object(let object)? = value else {
            return false
        }
        if case .array(let types)? = object["type"] {
            return types.contains(.string("null"))
        }
        if let union = (object["anyOf"]?.arrayValue ?? object["oneOf"]?.arrayValue) {
            return union.contains { variant in
                variant.objectValue?["type"]?.stringValue == "null"
            }
        }
        return false
    }

    public static func isValidLLMToolName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 64 else {
            return false
        }
        let scalars = Array(name.unicodeScalars)
        guard let first = scalars.first,
              isASCIIAlphaOrUnderscore(first) else {
            return false
        }
        return scalars.dropFirst().allSatisfy { scalar in
            isASCIIAlphaOrUnderscore(scalar) || isASCIIDigit(scalar) || scalar == "-"
        }
    }

    public static func sanitizedToolName(serverSlug: String, toolName: String) -> String {
        let slug = sanitizeIdentifierPart(serverSlug, fallback: "mcp")
        let tool = sanitizeIdentifierPart(toolName, fallback: "tool")
        var combined = "\(slug)__\(tool)"
        if let first = combined.unicodeScalars.first, !isASCIIAlphaOrUnderscore(first) {
            combined = "mcp_\(combined)"
        }
        if combined.count <= 64 {
            return combined
        }
        let hashSuffix = shortStableHash("\(serverSlug)::\(toolName)")
        let maxPrefix = max(8, 64 - hashSuffix.count - 1)
        return "\(String(combined.prefix(maxPrefix)))_\(hashSuffix)"
    }

    private static func sanitizeIdentifierPart(_ raw: String, fallback: String) -> String {
        let mapped = raw.unicodeScalars.map { scalar -> Character in
            if isASCIIAlphaOrUnderscore(scalar) || isASCIIDigit(scalar) || scalar == "-" {
                return Character(scalar)
            }
            return "_"
        }
        let collapsed = String(mapped)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
        return collapsed.isEmpty ? fallback : collapsed
    }

    private static func shortStableHash(_ input: String) -> String {
        var hash: UInt32 = 2_166_136_261
        for byte in input.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return String(format: "%06x", hash & 0x00FF_FFFF)
    }

    private static func isASCIIAlphaOrUnderscore(_ scalar: UnicodeScalar) -> Bool {
        (scalar.value >= 65 && scalar.value <= 90)
            || (scalar.value >= 97 && scalar.value <= 122)
            || scalar.value == 95
    }

    private static func isASCIIDigit(_ scalar: UnicodeScalar) -> Bool {
        scalar.value >= 48 && scalar.value <= 57
    }
}
