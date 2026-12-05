import XCTest
import Combine
@testable import AsyncSwiftyNetworking

/// Regression tests for issue #27: SwiftUI observes `@HiltViewModel`'s container, so the
/// container must announce every change of the view model it holds.
@MainActor
final class HiltViewModelTests: XCTestCase {

    private final class CounterViewModel: ObservableObject {
        @Published var count = 0
    }

    private final class DefaultCounter: ObservableObject, DefaultInitializable {
        @Published var count = 0
        init() {}
    }

    func testContainerForwardsViewModelChanges() {
        let key = "hilt-test-\(UUID().uuidString)"
        defer { DI.shared.clearViewModel(key: key) }
        let container = HiltViewModel<CounterViewModel>.Container(key: key) { CounterViewModel() }

        var notifications = 0
        let subscription = container.objectWillChange.sink { _ in notifications += 1 }
        defer { subscription.cancel() }

        container.viewModel.count += 1
        container.viewModel.count += 1

        XCTAssertEqual(notifications, 2, "views using @HiltViewModel would not re-render")
    }

    func testContainerUsesTheCachedViewModel() {
        let key = "hilt-test-\(UUID().uuidString)"
        defer { DI.shared.clearViewModel(key: key) }
        let first = HiltViewModel<CounterViewModel>.Container(key: key) { CounterViewModel() }
        let second = HiltViewModel<CounterViewModel>.Container(key: key) { CounterViewModel() }

        XCTAssertTrue(first.viewModel === second.viewModel)

        var notifications = 0
        let subscription = second.objectWillChange.sink { _ in notifications += 1 }
        defer { subscription.cancel() }
        first.viewModel.count = 5
        XCTAssertEqual(notifications, 1)
    }

    // MARK: - The property wrapper (#103)
    //
    // Outside a view, `@StateObject` creates its object each time it's read, so these run the
    // wrapper's initialisers and accessors without rendering. Each read resolves through
    // `DI.shared`'s view-model cache, which is what's checked.

    func testWrapperFromTypeUsesTheCachedViewModel() {
        let key = String(describing: DefaultCounter.self)
        defer { DI.shared.clearViewModel(key: key) }

        let wrapper = HiltViewModel(DefaultCounter.self)

        XCTAssertTrue(wrapper.wrappedValue === DI.shared.viewModel(DefaultCounter.self) { DefaultCounter() })
    }

    func testWrapperWithFactoryUsesTheCachedViewModel() {
        let key = String(describing: CounterViewModel.self)
        defer { DI.shared.clearViewModel(key: key) }

        let wrapper = HiltViewModel(CounterViewModel.self) { CounterViewModel() }

        XCTAssertTrue(wrapper.wrappedValue === wrapper.wrappedValue)
        XCTAssertTrue(wrapper.wrappedValue === DI.shared.viewModel(CounterViewModel.self) { CounterViewModel() })
    }

    func testWrapperWithKeyGivesBindingsToTheViewModel() {
        let key = "hilt-test-\(UUID().uuidString)"
        defer { DI.shared.clearViewModel(key: key) }

        let wrapper = HiltViewModel(key: key) { CounterViewModel() }
        wrapper.projectedValue.count.wrappedValue = 3

        XCTAssertEqual(wrapper.wrappedValue.count, 3)
    }

    func testContainerFromFactoryForwardsViewModelChanges() {
        let key = String(describing: CounterViewModel.self)
        defer { DI.shared.clearViewModel(key: key) }
        let container = HiltViewModel<CounterViewModel>.Container { CounterViewModel() }

        var notifications = 0
        let subscription = container.objectWillChange.sink { _ in notifications += 1 }
        defer { subscription.cancel() }
        container.viewModel.count += 1

        XCTAssertEqual(notifications, 1)
    }
}
