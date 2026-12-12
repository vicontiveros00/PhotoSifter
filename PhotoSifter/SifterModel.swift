import Foundation
import Photos
import UniformTypeIdentifiers

/// Streams the original data of an asset (photo or video) to a file,
/// downloading from iCloud if needed.
enum PhotoData {
    static func debugLog(_ message: String) {
        let line = "\(Date()) [PhotoSifter] \(message)\n"
        NSLog("%@", line)
        #if os(macOS)
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("PhotoSifter-debug.log")
        #else
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = docs.appendingPathComponent("PhotoSifter-debug.log")
        #endif
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    /// A filesystem-safe version of the asset's local identifier
    /// (identifiers contain "/", e.g. "ABCD-1234/L0/001").
    static func safeName(_ asset: PHAsset) -> String {
        asset.localIdentifier.replacingOccurrences(of: "/", with: "__")
    }

    static func bestResource(for asset: PHAsset) -> PHAssetResource? {
        let resources = PHAssetResource.assetResources(for: asset)
        debugLog("resources for \(asset.localIdentifier) (\(asset.mediaType)): \(resources.map { $0.type.rawValue })")
        if asset.mediaType == .video {
            return resources.first { $0.type == .video }
                ?? resources.first { $0.type == .fullSizeVideo }
                ?? resources.first { $0.type == .video || $0.type == .fullSizeVideo || $0.type == .fullSizePairedVideo }
        } else {
            return resources.first { $0.type == .fullSizePhoto }
                ?? resources.first { $0.type == .photo }
                ?? resources.first
        }
    }

    static func streamOriginal(for asset: PHAsset, to url: URL, progress: (@MainActor (Double) -> Void)? = nil) async throws {
        guard let resource = bestResource(for: asset) else {
            debugLog("streamOriginal \(asset.localIdentifier): no resource found")
            throw SifterError.noImageData
        }

        do {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                let options = PHAssetResourceRequestOptions()
                options.isNetworkAccessAllowed = true
                if let progress {
                    options.progressHandler = { fraction in
                        Task { @MainActor in progress(fraction) }
                    }
                }
                PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                    if let error {
                        cont.resume(throwing: error)
                    } else {
                        cont.resume()
                    }
                }
            }
        } catch {
            debugLog("streamOriginal \(asset.localIdentifier) to \(url.path) failed: \(error.localizedDescription)")
            throw error
        }
    }

    static func fileExtension(for asset: PHAsset) -> String {
        let fallback = asset.mediaType == .video ? "mp4" : "jpg"
        guard let resource = bestResource(for: asset) else { return fallback }
        #if os(macOS)
        if #available(macOS 26.0, *) {
            return resource.contentType.preferredFilenameExtension ?? fallback
        } else {
            return UTType(resource.uniformTypeIdentifier)?.preferredFilenameExtension ?? fallback
        }
        #else
        if #available(iOS 26.0, *) {
            return resource.contentType.preferredFilenameExtension ?? fallback
        } else {
            return UTType(resource.uniformTypeIdentifier)?.preferredFilenameExtension ?? fallback
        }
        #endif
    }
}

enum SifterState {
    case idle
    case sifting
    case done
}

enum SifterError: LocalizedError {
    case notAuthorized
    case noImageData
    case changeFailed(String)

    var errorDescription: String? {
        switch self {
        case .notAuthorized:
            return "Photo access was not granted."
        case .noImageData:
            return "Could not read the original data for this photo."
        case .changeFailed(let msg):
            return "Change failed: \(msg)"
        }
    }
}

@MainActor
@Observable
final class SifterModel {
    var state: SifterState = .idle
    var queue: [PHAsset] = []
    var index: Int = 0
    var albums: [PHAssetCollection] = []

    var busy: Bool = false
    var errorMessage: String?
    var libraryCount: Int = 0
    var accessDenied: Bool = false

    // Session stats
    var deletedCount: Int = 0
    var keptCount: Int = 0
    var albumCount: Int = 0

    // Two-step delete
    var deleteArmed: Bool = false
    private var disarmTask: Task<Void, Never>?

    // Options (persisted)
    var includeVideos: Bool {
        didSet { UserDefaults.standard.set(includeVideos, forKey: "includeVideos") }
    }
    var safeBeforeDelete: Bool {
        didSet { UserDefaults.standard.set(safeBeforeDelete, forKey: "safeBeforeDelete") }
    }

    static let safeFolder: URL = {
        #if os(macOS)
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("PhotoSifter-Safe", isDirectory: true)
        #else
        // iOS: put it in Documents so the user can reach it via the Files app
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("PhotoSifter-Safe", isDirectory: true)
        #endif
    }()

    init() {
        self.includeVideos = UserDefaults.standard.bool(forKey: "includeVideos")
        self.safeBeforeDelete = UserDefaults.standard.bool(forKey: "safeBeforeDelete")
    }

