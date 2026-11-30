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
}
