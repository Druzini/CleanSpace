import SwiftUI
import UniformTypeIdentifiers

/// Settings › Accounts: one Google sign-in for Gmail, Tasks and Drive.
struct AccountsSettings: View {
    @ObservedObject private var account = GoogleAccount.shared
    @State private var clientID = GoogleAccount.shared.clientID
    @State private var clientSecret = GoogleAccount.shared.clientSecret
    @State private var showSetup = false
    @State private var importing = false
    @State private var importError: String?

    var body: some View {
        Form {
            SettingsPaneHeader(pane: .account)
            Section {
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(LinearGradient(colors: [Color(white: 0.78), Color(white: 0.6)], startPoint: .top, endPoint: .bottom))
                        if case .signedIn(let email) = account.status {
                            Text(String(email.prefix(1)).uppercased()).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                        } else {
                            Image(systemName: "person.fill").font(.system(size: 20)).foregroundStyle(.white)
                        }
                    }
                    .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(accountTitle).font(.system(size: 13, weight: .semibold))
                        Text(statusText).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    switch account.status {
                    case .signedIn:
                        Button("Sign Out…") { account.signOut() }
                    case .signingIn:
                        ProgressView().controlSize(.small)
                        Button("Cancel") { account.signOut() }
                    case .notConfigured:
                        EmptyView()
                    default:
                        Button("Sign In…") { account.signIn() }.buttonStyle(.borderedProminent)
                    }
                }
                .padding(.vertical, 4)
            }

            Section {
                serviceRow(.gmail, "Gmail", "Unread mail in your Primary inbox")
                serviceRow(.googleCalendar, "Google Calendar", "Through the Calendar app on your Mac")
                serviceRow(.googleTasks, "Google Tasks", "Check off and add tasks")
                serviceRow(.googleDrive, "Google Drive", "Recent files and storage")
            } header: {
                Text("Used on your desktop")
            } footer: {
                Text("CleanSpace only reads your mail and Drive file names, and can check off and add tasks. Your sign-in stays in the Keychain.")
            }

            Section {
                DisclosureGroup(GoogleAccount.bundled == nil ? "OAuth client" : "Advanced: use a different OAuth client", isExpanded: Binding(get: { showSetup || account.status == .notConfigured },
                                                                   set: { showSetup = $0 })) {
                    TextField("Client ID", text: $clientID)
                        .onSubmit { account.clientID = clientID }
                    SecureField("Client secret", text: $clientSecret)
                        .onSubmit { account.clientSecret = clientSecret }
                    HStack {
                        Button("Import JSON…") { importing = true }
                            .help("The client_secret JSON you downloaded from Google Cloud Console")
                        if let importError { Text(importError).font(.caption).foregroundStyle(.red) }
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
                        Text("3. Credentials › Create OAuth client ID › Desktop app. Download its JSON and choose Import JSON…, or paste the ID and secret.")
                        Link("Open Google Cloud Console", destination: URL(string: "https://console.cloud.google.com/apis/credentials")!)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            importError = nil
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let client = try GoogleAccount.client(fromJSON: Data(contentsOf: url))
                account.clientID = client.id
                account.clientSecret = client.secret
                clientID = client.id
                clientSecret = client.secret
            } catch {
                importError = error.localizedDescription
            }
        }
    }

    private var accountTitle: String {
        if case .signedIn(let email) = account.status { return email }
        return "Google Account"
    }

    private func serviceRow(_ brand: AppBrand, _ name: String, _ detail: String) -> some View {
        HStack(spacing: 10) {
            AppLogo(brand: brand, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            if brand == .googleCalendar {
                Button("Open Internet Accounts") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension")!)
                }
                .controlSize(.small)
            } else if account.isSignedIn {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
    }

    private var statusText: String {
        switch account.status {
        case .notConfigured: "Add an OAuth client below to connect."
        case .signedOut: "Not signed in."
        case .signingIn: "Finish signing in in your browser…"
        case .signedIn: "Signed in with Google"
        case .failed(let message): message
        }
    }
}
