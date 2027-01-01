# SwiftUI Example

A small movie browser built with AsyncSwiftyNetworking, for iOS 16 and later.

## Running it

Open `SwiftUIExample.xcodeproj` in Xcode 16 or later, choose a simulator and run. You don't need an account: the app starts with invented demo movies from `DemoData/movies.json`.

To run on a device, choose your own team under **Signing & Capabilities**.

## What it shows

| Feature | Where |
|---|---|
| One client for the app, registered with dependency injection | `Networking/DI.swift` |
| A token sent only to the API's own host, and kept in the Keychain | `Networking/DI.swift`, `Networking/DataSource.swift` |
| Demo responses through `URLSessionProtocol`, as in tests | `Networking/DemoSession.swift` |
| Paging, and a search that cancels the previous one | `ViewModels/MovieListViewModel.swift` |
| Loading, error and content states with `NetworkDataView` | `Views/MovieDetailView.swift` |

To see the error state, turn on **Settings → Simulate No Connection**, then search or open a movie.

## Live data (optional)

1. Create a free [TMDB](https://www.themoviedb.org) account and copy your **API Read Access Token** from *Settings → API*.
2. In the app, open **Settings**, paste the token and tap **Use TMDB**.

The app keeps the token in the Keychain. Never put it in source files or in the Xcode project.

This product uses the TMDB API but is not endorsed or certified by TMDB.

## Changing the project

The Xcode project is generated from `project.yml`. After adding, removing or renaming files, run `xcodegen generate` in this folder.
