import XCTest
#if canImport(Combine)
import Combine
#endif
@testable import AsyncSwiftyNetworking

/// A cached view model for the overlap test.
private final class CachedScreen: ObservableObject {}

/// Regression tests for issue #26: factories must be able to resolve their own
/// dependencies. Each test uses its own container, so a deadlock fails only that test
/// instead of hanging every test that touches `DI.shared`.
final class DIResolutionTests: XCTestCase {

    private final class Storage {}
    private final class Repository {
        let storage: Storage
        init(storage: Storage) { self.storage = storage }
    }
    private final class Service {
        let repository: Repository
        init(repository: Repository) { self.repository = repository }
    }
    private final class ScreenViewModel: ObservableObject {
        let service: Service
        init(service: Service) { self.service = service }
    }

    /// Runs `work` on a background thread and fails if it hasn't finished within `timeout`.
    private func assertFinishes(
        within timeout: TimeInterval = 2,
        _ description: String,
        _ work: @escaping () -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let done = expectation(description: description)
        Thread.detachNewThread {
            work()
            done.fulfill()
        }
        let result = XCTWaiter().wait(for: [done], timeout: timeout)
        XCTAssertEqual(result, .completed, "\(description) did not finish (deadlock?)", file: file, line: line)
    }

    func testFactoryCanResolveAnotherFactory() {
        let container = DI()
        container.register(Storage.self) { Storage() }
        container.register(Repository.self) { Repository(storage: container.resolve(Storage.self)) }

        assertFinishes("nested factory resolution") {
            _ = container.resolve(Repository.self)
        }
    }

    func testFactoryCanResolveASingleton() {
        let container = DI()
        let storage = Storage()
        container.registerSingleton(Storage.self, instance: storage)
        container.register(Repository.self) { Repository(storage: container.resolve(Storage.self)) }

        var resolved: Repository?
        assertFinishes("factory resolving a singleton") {
            resolved = container.resolve(Repository.self)
        }
        XCTAssertTrue(resolved?.storage === storage)
    }

    func testThreeLevelDependencyChain() {
        let container = DI()
        container.register(Storage.self) { Storage() }
        container.register(Repository.self) { Repository(storage: container.resolve(Storage.self)) }
        container.register(Service.self) { Service(repository: container.resolve(Repository.self)) }

        assertFinishes("three-level chain") {
            _ = container.resolve(Service.self)
        }
    }

    func testTryResolveWithNestedFactory() {
        let container = DI()
        container.register(Storage.self) { Storage() }
        container.register(Repository.self) { Repository(storage: container.resolve(Storage.self)) }

        var resolved: Repository?
        assertFinishes("nested tryResolve") {
            resolved = container.tryResolve(Repository.self)
        }
        XCTAssertNotNil(resolved)
    }

    func testViewModelFactoryCanResolveDependencies() {
        let container = DI()
        container.register(Storage.self) { Storage() }
        container.register(Repository.self) { Repository(storage: container.resolve(Storage.self)) }
        container.register(Service.self) { Service(repository: container.resolve(Repository.self)) }

        assertFinishes("view model factory resolving dependencies") {
            _ = container.viewModel(ScreenViewModel.self) { ScreenViewModel(service: container.resolve(Service.self)) }
            _ = container.viewModel(key: "screen-1") { ScreenViewModel(service: container.resolve(Service.self)) }
        }
    }

    func testViewModelIsCreatedOnceForConcurrentCallers() {
        let container = DI()
        container.register(Storage.self) { Storage() }
        container.register(Repository.self) { Repository(storage: container.resolve(Storage.self)) }
        container.register(Service.self) { Service(repository: container.resolve(Repository.self)) }

        let lock = NSLock()
        var instances: [ObjectIdentifier] = []
        assertFinishes("concurrent view model creation") {
            DispatchQueue.concurrentPerform(iterations: 32) { _ in
                let vm = container.viewModel(key: "shared") { ScreenViewModel(service: container.resolve(Service.self)) }
                lock.lock()
                instances.append(ObjectIdentifier(vm))
                lock.unlock()
            }
        }
        XCTAssertEqual(instances.count, 32)
        XCTAssertEqual(Set(instances).count, 1, "Every caller should get the same cached instance")
    }

