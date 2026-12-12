import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

/// A photo in CleanSpace's wallpaper library.
struct LibraryPhoto: Codable, Identifiable, Hashable {
    /// Short content hash: the same picture always gets the same id.
    var id: String
    /// File name inside `photos/` (the original, untouched).
    var file: String
    var photographer: String?
    /// Unsplash photo id, when the file came from Unsplash.
    var unsplashID: String?
    var pixelWidth: Int
    var pixelHeight: Int
    var importedAt: Date

    var unsplashURL: URL? { unsplashID.flatMap { URL(string: "https://unsplash.com/photos/\($0)") } }
    var credit: String? { photographer.map { unsplashID == nil ? $0 : "\($0) on Unsplash" } }
}

/// The wallpaper photos CleanSpace owns, in `<data>/wallpapers/`:
/// `photos/` holds the originals, `previews/` small JPEGs for pickers, and
/// `library.json` the list with credits.
@MainActor
final class PhotoLibrary: ObservableObject {
    static let shared: PhotoLibrary = {
        let library = PhotoLibrary()
        library.isIndexSource = true
        return library
    }()

    @Published private(set) var photos: [LibraryPhoto] = [] { didSet { publishIndex() } }
    /// Analysis per photo id, in `analysis.json`. Filled in the background.
    @Published private(set) var analyses: [String: PhotoAnalysis] = [:] { didSet { publishIndex() } }
    private var analyzing = false
    let folder: URL

    init(folder: URL = AppEnvironment.dataDirectory().appendingPathComponent("wallpapers", isDirectory: true)) {
        self.folder = folder
        photos = Self.load(from: folder)
        analyses = Self.loadAnalyses(from: folder)
        publishIndex()
    }

    var photosFolder: URL { folder.appendingPathComponent("photos", isDirectory: true) }
    var previewsFolder: URL { folder.appendingPathComponent("previews", isDirectory: true) }
    private var indexURL: URL { folder.appendingPathComponent("library.json") }

    func url(of photo: LibraryPhoto) -> URL { photosFolder.appendingPathComponent(photo.file) }
    func previewURL(of photo: LibraryPhoto) -> URL { previewsFolder.appendingPathComponent(photo.id + ".jpg") }
    func photo(atPath path: String) -> LibraryPhoto? { photos.first { url(of: $0).path == path } }

    /// The photos that come with the app, in its bundle.
    nonisolated static var starterFolder: URL? { Bundle.main.resourceURL?.appendingPathComponent("Wallpapers", isDirectory: true) }
    private var starter: Task<Void, Never>?

    /// First launch: the app's own photos go into the library. Once there is a library, even
    /// an emptied one, it's the user's. Callers share one run and can wait for it.
    func addStarterPhotos(from folder: URL? = starterFolder) async {
        if starter == nil {
            guard let folder, !FileManager.default.fileExists(atPath: indexURL.path) else { return }
            starter = Task { await importFolder(folder) }
        }
        await starter?.value
    }

    struct ImportResult: Equatable {
        var added = 0
        var duplicates = 0
        var failed = 0
    }

    /// Imports every image in `directory` (not recursive). Pictures already in the
    /// library, or repeated inside the folder, are skipped by content.
    @discardableResult
    func importFolder(_ directory: URL) async -> ImportResult {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return await importFiles(files.sorted { $0.lastPathComponent < $1.lastPathComponent })
    }

    @discardableResult
    func importFiles(_ files: [URL]) async -> ImportResult {
        var result = ImportResult()
        lastImportedIDs = []
        var known = Set(photos.map(\.id))
        let photosFolder = photosFolder, previewsFolder = previewsFolder
        for file in files where Self.isImage(file) {
            // Hashing, copying and shrinking run off the main thread.
            let imported = await Task.detached(priority: .utility) {
                Self.prepare(file, photosFolder: photosFolder, previewsFolder: previewsFolder, skipping: known)
            }.value
            switch imported {
            case .added(let photo):
                lastImportedIDs.append(photo.id)
                photos.append(photo)
                known.insert(photo.id)
                result.added += 1
            case .duplicate(let id):
                result.duplicates += 1
                lastImportedIDs.append(id)
            case .failed: result.failed += 1
            }
        }
        if result.added > 0 { save() }
        await analyzeMissing()
        return result
    }

    /// Ids of the photos the last import added or found already there, in file order.
    private var lastImportedIDs: [String] = []

    /// Imports one picture and returns it (or the copy already in the library).
    func importFile(_ url: URL) async -> LibraryPhoto? {
        await importFiles([url])
        guard let id = lastImportedIDs.first else { return nil }
        return photos.first { $0.id == id }
    }

    func remove(_ photo: LibraryPhoto) {
        try? FileManager.default.removeItem(at: url(of: photo))
        try? FileManager.default.removeItem(at: previewURL(of: photo))
        photos.removeAll { $0.id == photo.id }
        analyses[photo.id] = nil
        saveAnalyses()
        save()
    }

    // MARK: - Work done per file