    var currentAsset: PHAsset? {
        guard index >= 0, index < queue.count else { return nil }
        return queue[index]
    }

    var progress: Double {
        guard !queue.isEmpty else { return 0 }
        return Double(index) / Double(queue.count)
    }

    // MARK: - Authorization

    func checkAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        accessDenied = !(status == .authorized)
        if !accessDenied { await loadLibraryCount() }
    }

    func loadLibraryCount() async {
        var count = PHAsset.fetchAssets(with: .image, options: nil).count
        if includeVideos { count += PHAsset.fetchAssets(with: .video, options: nil).count }
        libraryCount = count
    }

    private func fetchAllAssets() -> [PHAsset] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        var assets: [PHAsset] = []
        for type in includeVideos ? [PHAssetMediaType.image, .video] : [PHAssetMediaType.image] {
            let fetch = PHAsset.fetchAssets(with: type, options: options)
            fetch.enumerateObjects { asset, _, _ in assets.append(asset) }
        }
        return assets
    }

    // MARK: - Session control

    func start() async {
        guard await isAuthorized() else {
            errorMessage = "Grant Photo access first."
            return
        }
        let assets = fetchAllAssets()
        guard !assets.isEmpty else {
            errorMessage = "No photos found."
            return
        }
        queue = assets.shuffled()
        index = 0
        deletedCount = 0
        keptCount = 0
        albumCount = 0
        deleteArmed = false
        await refreshAlbums()
        state = .sifting
    }

    func reshuffleRemaining() async {
        guard index < queue.count else { return }
        let remaining = Array(queue[index...])
        queue = Array(queue[..<index]) + remaining.shuffled()
        state = .sifting
    }

    func stopToStart() {
        queue = []
        index = 0
        deleteArmed = false
        state = .idle
    }

    func finish() {
        state = .done
    }

    func advance() {
        deleteArmed = false
        disarmTask?.cancel()
        index += 1
        if index >= queue.count {
            finish()
        }
    }

    // MARK: - Actions

    func keep() {
        keptCount += 1
        advance()
    }

    func keepAndAlbum(_ album: PHAssetCollection) async {
        guard let asset = currentAsset else { return }
        busy = true
        defer { busy = false }
        do {
            let fetch = PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil)
            var albumError: Error?
            try await runChanges {
                guard let request = PHAssetCollectionChangeRequest(for: album) else {
                    albumError = SifterError.changeFailed("no change request for album")
                    return
                }
                request.addAssets(fetch)
            }
            if let albumError { throw albumError }
            keptCount += 1
            albumCount += 1
            advance()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func createAlbum(named name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            try await runChanges {
                _ = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: trimmed)
            }
            await refreshAlbums()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func armDelete() {
        deleteArmed = true
        disarmTask?.cancel()
        disarmTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.deleteArmed = false
        }
    }

    func deleteCurrent() async {
        guard let asset = currentAsset else { return }
        deleteArmed = false
        disarmTask?.cancel()
        busy = true
        defer { busy = false }
        do {
            if safeBeforeDelete {
                try await safeCopy(asset)
            }
            try await runChanges {
                PHAssetChangeRequest.deleteAssets([asset] as NSArray)
            }
            deletedCount += 1
            advance()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Albums

    func refreshAlbums() async {
        var result: [PHAssetCollection] = []
        var seen = Set<String>()
        for subtype in [PHAssetCollectionSubtype.albumRegular, .albumSyncedAlbum] {
            let fetch = PHAssetCollection.fetchAssetCollections(with: .album, subtype: subtype, options: nil)
            fetch.enumerateObjects { album, _, _ in
                guard seen.insert(album.localIdentifier).inserted else { return }
                result.append(album)
            }
        }
        albums = result.sorted(by: { ($0.localizedTitle ?? "").localizedStandardCompare($1.localizedTitle ?? "") == .orderedAscending })
    }

    // MARK: - Helpers

    private func isAuthorized() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized
    }

    private func runChanges(_ block: @escaping () -> Void) async throws {
        try await Task.detached(priority: .userInitiated) {
            try PHPhotoLibrary.shared().performChangesAndWait {
                block()
            }
        }.value
    }

    private func safeCopy(_ asset: PHAsset) async throws {
        let dir = destinationDir(for: asset)
        let ext = PhotoData.fileExtension(for: asset)
        let url = dir.appendingPathComponent("\(asset.creationDate.map { String(Int($0.timeIntervalSince1970)) } ?? "photo")-\(PhotoData.safeName(asset)).\(ext)")
        try await PhotoData.streamOriginal(for: asset, to: url)
    }

    private func destinationDir(for asset: PHAsset) -> URL {
        let folder = Self.safeFolder
        let month = asset.creationDate.map {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM"
            return df.string(from: $0)
        } ?? "unknown"
        let dir = folder.appendingPathComponent(month, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