    func testFactoriesStillCreateNewInstances() {
        let container = DI()
        container.register(Storage.self) { Storage() }
        XCTAssertFalse(container.resolve(Storage.self) === container.resolve(Storage.self))
    }

    /// Regression test for the race the Thread Sanitizer CI job found in the generic services'
    /// lazily resolved client (issue #24): concurrent callers must all get one instance, even
    /// though the container's factory makes a new one on each call.
    func testLazyNetworkClientIsResolvedOnceForConcurrentCallers() {
        let container = DI()
        container.register(URLSessionNetworkClient.self) { URLSessionNetworkClient(session: MockURLSession()) }
        let lazy = LazyNetworkClient(container: container)
        let lock = NSLock()
        var instances: [ObjectIdentifier] = []
        DispatchQueue.concurrentPerform(iterations: 32) { _ in
            guard case .urlSession(let client) = try? lazy.get() else {
                XCTFail("expected the container's client")
                return
            }
            lock.lock()
            instances.append(ObjectIdentifier(client))
            lock.unlock()
        }
        XCTAssertEqual(instances.count, 32)
        XCTAssertEqual(Set(instances).count, 1)
    }

    // MARK: - Overlapping first resolutions, made deterministic
    //
    // The stress tests above reach the "another thread stored one meanwhile" branches only when
    // the threads happen to interleave that way, so coverage of those branches depended on timing
    // and once failed the 100% gate on main. Here the factory, which runs outside the lock,
    // completes a second resolution on another thread before returning. A real Thread, not
    // DispatchQueue.sync: sync can run the block on the calling thread, where the DI cycle check
    // would see the same type being resolved twice.

    private func onAnotherThread(_ body: @escaping () -> Void) {
        let done = DispatchSemaphore(value: 0)
        Thread {
            body()
            done.signal()
        }.start()
        done.wait()
    }

    func testLazyNetworkClientKeepsTheClientStoredWhileItWasResolving() throws {
        let container = DI()
        let lazy = LazyNetworkClient(container: container)
        var created: [URLSessionNetworkClient] = []
        container.register(URLSessionNetworkClient.self) {
            let client = URLSessionNetworkClient(session: MockURLSession())
            created.append(client)
            if created.count == 1 {
                // While the first resolution is still running, another one stores its client.
                self.onAnotherThread { _ = try? lazy.get() }
            }
            return client
        }

        guard case .urlSession(let result) = try lazy.get(), case .urlSession(let later) = try lazy.get() else {
            return XCTFail("expected the container's client")
        }

        XCTAssertEqual(created.count, 2)
        XCTAssertTrue(result === created[1], "the client stored first wins")
        XCTAssertTrue(later === created[1])
    }

    func testViewModelStoredWhileItWasBeingCreatedIsReturned() {
        let container = DI()
        let storedMeanwhile = CachedScreen()
        var calls = 0

        let result = container.viewModel(key: "screen") { () -> CachedScreen in
            calls += 1
            if calls == 1 {
                // While this view model is being created, another thread caches one for the key.
                self.onAnotherThread { _ = container.viewModel(key: "screen") { storedMeanwhile } }
            }
            return CachedScreen()
        }

        XCTAssertTrue(result === storedMeanwhile, "the view model cached first wins")
        XCTAssertTrue(container.viewModel(key: "screen") { CachedScreen() } === storedMeanwhile)
        XCTAssertEqual(calls, 1)
    }

    /// Regression test for issue #24. Mostly useful under the Thread Sanitizer CI job, which
    /// reports the race these accesses had before they took the container's lock.
    func testConfigurationPropertiesAreSafeToUseConcurrently() {
        let container = DI()
        DispatchQueue.concurrentPerform(iterations: 200) { index in
            if index.isMultiple(of: 2) {
                container.baseURL = "https://api\(index).test.com"
                container.tokenStorage = MockTokenStorage()
            } else {
                _ = container.baseURL
                _ = container.tokenStorage
            }
        }
        XCTAssertTrue(container.baseURL.hasPrefix("https://api"))
    }

    func testUnregisteredTypeResolvesToNil() {
        let container = DI()
        XCTAssertNil(container.tryResolve(Storage.self))
    }
}
