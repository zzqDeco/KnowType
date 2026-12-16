import Foundation
#if canImport(CoreFoundation)
import CoreFoundation
#endif

enum JSONValueTyping {
    /// Returns `true` only for genuine JSON booleans (`Bool` / `CFBoolean`),
    /// avoiding Darwin's Foundation bridging where `NSNumber(value: 0/1/1.0) is Bool` is `true`.
    static func isBoolean(_ value: Any) -> Bool {
        if type(of: value) == Bool.self {
            return true
        }
        if let number = value as? NSNumber {
            #if canImport(CoreFoundation)
            return CFGetTypeID(number) == CFBooleanGetTypeID()
            #else
            return false
            #endif
        }
        return false
    }

    /// Returns the boolean value only when `value` is a genuine boolean, never for numeric `0`/`1`.
    static func booleanValue(_ value: Any) -> Bool? {
        guard isBoolean(value) else {
            return nil
        }
        if let bool = value as? Bool, type(of: value) == Bool.self {
            return bool
        }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        return nil
    }

    /// Returns a finite `Double` when `value` is a genuine numeric value, rejecting booleans (`true`/`false`).
    static func finiteDouble(_ value: Any) -> Double? {
        guard !isBoolean(value) else {
            return nil
        }
        let numericValue: Double
        if let number = value as? NSNumber {
            numericValue = number.doubleValue
        } else if type(of: value) == Double.self, let double = value as? Double {
            numericValue = double
        } else if type(of: value) == Float.self, let float = value as? Float {
            numericValue = Double(float)
        } else if type(of: value) == Int.self, let int = value as? Int {
            numericValue = Double(int)
        } else {
            return nil
        }
        return numericValue.isFinite ? numericValue : nil
    }

    /// Returns a non-negative `UInt64` only for genuine non-boolean, non-floating, non-negative integers.
    static func nonNegativeUInt64(_ value: Any) -> UInt64? {
        guard !isBoolean(value) else {
            return nil
        }
        if type(of: value) == Double.self || type(of: value) == Float.self {
            return nil
        }
        if type(of: value) == UInt64.self, let uint64 = value as? UInt64 {
            return uint64
        }
        if type(of: value) == UInt.self, let uint = value as? UInt {
            return UInt64(uint)
        }
        if type(of: value) == Int.self, let int = value as? Int {
            return int >= 0 ? UInt64(int) : nil
        }
        if type(of: value) == Int64.self, let int64 = value as? Int64 {
            return int64 >= 0 ? UInt64(int64) : nil
        }
        guard let number = value as? NSNumber else {
            return nil
        }
        if number is NSDecimalNumber {
            return nil
        }
        #if canImport(CoreFoundation)
        guard CFGetTypeID(number) == CFNumberGetTypeID() else {
            return nil
        }
        if CFNumberIsFloatType(number) {
            return nil
        }
        #else
        let objCType = String(cString: number.objCType)
        if objCType == "f" || objCType == "d" {
            return nil
        }
        #endif
        if number.compare(NSNumber(value: 0)) == .orderedAscending {
            return nil
        }
        return number.uint64Value
    }

    static func string(at path: [String], in raw: Any) -> String? {
        value(at: path, in: raw) as? String
    }

    static func value(at path: [String], in raw: Any) -> Any? {
        var cursor = raw
        for part in path {
            if let index = Int(part), let array = cursor as? [Any], array.indices.contains(index) {
                cursor = array[index]
            } else if let object = cursor as? [String: Any], let next = object[part] {
                cursor = next
            } else {
                return nil
            }
        }
        return cursor
    }
}
