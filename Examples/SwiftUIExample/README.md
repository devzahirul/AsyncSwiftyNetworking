# SwiftUI Example (TMDB)

A small iOS app that browses popular movies from [The Movie Database](https://www.themoviedb.org) using AsyncSwiftyNetworking.

## Running it

1. Create a free TMDB account and copy your **API Read Access Token** from
   *Settings → API*.
2. Open `SwiftUIExample.xcodeproj` in Xcode.
3. Choose **Product → Scheme → Edit Scheme… → Run → Arguments**, and under
   **Environment Variables** add:

   | Name | Value |
   |---|---|
   | `TMDB_BEARER_TOKEN` | your read access token |

4. Run the app.

## Keep the token out of git

- Leave the scheme **unshared** (the *Shared* checkbox in *Manage Schemes* off). Unshared schemes live in `xcuserdata/`, which is gitignored.
- Never paste the token into source files, `Info.plist` or a shared scheme.

If `TMDB_BEARER_TOKEN` is missing, the app prints a warning at launch and TMDB answers every request with 401.
