import AppKit
import SwiftUI

/// The wallpaper library as a grid of previews with each photographer's credit.
/// Picking one sets it as the style's wallpaper.
struct PhotoGallery: View {
    /// The chosen photo's file path (the style's `customWallpaperPath`).
    @Binding var selectedPath: String?
    @ObservedObject var library: PhotoLibrary = .shared
    var columns = 4
    /// Makes a gradient from the photo's colors (shown when the photo is analysed).
    var useColors: ((PhotoAnalysis) -> Void)? = nil
    @State private var importing = false
    @State private var lastImport: PhotoLibrary.ImportResult?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if library.photos.isEmpty {
                Text("No photos yet. Import a folder of pictures to use them as wallpapers.")
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 12) {
                    ForEach(library.photos) { photo in tile(photo) }
                }
            }
            HStack {
                Button(importing ? "Importing…" : "Import Folder…") { chooseFolder() }
                    .disabled(importing)
                if let r = lastImport {
                    Text(summary(r)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(library.photos.count) photos").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func tile(_ photo: LibraryPhoto) -> some View {
        let path = library.url(of: photo).path
        let selected = selectedPath == path
        return Button { selectedPath = path } label: {
            VStack(alignment: .leading, spacing: 4) {
                Color.clear
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .overlay {
                        if let image = PreviewImages.image(library.previewURL(of: photo)) {
                            Image(nsImage: image).resizable().scaledToFill()
                        } else {
                            Color.secondary.opacity(0.2)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 3 : 1)
                    }
                Text(photo.photographer ?? "Photo")
                    .font(.caption).lineLimit(1)
                    .foregroundStyle(selected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
        .help(photo.credit ?? "")
        .contextMenu {
            if let useColors, let analysis = library.analysis(of: photo) {
                Button("Use Its Colors as a Gradient") { useColors(analysis) }
                Divider()
            }
            if let url = photo.unsplashURL {
                Button("View on Unsplash") { NSWorkspace.shared.open(url) }
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([library.url(of: photo)]) }
            Divider()
            Button("Remove from Library", role: .destructive) {
                if selected { selectedPath = nil }
                library.remove(photo)
            }
        }
    }

    private func summary(_ r: PhotoLibrary.ImportResult) -> String {
        var parts = ["\(r.added) added"]
        if r.duplicates > 0 { parts.append("\(r.duplicates) already there") }
        if r.failed > 0 { parts.append("\(r.failed) unreadable") }
        return parts.joined(separator: ", ")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importing = true
        Task {
            lastImport = await library.importFolder(url)
            importing = false
        }
    }
}

/// Small preview JPEGs, read once.
@MainActor
enum PreviewImages {
    private static var images: [URL: NSImage] = [:]

    static func image(_ url: URL) -> NSImage? {
        if let cached = images[url] { return cached }
        guard let image = NSImage(contentsOf: url) else { return nil }
        images[url] = image
        return image
    }
}
