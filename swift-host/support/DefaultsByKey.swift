import Foundation

/// What key-value coding gives on an iPhone, where a key names a stored value.
extension UserDefaults {
    public func value(forKey key: String) -> Any? { object(forKey: key) }
    public func setValue(_ value: Any?, forKey key: String) { set(value, forKey: key) }
}
