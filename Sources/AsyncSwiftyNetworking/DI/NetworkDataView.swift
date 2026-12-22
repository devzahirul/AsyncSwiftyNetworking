import SwiftUI

/// A SwiftUI view that handles loading, error, and content states automatically
/// Works with GenericNetworkViewModel<T>
public struct NetworkDataView<T: HTTPResponseDecodable, Content: View>: View {

    @ObservedObject private var viewModel: GenericNetworkViewModel<T>
    private let content: (T) -> Content
    private let onAction: ((RecoveryAction) -> Void)?

    /// Initialize with a ViewModel and content builder
    /// - Parameters:
    ///   - viewModel: The GenericNetworkViewModel to observe
    ///   - content: A view builder that takes the loaded data
    public init(
        _ viewModel: GenericNetworkViewModel<T>,
        @ViewBuilder content: @escaping (T) -> Content
    ) {
        self.viewModel = viewModel
        self.content = content
        self.onAction = nil
    }

    /// Creates a view whose error state also offers "Sign In" and "Contact Support" when they
    /// fit the error. "Try Again" always reloads; the other actions are passed to `onAction`.
    public init(
        _ viewModel: GenericNetworkViewModel<T>,
        onAction: @escaping (RecoveryAction) -> Void,
        @ViewBuilder content: @escaping (T) -> Content
    ) {
        self.viewModel = viewModel
        self.content = content
        self.onAction = onAction
    }

    public var body: some View {
        Group {
            if viewModel.isLoading && viewModel.data == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = viewModel.error {
                ReloadingErrorView(error: error, onAction: onAction) {
                    Task { await viewModel.load() }
                }
            } else if let data = viewModel.data {
                content(data)
            } else {
                Color.clear
            }
        }
        .task {
            if viewModel.data == nil {
                await viewModel.load()
            }
        }
    }
}

// MARK: - List View

/// A SwiftUI view for lists that handles loading, error, and content states
public struct NetworkListDataView<T: Decodable & Identifiable, Row: View>: View {

    @ObservedObject private var viewModel: GenericListViewModel<T>
    private let row: (T) -> Row
    private let onAction: ((RecoveryAction) -> Void)?

    public init(
        _ viewModel: GenericListViewModel<T>,
        @ViewBuilder row: @escaping (T) -> Row
    ) {
        self.viewModel = viewModel
        self.row = row
        self.onAction = nil
    }

    /// Creates a view whose error state also offers "Sign In" and "Contact Support" when they
    /// fit the error. "Try Again" always reloads; the other actions are passed to `onAction`.
    public init(
        _ viewModel: GenericListViewModel<T>,
        onAction: @escaping (RecoveryAction) -> Void,
        @ViewBuilder row: @escaping (T) -> Row
    ) {
        self.viewModel = viewModel
        self.row = row
        self.onAction = onAction
    }

    public var body: some View {
        Group {
            if viewModel.isLoading && viewModel.items.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = viewModel.error, viewModel.items.isEmpty {
                ReloadingErrorView(error: error, onAction: onAction) {
                    Task { await viewModel.load() }
                }
            } else {
                List {
                    ForEach(viewModel.items) { item in
                        row(item)
                    }
                }
                .refreshable {
                    await viewModel.refresh()
                }
            }
        }
        .task {
            if viewModel.items.isEmpty {
                await viewModel.load()
            }
        }
    }
}

// MARK: - Error View

/// Shows an error's message, with a button for what the user can do about it.
public struct NetworkErrorView: View {
    let error: NetworkError
    private let handlesEveryAction: Bool
    private let perform: (RecoveryAction) -> Void

    /// Creates an error view that can only retry. Its button is always "Try Again".
    public init(error: NetworkError, onRetry: @escaping () -> Void) {
        self.error = error
        self.handlesEveryAction = false
        self.perform = { _ in onRetry() }
    }

    /// Creates an error view whose button offers the error's own `recoveryAction` (`retry`,
    /// `reauthenticate` or `contactSupport`) and passes it to `onAction`.
    public init(error: NetworkError, onAction: @escaping (RecoveryAction) -> Void) {
        self.error = error
        self.handlesEveryAction = true
        self.perform = onAction
    }

    public var body: some View {
        VStack(spacing: 16) {
            Image(systemName: error.iconName)
                .font(.system(size: 48))
                .foregroundColor(.secondary)

            Text(error.userMessage)
                .font(.headline)
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)

            if let action = error.offeredAction(handlesEveryAction: handlesEveryAction),
               let title = action.buttonTitle {
                Button(title) { perform(action) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The error state of the data views: a retry reloads, and other actions go to `onAction`.
private struct ReloadingErrorView: View {
    let error: NetworkError
    let onAction: ((RecoveryAction) -> Void)?
    let reload: () -> Void

    var body: some View {
        if let onAction {
            NetworkErrorView(error: error, onAction: { action in
                if action == .retry {
                    reload()
                } else {
                    onAction(action)
                }
            })
        } else {
            NetworkErrorView(error: error, onRetry: reload)
        }
    }
}
