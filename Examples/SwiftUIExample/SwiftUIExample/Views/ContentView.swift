import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var source: DataSource

    var body: some View {
        TabView {
            MovieListView()
                // A new identity, so the list loads again after switching the data source.
                .id(source.isLive)
                .tabItem { Label("Movies", systemImage: "film") }
            FavoritesView()
                .tabItem { Label("Favorites", systemImage: "heart") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}
