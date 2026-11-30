import Foundation

/// Dependency Injection Container
/// Provides registration and resolution of dependencies with ViewModel caching
public final class DI: @unchecked Sendable {

    /// Shared singleton instance
    public static let shared = DI()

    // MARK: - Storage

    private var factories: [String: () -> Any] = [:]
    private var singletons: [String: Any] = [:]
    private var viewModels: [String: AnyObject] = [:]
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

    /// Internal so tests can use an isolated container. Apps use `DI.shared`.
    init() {}

    // MARK: - Configuration

    /// Configure the DI container
    public static func configure(_ configure: (DI) -> Void) {
        configure(shared)
    }

    // MARK: - Registration

    /// Register a factory that creates a new instance each time
    public func register<T>(_ type: T.Type, factory: @escaping () -> T) {
        lock.lock()
        defer { lock.unlock() }
        factories[key(for: type)] = factory
    }

    /// Register a singleton instance
    public func registerSingleton<T>(_ type: T.Type, instance: T) {
        lock.lock()
        defer { lock.unlock() }
        singletons[key(for: type)] = instance
    }

    // MARK: - Resolution
    //
    // Factories are always called *outside* the lock. `NSLock` is not recursive, so calling a
    // factory while holding it deadlocked as soon as the factory resolved a dependency of its
    // own (the usual constructor-injection pattern).

    /// Resolve a dependency
    public func resolve<T>(_ type: T.Type) -> T {
        guard let instance = tryResolve(type) else {
            fatalError("[\(type)] not registered in DI container")
        }
        return instance
    }

    /// Try to resolve, returns nil if not registered
    public func tryResolve<T>(_ type: T.Type) -> T? {
        let key = key(for: type)

        lock.lock()
        let singleton = singletons[key]
        let factory = factories[key]
        lock.unlock()

        if let instance = singleton as? T {
            return instance
        }
        guard let factory else {
            return nil
        }
        return withCycleCheck(key) { factory() } as? T
    }

    // MARK: - ViewModel Store

    /// Get or create a ViewModel by type (cached)
    public func viewModel<VM: ObservableObject>(_ type: VM.Type, factory: () -> VM) -> VM {
        cachedViewModel(forKey: String(describing: type), factory: factory)
    }

    /// Get or create a ViewModel by custom key (cached)
    public func viewModel<VM: ObservableObject>(key: String, factory: () -> VM) -> VM {
        cachedViewModel(forKey: key, factory: factory)
    }

    private func cachedViewModel<VM: ObservableObject>(forKey key: String, factory: () -> VM) -> VM {
        lock.lock()
        if let existing = viewModels[key] as? VM {
            lock.unlock()
            return existing
        }
        lock.unlock()

        // Create outside the lock so the factory can resolve its dependencies.
        let created = withCycleCheck("viewModel:" + key) { factory() }

        lock.lock()
        defer { lock.unlock() }
        // Another thread may have stored one while this one was being created.
        if let existing = viewModels[key] as? VM {
            return existing
        }
        viewModels[key] = created
        return created
    }

    /// Clear all cached ViewModels
    public func clearViewModels() {
        lock.lock()
        defer { lock.unlock() }
        viewModels.removeAll()
    }

    /// Clear a specific ViewModel by key
    public func clearViewModel(key: String) {
        lock.lock()
        defer { lock.unlock() }
        viewModels.removeValue(forKey: key)
    }

    /// Clear ViewModels matching a prefix (useful for navigation cleanup)
    /// - Parameter prefix: Only ViewModels with keys starting with this prefix will be removed
    public func clearViewModels(withPrefix prefix: String) {
        lock.lock()
        defer { lock.unlock() }
        viewModels = viewModels.filter { !$0.key.hasPrefix(prefix) }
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

    private func key<T>(for type: T.Type) -> String {
        String(describing: type)
    }

    private static let resolutionStackKey = "AsyncSwiftyNetworking.DI.resolutionStack"

    /// Runs `body` while recording `key` as being resolved on the current thread, and stops
    /// with a clear message if the same key is already being resolved (a dependency cycle).
    /// Factories are synchronous, so one resolution chain always runs on a single thread.
    private func withCycleCheck<R>(_ key: String, _ body: () -> R) -> R {
        let threadStorage = Thread.current.threadDictionary
        let stack = threadStorage[Self.resolutionStackKey] as? [String] ?? []
        if stack.contains(key) {
            let cycle = (stack.drop { $0 != key } + [key]).joined(separator: " -> ")
            fatalError("Circular dependency in DI container: \(cycle)")
        }
        threadStorage[Self.resolutionStackKey] = stack + [key]
        defer { threadStorage[Self.resolutionStackKey] = stack.isEmpty ? nil : stack }
        return body()
    }
}

// MARK: - TokenProvider Protocol

/// Protocol for providing authentication tokens
public protocol TokenProvider: Sendable {
    /// The current access token, if available
    var accessToken: String? { get }
}
