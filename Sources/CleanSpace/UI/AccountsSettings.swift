import SwiftUI

/// Settings › Accounts: one Google sign-in for Gmail, Tasks and Drive.
struct AccountsSettings: View {
    @ObservedObject private var account = GoogleAccount.shared
    @State private var clientID = GoogleAccount.shared.clientID
    @State private var clientSecret = GoogleAccount.shared.clientSecret
    @State private var showSetup = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: 34)).foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Google account").font(.headline)
                        Text(statusText).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    switch account.status {
                    case .signedIn:
                        Button("Sign Out", role: .destructive) { account.signOut() }
                    case .signingIn:
                        ProgressView().controlSize(.small)
                        Button("Cancel") { account.signOut() }
                    case .notConfigured:
                        EmptyView()
                    default:
                        Button("Sign In with Google") { account.signIn() }.buttonStyle(.borderedProminent)
                    }
                }
                Text("Used by the Gmail, Google Tasks and Drive widgets. CleanSpace only reads your mail and Drive file names; it can check off and add tasks. Tokens stay in your Keychain.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                DisclosureGroup("OAuth client", isExpanded: Binding(get: { showSetup || account.status == .notConfigured },
                                                                   set: { showSetup = $0 })) {
                    TextField("Client ID", text: $clientID)
                        .onSubmit { account.clientID = clientID }
                    SecureField("Client secret", text: $clientSecret)
                        .onSubmit { account.clientSecret = clientSecret }
                    HStack {
                        Spacer()
                        Button("Save") {
                            account.clientID = clientID
                            account.clientSecret = clientSecret
                        }
                        .disabled(clientID == account.clientID && clientSecret == account.clientSecret)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("One-time setup in Google Cloud Console:").bold()
                        Text("1. Create a project, then enable the Gmail, Google Tasks and Google Drive APIs.")
                        Text("2. OAuth consent screen: External, add your own address as a test user.")
                        Text("3. Credentials › Create OAuth client ID › Desktop app. Paste its ID and secret here.")
                        Link("Open Google Cloud Console", destination: URL(string: "https://console.cloud.google.com/apis/credentials")!)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var statusText: String {
        switch account.status {
        case .notConfigured: "Add an OAuth client below to connect."
        case .signedOut: "Not signed in."
        case .signingIn: "Finish signing in in your browser…"
        case .signedIn(let email): "Signed in as \(email)"
        case .failed(let message): message
        }
    }
}
