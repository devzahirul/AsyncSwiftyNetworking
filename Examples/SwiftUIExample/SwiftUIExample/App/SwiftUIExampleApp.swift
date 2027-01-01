import SwiftUI

@main
struct SwiftUIExampleApp: App {
    @StateObject private var source: DataSource
    @StateObject private var favorites = FavoritesStore()

    init() {
        _source = StateObject(wrappedValue: AppDI.configure())
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(source)
                .environmentObject(favorites)
        }
    }
}
