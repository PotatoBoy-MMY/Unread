import Foundation

enum JSONCoding {
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static func encodeStrings(_ values: [String]) -> String {
        encode(values, fallback: "[]")
    }

    static func decodeStrings(_ text: String) -> [String] {
        decode([String].self, from: text) ?? []
    }

    static func encode<T: Encodable>(_ value: T, fallback: String = "null") -> String {
        guard let data = try? encoder.encode(value) else {
            return fallback
        }
        return String(data: data, encoding: .utf8) ?? fallback
    }

    static func decode<T: Decodable>(_ type: T.Type, from text: String?) -> T? {
        guard let text,
              let data = text.data(using: .utf8) else {
            return nil
        }
        do {
            return try decoder.decode(type, from: data)
        } catch {
            #if DEBUG
            print("[JSONCoding] 解码 \(type) 失败: \(error)")
            #endif
            return nil
        }
    }
}
