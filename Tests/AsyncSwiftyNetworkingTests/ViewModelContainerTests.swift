import Testing
import Foundation
import SwiftUI
@testable import AsyncSwiftyNetworking

/// The generic view models resolve their services from the container they're given (#88), and
/// report a missing registration as an error instead of stopping the app (#90).
@MainActor
@Suite("View models with a container of their own")
struct ViewModelContainerTests {

    private struct Signup: Encodable {
        let name: String
    }

    private func client() -> URLSessionNetworkClient {
        let session = MockURLSession()
        session.mockSuccess(TestUserResponse(id: 3, name: "Ada", email: nil))
        return URLSessionNetworkClient(baseURL: URL(string: "https://api.test.com")!, session: session)
    }

    @Test("GenericNetworkViewModel loads through its container's service")
    func networkViewModelUsesContainer() async {
        let container = DI()
        container.registerSingleton(URLSessionNetworkClient.self, instance: client())
        container.register(GenericNetworkService<TestUserResponse>.self) {
            GenericNetworkService(.get("/me"), container: container)
        }
        let viewModel = GenericNetworkViewModel<TestUserResponse>(container: container)

        await viewModel.load()

        #expect(viewModel.data?.id == 3)
        #expect(viewModel.error == nil)
    }

    @Test("GenericMutationViewModel runs through its container's service")
    func mutationViewModelUsesContainer() async {
        let container = DI()
        container.registerSingleton(URLSessionNetworkClient.self, instance: client())
        container.register(GenericMutationService<Signup, TestUserResponse>.self) {
            GenericMutationService(.post, "/signup", container: container)
        }
        let viewModel = GenericMutationViewModel<Signup, TestUserResponse>(container: container)

        let result = await viewModel.execute(Signup(name: "Ada"))

        #expect(viewModel.isSuccess)
        #expect(viewModel.response?.id == 3)
        guard case .success = result else {
            Issue.record("expected success, got \(String(describing: result))")
            return
        }
    }

    @Test("GenericMutationViewModel without a registered service shows an error instead of crashing")
    func mutationViewModelMissingService() async {
        let viewModel = GenericMutationViewModel<Signup, TestUserResponse>(container: DI())

        let result = await viewModel.execute(Signup(name: "Ada"))

        let expected = NetworkError.underlying(
            DIError.notRegistered(type: "GenericMutationService<Signup, TestUserResponse>").description
        )
        #expect(viewModel.error == expected)
        #expect(!viewModel.isSuccess)
        #expect(!viewModel.isLoading)
        #expect(result == .failure(expected))
    }

    @Test("The list view model reports a missing service as an error")
    func listViewModelMissingService() async {
        let viewModel = GenericListViewModel<TestUserResponse>(container: DI())

        await viewModel.load()

        #expect(viewModel.error == .underlying(DIError.notRegistered(type: "GenericListService<TestUserResponse>").description))
    }
}
