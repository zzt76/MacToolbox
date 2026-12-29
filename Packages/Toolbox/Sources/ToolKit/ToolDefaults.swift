import Foundation

/// A tool's saved settings, one key each, so adding a setting later never
/// makes older saved values unreadable.
public struct ToolDefaults: @unchecked Sendable {
    private let defaults: UserDefaults
    private let prefix: String

    public init(_ toolID: String, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        prefix = toolID + "."
    }

    public func bool(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: prefix + key) as? Bool ?? value
    }

    public func double(_ key: String, default value: Double) -> Double {
        defaults.object(forKey: prefix + key) as? Double ?? value
    }

    public func int(_ key: String, default value: Int) -> Int {
        defaults.object(forKey: prefix + key) as? Int ?? value
    }

    public func string(_ key: String) -> String? {
        defaults.string(forKey: prefix + key)
    }

    public func set(_ value: Any?, _ key: String) {
        defaults.set(value, forKey: prefix + key)
    }

    /// For lists and other structured values.
    public func decode<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = defaults.data(forKey: prefix + key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    public func encode<T: Encodable>(_ value: T, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: prefix + key)
    }
}
