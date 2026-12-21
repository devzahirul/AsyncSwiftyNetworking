import Foundation

/// Dependency Injection Container
/// Provides registration and resolution of dependencies with ViewModel caching
public final class DI: @unchecked Sendable {

    /// Shared singleton instance
    public static let shared = DI()

    // MARK: - Storage

    // Keyed by the type itself, not its name: two types can share a name, such as `Profile`
    // in two modules (#98).
    private enum ViewModelKey: Hashable {
        case type(ObjectIdentifier)
        case string(String)
    }

    private struct ViewModelEntry {
        let instance: AnyObject
        let name: String
    }

    private var factories: [ObjectIdentifier: () throws -> Any] = [:]
    private var singletons: [ObjectIdentifier: Any] = [:]
    private var viewModels: [ViewModelKey: ViewModelEntry] = [:]
    private let lock = NSLock()

    // MARK: - Configuration

    private var _baseURL: String = ""
    private var _tokenProvider: TokenProvider?
    private var _tokenStorage: TokenStorage?

    // These are read from factories on any thread, so they share the container's lock.
    // Factories run outside the lock, so reading them there can't deadlock.

    public var baseURL: String {
        get { withLock { _baseURL } }
        set { withLock { _baseURL = newValue } }
    }

    public var tokenProvider: TokenProvider? {
        get { withLock { _tokenProvider } }
        set { withLock { _tokenProvider = newValue } }
    }

    public var tokenStorage: TokenStorage? {
        get { withLock { _tokenStorage } }
        set { withLock { _tokenStorage = newValue } }
    }

    private func withLock<R>(_ body: () -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    // MARK: - Initialization

    /// Creates an empty container.
    ///
    /// Apps usually use `DI.shared`. A container of your own keeps registrations apart, for
    /// example in tests that run in parallel: give it to a service or view model with their
    /// `container:` parameter.
    public init() {}

    // MARK: - Configuration

    /// Configure the DI container
    public static func configure(_ configure: (DI) -> Void) {
        configure(shared)
    }

    // MARK: - Registration

    /// Register a factory that creates a new instance each time.
    ///
    /// The factory may throw, for example by resolving its own dependencies with
    /// `resolveOrThrow(_:)`. Its errors reach whoever called `resolveOrThrow(_:)`.
    public func register<T>(_ type: T.Type, factory: @escaping () throws -> T) {
        lock.lock()
        defer { lock.unlock() }
        factories[ObjectIdentifier(type)] = factory
    }

    /// Register a singleton instance
    public func registerSingleton<T>(_ type: T.Type, instance: T) {
        lock.lock()
        defer { lock.unlock() }
        singletons[ObjectIdentifier(type)] = instance
    }

    // MARK: - Resolution
    //
    // Factories are always called *outside* the lock. `NSLock` is not recursive, so calling a
    // factory while holding it deadlocked as soon as the factory resolved a dependency of its
    // own (the usual constructor-injection pattern).

    /// Resolve a dependency.
    ///
    /// Stops the app if the type isn't registered or its dependencies form a cycle, since both
    /// are setup mistakes. Use `resolveOrThrow(_:)` to handle them instead.
    public func resolve<T>(_ type: T.Type) -> T {
        do {
            return try resolveOrThrow(type)
        } catch {
            fatalError(String(describing: error)) // coverage:ignore: stops the app after a setup mistake; tested through resolveOrThrow
        }
    }

    /// Try to resolve, returns nil if the type isn't registered.
    ///
    /// Any other failure (a dependency that isn't registered, a dependency cycle, or an error
    /// thrown by a factory) stops the app, as before. Use `resolveOrThrow(_:)` to handle them.
    public func tryResolve<T>(_ type: T.Type) -> T? {
        do {
            return try resolveOrThrow(type)
        } catch DIError.notRegistered where !isRegistered(type) {
            // `T` itself isn't registered. A missing dependency of a registered `T` is a setup
            // mistake, handled below. Checked by identity, not by the name in the error (#98).
            return nil
        } catch {
            fatalError(String(describing: error)) // coverage:ignore: stops the app after a setup mistake; tested through resolveOrThrow
        }
    }

    /// Resolves a dependency, throwing instead of stopping the app when it can't.
    ///
    /// - Throws: `DIError.notRegistered` if `type`, or a dependency resolved with this method,
    ///   isn't registered; `DIError.circularDependency` if resolving it needs itself; or any
    ///   error a factory throws.
    public func resolveOrThrow<T>(_ type: T.Type) throws -> T {
        let id = ObjectIdentifier(type)

        lock.lock()
        let singleton = singletons[id]
        let factory = factories[id]
        lock.unlock()

        if let instance = singleton as? T {
            return instance
        }
        guard let factory else {
            throw DIError.notRegistered(type: name(of: type))
        }
        let frame = ResolutionFrame(id: AnyHashable(id), name: name(of: type))
        let instance = try withCycleCheck(frame) { try factory() }
        guard let typed = instance as? T else {
            // Unreachable: `register` stores each factory under its own type.
            throw DIError.notRegistered(type: name(of: type)) // coverage:ignore: unreachable, see above
        }
        return typed
    }

    private func isRegistered<T>(_ type: T.Type) -> Bool {
        let id = ObjectIdentifier(type)
        lock.lock()
        defer { lock.unlock() }
        return singletons[id] != nil || factories[id] != nil
    }

    // MARK: - ViewModel Store

    /// Get or create a ViewModel by type (cached by type identity so same-named types stay apart)
    public func viewModel<VM: ObservableObject>(_ type: VM.Type, factory: () -> VM) -> VM {
        cachedViewModel(forKey: .type(ObjectIdentifier(type)), name: name(of: type), factory: factory)
    }

    /// Get or create a ViewModel by custom key (cached)
    public func viewModel<VM: ObservableObject>(key: String, factory: () -> VM) -> VM {
        cachedViewModel(forKey: .string(key), name: key, factory: factory)
    }

    private func cachedViewModel<VM: ObservableObject>(forKey key: ViewModelKey, name: String, factory: () -> VM) -> VM {
        lock.lock()
        if let existing = viewModels[key]?.instance as? VM {
            lock.unlock()
            return existing
        }
        lock.unlock()

        // Create outside the lock so the factory can resolve its dependencies.
        let created: VM
        do {
            created = try withCycleCheck(ResolutionFrame(id: AnyHashable(key), name: "viewModel:" + name)) {
                factory()
            }
        } catch {
            fatalError(String(describing: error)) // coverage:ignore: stops the app after a setup mistake; tested through resolveOrThrow
        }

        lock.lock()
        defer { lock.unlock() }
        // Another thread may have stored one while this one was being created.
        if let existing = viewModels[key]?.instance as? VM {
            return existing
        }
        viewModels[key] = ViewModelEntry(instance: created, name: name)
        return created
    }

    /// Clear all cached ViewModels
    public func clearViewModels() {
        lock.lock()
        defer { lock.unlock() }
        viewModels.removeAll()
    }

    /// Clear a cached ViewModel by exact type identity.
    public func clearViewModel<VM: ObservableObject>(_ type: VM.Type) {
        lock.lock()
        defer { lock.unlock() }
        viewModels.removeValue(forKey: .type(ObjectIdentifier(type)))
    }

    /// Clear cached ViewModels matching a key or bare type name.
    public func clearViewModel(key: String) {
        lock.lock()
        defer { lock.unlock() }
        viewModels = viewModels.filter { $0.value.name != key }
    }

    /// Clear ViewModels matching a prefix (useful for navigation cleanup)
    /// - Parameter prefix: Only ViewModels with keys or type names starting with this prefix will be removed
    public func clearViewModels(withPrefix prefix: String) {
        lock.lock()
        defer { lock.unlock() }
        viewModels = viewModels.filter { !$0.value.name.hasPrefix(prefix) }
    }

    // MARK: - Reset (for testing)

    /// Reset all registrations and caches
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        factories.removeAll()
        singletons.removeAll()
        viewModels.removeAll()
        _baseURL = ""
        _tokenProvider = nil
        _tokenStorage = nil
    }

