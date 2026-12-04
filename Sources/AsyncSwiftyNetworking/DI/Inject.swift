import Foundation

/// Property wrapper for dependency injection
/// Usage: @Inject var service: MyService
@propertyWrapper
public struct Inject<T> {

    private var resolved: T?
    private let type: T.Type

    public init() {
        self.type = T.self
    }

    public var wrappedValue: T {
        mutating get {
            if let resolved {
                return resolved
            }
            // `resolve` stops the app with a clear message if `T` isn't registered.
            let value = DI.shared.resolve(type)
            resolved = value
            return value
        }
    }
}
