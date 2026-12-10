import Foundation

extension Dictionary where Key == String, Value == SQLiteValue {
    func requiredText(_ key: String) throws -> String {
        guard let value = self[key]?.stringValue else {
            throw AppError.database("缺少文本列：\(key)")
        }
        return value
    }

    func optionalText(_ key: String) -> String? {
        self[key]?.stringValue
    }

    func optionalInt(_ key: String) -> Int? {
        guard let value = self[key]?.intValue else {
            return nil
        }
        return Int(value)
    }

    func requiredInt64(_ key: String) throws -> Int64 {
        guard let value = self[key]?.intValue else {
            throw AppError.database("缺少整数列：\(key)")
        }
        return value
    }

    func requiredDouble(_ key: String) throws -> Double {
        if let value = self[key]?.doubleValue {
            return value
        }
        if let intValue = self[key]?.intValue {
            return Double(intValue)
        }
        throw AppError.database("缺少浮点数列：\(key)")
    }

    func requiredData(_ key: String) throws -> Data {
        guard let value = self[key]?.dataValue else {
            throw AppError.database("缺少二进制列：\(key)")
        }
        return value
    }
}