    private enum Prepared: Sendable {
        case added(LibraryPhoto), duplicate(String), failed
    }

    nonisolated private static func prepare(_ file: URL, photosFolder: URL, previewsFolder: URL,
                                            skipping known: Set<String>) -> Prepared {
        guard let data = try? Data(contentsOf: file) else { return .failed }
        let id = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        if known.contains(id) { return .duplicate(id) }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = props[kCGImagePropertyPixelWidth] as? Int,
              var height = props[kCGImagePropertyPixelHeight] as? Int else { return .failed }
        // EXIF orientations 5–8 are rotated a quarter turn.
        if let orientation = props[kCGImagePropertyOrientation] as? Int, orientation >= 5 { swap(&width, &height) }

        let fm = FileManager.default
        try? fm.createDirectory(at: photosFolder, withIntermediateDirectories: true)
        try? fm.createDirectory(at: previewsFolder, withIntermediateDirectories: true)
        let ext = file.pathExtension.isEmpty ? "jpg" : file.pathExtension.lowercased()
        let name = id + "." + ext
        do { try data.write(to: photosFolder.appendingPathComponent(name)) } catch { return .failed }
        writePreview(source, to: previewsFolder.appendingPathComponent(id + ".jpg"))

        let credit = parseCredit(file.lastPathComponent)
        return .added(LibraryPhoto(id: id, file: name, photographer: credit.photographer, unsplashID: credit.unsplashID,
                                   pixelWidth: width, pixelHeight: height, importedAt: Date()))
    }

    /// A 640-pixel JPEG for galleries and pickers.
    nonisolated private static func writePreview(_ source: CGImageSource, to url: URL) {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 640]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, thumb, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        CGImageDestinationFinalize(dest)
    }

    nonisolated static func isImage(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }

    /// Reads the credit out of an Unsplash download name,
    /// `first-last-<11-character id>-unsplash.jpg` (a browser may add " (1)").
    nonisolated static func parseCredit(_ fileName: String) -> (photographer: String?, unsplashID: String?) {
        var base = (fileName as NSString).deletingPathExtension
        if let copy = base.range(of: #" \(\d+\)$"#, options: .regularExpression) { base.removeSubrange(copy) }
        guard base.hasSuffix("-unsplash") else { return (nil, nil) }
        base.removeLast("-unsplash".count)
        guard base.count > 12 else { return (nil, nil) }
        let unsplashID = String(base.suffix(11))
        var name = String(base.dropLast(11))
        guard name.hasSuffix("-") else { return (nil, nil) }
        name.removeLast()
        // Organisations that write their name in capitals.
        let acronyms: Set<String> = ["nasa", "esa", "usgs", "noaa", "cdc"]
        let words = name.split(separator: "-").map { acronyms.contains(String($0)) ? $0.uppercased() : $0.prefix(1).uppercased() + $0.dropFirst() }
        return (words.isEmpty ? nil : words.joined(separator: " "), unsplashID)
    }

    // MARK: - Storage

    func analysis(of photo: LibraryPhoto) -> PhotoAnalysis? { analyses[photo.id] }

    /// Only the shared library (or a snapshot's) feeds the color engine; test libraries don't.
    private func publishIndex() {
        guard isIndexSource else { return }
        var entries: [String: PhotoAnalysis] = [:]
        for photo in photos { if let a = analyses[photo.id] { entries[url(of: photo).path] = a } }
        PhotoAnalysisIndex.shared.replace(entries)
    }

    /// Set on a library that should drive the color engine (the shared one, or a snapshot's).
    var isIndexSource = false {
        didSet { publishIndex() }
    }

    /// The analysis for a wallpaper path, when it's a library photo.
    func analysis(atPath path: String) -> PhotoAnalysis? { photo(atPath: path).flatMap { analyses[$0.id] } }

    /// Analyses photos that have no current analysis, one at a time off the main thread.
    func analyzeMissing() async {
        guard !analyzing else { return }
        analyzing = true
        defer { analyzing = false }
        var changed = false
        for photo in photos where analyses[photo.id]?.version != PhotoAnalysis.currentVersion {
            let url = url(of: photo)
            if let result = await Task.detached(priority: .utility, operation: { PhotoAnalyzer.analyze(url) }).value {
                analyses[photo.id] = result
                changed = true
            }
        }
        if changed { saveAnalyses() }
    }

    private var analysisURL: URL { folder.appendingPathComponent("analysis.json") }

    private func saveAnalyses() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try? encoder.encode(analyses).write(to: analysisURL, options: .atomic)
    }

    private static func loadAnalyses(from folder: URL) -> [String: PhotoAnalysis] {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("analysis.json")),
              let value = try? JSONDecoder().decode([String: PhotoAnalysis].self, from: data) else { return [:] }
        return value
    }

    private func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(photos).write(to: indexURL, options: .atomic)
    }

    private static func load(from folder: URL) -> [LibraryPhoto] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("library.json")),
              let photos = try? decoder.decode([LibraryPhoto].self, from: data) else { return [] }
        return photos
    }
}
