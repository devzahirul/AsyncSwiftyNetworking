import XCTest
@testable import AsyncSwiftyNetworking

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
        let di = DI()
        di.register(Storage.self) { Storage() }
        di.register(Repository.self) { Repository(storage: di.resolve(Storage.self)) }

        assertFinishes("nested factory resolution") {
            _ = di.resolve(Repository.self)
        }
    }

    func testFactoryCanResolveASingleton() {
        let di = DI()
        let storage = Storage()
        di.registerSingleton(Storage.self, instance: storage)
        di.register(Repository.self) { Repository(storage: di.resolve(Storage.self)) }

        var resolved: Repository?
        assertFinishes("factory resolving a singleton") {
            resolved = di.resolve(Repository.self)
        }
        XCTAssertTrue(resolved?.storage === storage)
    }

    func testThreeLevelDependencyChain() {
        let di = DI()
        di.register(Storage.self) { Storage() }
        di.register(Repository.self) { Repository(storage: di.resolve(Storage.self)) }
        di.register(Service.self) { Service(repository: di.resolve(Repository.self)) }

        assertFinishes("three-level chain") {
            _ = di.resolve(Service.self)
        }
    }

    func testTryResolveWithNestedFactory() {
        let di = DI()
        di.register(Storage.self) { Storage() }
        di.register(Repository.self) { Repository(storage: di.resolve(Storage.self)) }

        var resolved: Repository?
        assertFinishes("nested tryResolve") {
            resolved = di.tryResolve(Repository.self)
        }
        XCTAssertNotNil(resolved)
    }

    func testViewModelFactoryCanResolveDependencies() {
        let di = DI()
        di.register(Storage.self) { Storage() }
        di.register(Repository.self) { Repository(storage: di.resolve(Storage.self)) }
        di.register(Service.self) { Service(repository: di.resolve(Repository.self)) }

        assertFinishes("view model factory resolving dependencies") {
            _ = di.viewModel(ScreenViewModel.self) { ScreenViewModel(service: di.resolve(Service.self)) }
            _ = di.viewModel(key: "screen-1") { ScreenViewModel(service: di.resolve(Service.self)) }
        }
    }

    func testViewModelIsCreatedOnceForConcurrentCallers() {
        let di = DI()
        di.register(Storage.self) { Storage() }
        di.register(Repository.self) { Repository(storage: di.resolve(Storage.self)) }
        di.register(Service.self) { Service(repository: di.resolve(Repository.self)) }

        let lock = NSLock()
        var instances: [ObjectIdentifier] = []
        assertFinishes("concurrent view model creation") {
            DispatchQueue.concurrentPerform(iterations: 32) { _ in
                let vm = di.viewModel(key: "shared") { ScreenViewModel(service: di.resolve(Service.self)) }
                lock.lock()
                instances.append(ObjectIdentifier(vm))
                lock.unlock()
            }
        }
        XCTAssertEqual(instances.count, 32)
        XCTAssertEqual(Set(instances).count, 1, "Every caller should get the same cached instance")
    }

    func testFactoriesStillCreateNewInstances() {
        let di = DI()
        di.register(Storage.self) { Storage() }
        XCTAssertFalse(di.resolve(Storage.self) === di.resolve(Storage.self))
    }

    /// Regression test for the race the Thread Sanitizer CI job found in the generic services'
    /// lazily resolved client (issue #24): concurrent callers must all get one instance.
    func testLazyNetworkClientIsResolvedOnceForConcurrentCallers() {
        let lazy = LazyNetworkClient()
        let lock = NSLock()
        var instances: [ObjectIdentifier] = []
        DispatchQueue.concurrentPerform(iterations: 32) { _ in
            let client = lazy.get { URLSessionNetworkClient(session: MockURLSession()) }
            lock.lock()
            instances.append(ObjectIdentifier(client))
            lock.unlock()
        }
        XCTAssertEqual(instances.count, 32)
        XCTAssertEqual(Set(instances).count, 1)
    }

    func testUnregisteredTypeResolvesToNil() {
        let di = DI()
        XCTAssertNil(di.tryResolve(Storage.self))
    }
}
