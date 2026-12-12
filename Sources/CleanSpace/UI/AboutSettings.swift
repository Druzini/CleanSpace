import SwiftUI

struct AboutSettings: View {
    @ObservedObject private var library = PhotoLibrary.shared

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "Version \(info?["CFBundleShortVersionString"] as? String ?? "–") (\(info?["CFBundleVersion"] as? String ?? "–"))"
    }

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
                    Text("CleanSpace").font(.system(size: 24, weight: .bold))
                    Text(Self.version).foregroundStyle(.secondary).textSelection(.enabled)
                    Text("Free and open source, under the GPL-3.0 license.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            Section("Weather") {
                Link("Forecasts by Open-Meteo", destination: URL(string: "https://open-meteo.com")!)
            }
            if !credited.isEmpty {
                Section("Photographs") {
                    ForEach(credited) { photo in
                        if let credit = photo.credit, let url = photo.unsplashURL { Link(credit, destination: url) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var credited: [LibraryPhoto] {
        library.photos.filter { $0.unsplashID != nil }.sorted { ($0.photographer ?? "") < ($1.photographer ?? "") }
    }
}