    // MARK: - Helpers

    /// The type's name, for messages. Not unique: use `ObjectIdentifier` to tell types apart.
    private func name<T>(of type: T.Type) -> String {
        String(describing: type)
    }

    /// Something being resolved: compared by `id`, shown by `name`.
    private struct ResolutionFrame {
        let id: AnyHashable
        let name: String
    }

    private static let resolutionStackKey = "AsyncSwiftyNetworking.DI.resolutionStack"

    /// Runs `body` while recording `key` as being resolved on the current thread, and throws
    /// `DIError.circularDependency` if the same key is already being resolved.
    /// Factories are synchronous, so one resolution chain always runs on a single thread.
    private func withCycleCheck<R>(_ frame: ResolutionFrame, _ body: () throws -> R) throws -> R {
        let threadStorage = Thread.current.threadDictionary
        let stack = threadStorage[Self.resolutionStackKey] as? [ResolutionFrame] ?? []
        if stack.contains(where: { $0.id == frame.id }) {
            let cycle = stack.drop { $0.id != frame.id } + [frame]
            throw DIError.circularDependency(path: cycle.map(\.name))
        }
        threadStorage[Self.resolutionStackKey] = stack + [frame]
        defer { threadStorage[Self.resolutionStackKey] = stack.isEmpty ? nil : stack }
        return try body()
    }
}

// MARK: - DIError

/// Why the DI container couldn't resolve a dependency.
public enum DIError: Error, Equatable, Sendable, LocalizedError, CustomStringConvertible {
    /// Nothing is registered for this type.
    case notRegistered(type: String)
    /// Resolving a type needed itself, along this path of types.
    case circularDependency(path: [String])

    public var errorDescription: String? {
        description
    }

    public var description: String {
        switch self {
        case .notRegistered(let type):
            return "\(type) isn't registered in the DI container. Register it in DI.configure { ... } first."
        case .circularDependency(let path):
            return "Circular dependency in the DI container: \(path.joined(separator: " -> "))"
        }
    }
}

// MARK: - TokenProvider Protocol

/// Protocol for providing authentication tokens
public protocol TokenProvider: Sendable {
    /// The current access token, if available
    var accessToken: String? { get }
}
