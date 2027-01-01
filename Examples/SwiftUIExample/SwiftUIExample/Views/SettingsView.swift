import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var source: DataSource
    @AppStorage(DemoSession.offlineKey) private var simulatesOffline = false
    @State private var token = ""
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            Form {
                if source.isLive {
                    Section {
                        LabeledContent("Movies", value: "TMDB")
                        Button("Remove Token", role: .destructive) { source.disconnect() }
                    } footer: {
                        Text("Removing the token goes back to the demo movies.")
                    }
                } else {
                    Section {
                        LabeledContent("Movies", value: "Demo data")
                        Toggle("Simulate No Connection", isOn: $simulatesOffline)
                    } footer: {
                        Text("With no connection, the next request fails and the app offers to try again.")
                    }
                    Section {
                        SecureField("API Read Access Token", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Use TMDB", action: connect)
                            .disabled(token.isEmpty)
                    } header: {
                        Text("Live data")
                    } footer: {
                        Text("Copy the token from your TMDB account, under Settings, API. It's kept in the Keychain.")
                    }
                }
                Section("About") {
                    Text("This product uses the TMDB API but is not endorsed or certified by TMDB.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .alert("Couldn't Save the Token", isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The Keychain didn't accept it. Try again.")
            }
        }
    }

    private func connect() {
        if source.connect(token: token) {
            token = ""
        } else {
            saveFailed = true
        }
    }
}
