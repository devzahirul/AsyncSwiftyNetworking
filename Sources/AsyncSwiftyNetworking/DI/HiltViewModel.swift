import Combine
import SwiftUI

/// Property wrapper for ViewModel injection with caching
/// Like Android's `by viewModels()` - returns cached instance if exists
@propertyWrapper
public struct HiltViewModel<VM: ObservableObject>: DynamicProperty {

    @StateObject private var container: Container

    /// Initialize with type - factory creates instance with default init
    public init(_ type: VM.Type) where VM: DefaultInitializable {
        _container = StateObject(wrappedValue: Container(factory: { VM() }))
    }

    /// Initialize with custom factory
    public init(_ type: VM.Type, factory: @escaping () -> VM) {
        _container = StateObject(wrappedValue: Container(factory: factory))
    }

    /// Initialize with key for parameter-based VMs
    public init(key: String, factory: @escaping () -> VM) {
        _container = StateObject(wrappedValue: Container(key: key, factory: factory))
    }

    public var wrappedValue: VM {
        container.viewModel
    }

    public var projectedValue: ObservedObject<VM>.Wrapper {
        ObservedObject(wrappedValue: container.viewModel).projectedValue
    }

    // MARK: - Container

    /// Holds the cached view model for the wrapper's `@StateObject`.
    ///
    /// SwiftUI only watches this container, so it re-sends every change notification from the
    /// view model. Without that, views reading the view model through `@HiltViewModel` never
    /// re-rendered when its `@Published` properties changed.
    final class Container: ObservableObject {
        let viewModel: VM
        private var forwarding: AnyCancellable?

        init(factory: @escaping () -> VM) {
            let type = VM.self
            self.viewModel = DI.shared.viewModel(type, factory: factory)
            forwardChanges()
        }

        init(key: String, factory: @escaping () -> VM) {
            self.viewModel = DI.shared.viewModel(key: key, factory: factory)
            forwardChanges()
        }

        private func forwardChanges() {
            forwarding = viewModel.objectWillChange.sink { [weak self] _ in
                self?.objectWillChange.send()
            }
        }
    }
}

// MARK: - Protocol for default initialization

/// Protocol for ViewModels that can be created with no arguments
/// Marked @MainActor for ViewModels since they typically run on main thread
@MainActor
public protocol DefaultInitializable {
    init()
}
