import Foundation

/// A value a setting holds — any property-list value, the form settings are kept and carried in.
nonisolated indirect enum PreferenceValue: Sendable, Equatable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case data(Data)
    case date(Date)
    case array([PreferenceValue])
    case dictionary([String: PreferenceValue])

    /// The value of a property-list object, or `nil` when it isn't one. A Boolean stays a Boolean and a number keeps
    /// whether it was whole — the kinds a settings file and the settings store keep apart.
    init?(propertyList object: Any) {
        switch object {
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else if CFNumberIsFloatType(number as CFNumber) {
                self = .double(number.doubleValue)
            } else {
                self = .int(number.intValue)
            }
        case let string as String:
            self = .string(string)
        case let data as Data:
            self = .data(data)
        case let date as Date:
            self = .date(date)
        case let array as [Any]:
            var values: [PreferenceValue] = []
            for element in array {
                guard let value = PreferenceValue(propertyList: element) else { return nil }
                values.append(value)
            }
            self = .array(values)
        case let dictionary as [String: Any]:
            var values: [String: PreferenceValue] = [:]
            for (key, element) in dictionary {
                guard let value = PreferenceValue(propertyList: element) else { return nil }
                values[key] = value
            }
            self = .dictionary(values)
        default:
            return nil
        }
    }

    /// The value as a property-list object.
    var propertyList: Any {
        switch self {
        case .bool(let value): value
        case .int(let value): value
        case .double(let value): value
        case .string(let value): value
        case .data(let value): value
        case .date(let value): value
        case .array(let values): values.map(\.propertyList)
        case .dictionary(let values): values.mapValues(\.propertyList)
        }
    }

    /// A switch's value. A whole number 0 or 1 counts as off or on.
    var bool: Bool? {
        switch self {
        case .bool(let value): value
        case .int(0), .double(0): false
        case .int(1), .double(1): true
        default: nil
        }
    }

    /// A list of strings — `nil` unless every element is one.
    var strings: [String]? {
        guard case .array(let values) = self else { return nil }
        var strings: [String] = []
        for value in values {
            guard case .string(let string) = value else { return nil }
            strings.append(string)
        }
        return strings
    }
}

nonisolated extension UserDefaults {
    /// The value stored under `key` as a ``PreferenceValue`` — `nil` when there is none or it isn't a property list.
    func preferenceValue(forKey key: String) -> PreferenceValue? {
        object(forKey: key).flatMap(PreferenceValue.init(propertyList:))
    }

    /// Stores `value` under `key`; `nil` removes the key.
    func setPreferenceValue(_ value: PreferenceValue?, forKey key: String) {
        if let value {
            set(value.propertyList, forKey: key)
        } else {
            removeObject(forKey: key)
        }
    }
}
