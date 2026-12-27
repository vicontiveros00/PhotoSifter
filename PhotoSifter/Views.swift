import SwiftUI
import Photos
import AVKit
#if os(iOS)
import UIKit
import AVFoundation
#endif

// MARK: - Start

struct StartView: View {
    @Environment(SifterModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 24) {
            Image(systemName: "sparkles.rectangle.stacked")
                .font(.system(size: 52))
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                Text("PhotoSifter")
                    .font(.largeTitle.bold())
                Text("Review your photos one by one — in random order or largest first. Delete to free up iCloud space, keep, or file into an album.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }

            if model.accessDenied {
                Label("Photo access is restricted. Grant it in System Settings → Privacy & Security → Photos, then relaunch.",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            } else {
                Picker("Order", selection: $model.mode) {
                    ForEach(SiftMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)

                HStack {
                    Toggle("Include videos", isOn: $model.includeVideos)
                    Toggle("Download original before deleting (safety copy)", isOn: $model.safeBeforeDelete)
                }
                .font(.callout)

                if model.safeBeforeDelete {
                    Text("Copies land in a PhotoSifter-Safe folder, sorted by month. On iOS it's in the Files app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if model.libraryCount > 0 {
                    Text("\(model.libraryCount) \(model.libraryCount == 1 ? "item" : "items") in your library")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                Task {
                    await model.checkAccess()
                    if !model.accessDenied { await model.start() }
                }
            } label: {
                if model.sizeLoading {
                    Text("Calculating sizes… \(Int(model.sizeLoadFraction * 100))%")
                        .frame(minWidth: 220)
                } else {
                    Text(model.accessDenied ? "I've granted access — start" : "Start sifting")
                        .frame(minWidth: 180)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.sizeLoading)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            Task { await model.checkAccess() }
        }
    }
}

// MARK: - Sift

struct SiftView: View {
    @Environment(SifterModel.self) private var model
    @State private var showingNewAlbum = false
    @State private var newAlbumName = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let asset = model.currentAsset {
                PhotoImageView(asset: asset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(asset.localIdentifier)
            } else {
                Spacer()
            }
            Divider()
            controls
        }
        .disabled(model.busy)
        .overlay { if model.busy { ProgressView().controlSize(.large) } }
        .alert("Error", isPresented: .constant(model.errorMessage != nil)) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .alert("New album", isPresented: $showingNewAlbum) {
            TextField("Album name", text: $newAlbumName)
            Button("Create & add") {
                let n = newAlbumName
                newAlbumName = ""
                Task {
                    await model.createAlbum(named: n)
                    await model.refreshAlbums()
                    let trimmed = n.trimmingCharacters(in: .whitespaces)
                    if let album = model.albums.first(where: { ($0.localizedTitle ?? "").trimmingCharacters(in: .whitespaces) == trimmed }) {
                        await model.keepAndAlbum(album)
                    }
                }
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) { newAlbumName = "" }
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            #if os(macOS)
            HStack {
                positionText
                    .monospacedDigit()
                if let size = model.currentAssetSizeText {
                    Text(size)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                Text("deleted \(model.deletedCount)   ·   kept \(model.keptCount)   ·   to album \(model.albumCount)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .font(.callout)
            #else
            positionText
                .monospacedDigit()
                .font(.callout)
            if let size = model.currentAssetSizeText {
                Text(size)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .font(.caption)
            }
            Text("deleted \(model.deletedCount) · kept \(model.keptCount) · album \(model.albumCount)")
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            #endif

            ProgressView(value: model.progress)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var positionText: Text {
        // grouped() would render e.g. "13 596" with locale separators; keep it plain
        Text("\(model.index + 1) of \(model.queue.count.formatted(.number.grouping(.never)))")
    }

    // MARK: Action buttons

    private var deleteButton: some View {
        Button {
            if model.deleteArmed {
                Task { await model.deleteCurrent() }
            } else {
                model.armDelete()
            }
        } label: {
            Label(model.deleteArmed ? "Really?" : "Delete",
                  systemImage: model.deleteArmed ? "exclamationmark.triangle" : "trash")
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .tint(model.deleteArmed ? .red : .secondary)
        .keyboardShortcut("d", modifiers: [])
    }

    private var keepButton: some View {
        Button {
            model.keep()
        } label: {
            Label("Keep", systemImage: "checkmark")
                .lineLimit(1)
        }
        .buttonStyle(.borderedProminent)
        .keyboardShortcut(.space, modifiers: [])
    }

    private var albumMenu: some View {
        Menu {
            ForEach(model.albums, id: \.self) { album in
                Button(album.localizedTitle?.isEmpty == false ? album.localizedTitle! : "(untitled)") {
                    Task { await model.keepAndAlbum(album) }
                }
            }
            Divider()
            Button("New album…") { showingNewAlbum = true }
        } label: {
            Label(albumButtonTitle, systemImage: "folder.badge.plus")
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .keyboardShortcut("a", modifiers: [])
    }

    private var albumButtonTitle: String {
        #if os(macOS)
        "Keep + Album"
        #else
        "Album"
        #endif
    }

    private var stopButton: some View {
        Button {
            model.stopToStart()
        } label: {
            Label("Stop", systemImage: "stop")
                #if os(macOS)
                .lineLimit(1)
                #else
                .labelStyle(.iconOnly)
                #endif
        }
        .buttonStyle(.bordered)
        .keyboardShortcut(.escape, modifiers: [])
    }

    // MARK: Layouts

    private var controls: some View {
        #if os(macOS)
        HStack(spacing: 16) {
            deleteButton.frame(minWidth: 110)
            keepButton.frame(minWidth: 110)
            albumMenu.frame(minWidth: 110)
            Spacer()
            stopButton
        }
        .controlSize(.large)
        .padding(20)
        #else
        HStack(spacing: 10) {
            deleteButton
                .frame(maxWidth: .infinity)
            keepButton
                .frame(maxWidth: .infinity)
            albumMenu
                .frame(maxWidth: .infinity)
            stopButton
                .fixedSize()
        }
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        #endif
    }
}

// MARK: - Photo image

struct PhotoImageView: View {
    let asset: PHAsset

    var body: some View {
        ZStack {
            Color.black.opacity(0.9)
            if asset.mediaType == .video {
                VideoPlayerView(asset: asset)
            } else {
                PhotoLoaderView(asset: asset)
            }
        }
    }
}

#if os(macOS)
struct PhotoLoaderView: View {
    let asset: PHAsset
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(12)
            } else {
                ProgressView().controlSize(.large).tint(.white)
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        image = nil
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        let target = CGSize(width: 2000, height: 2000)
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: target,
            contentMode: .aspectFit,
            options: options
        ) { img, _ in
            Task { @MainActor in
                self.image = img
            }
        }
    }
}
#else
struct PhotoLoaderView: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(12)
            } else {
                ProgressView().controlSize(.large).tint(.white)
            }
        }
        .onAppear(perform: load)
    }

    private func load() {
        image = nil
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        let target = CGSize(width: 2000, height: 2000)
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: target,
            contentMode: .aspectFit,
            options: options
        ) { img, _ in
            Task { @MainActor in
                self.image = img
            }
        }
    }
}
#endif

// MARK: - Video player

struct VideoPlayerView: View {
    let asset: PHAsset
    @State private var fileURL: URL?
    @State private var downloadProgress: Double = 0
    @State private var failureMessage: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        ZStack {
            if let fileURL {
                PlatformVideoPlayer(url: fileURL)
                    .padding(12)
            } else if let failureMessage {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title)
                    Text("Couldn't download this video")
                        .font(.callout)
                    Text(failureMessage)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.6))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .foregroundStyle(.white)
            } else {
                VStack(spacing: 12) {
                    ProgressView(value: downloadProgress)
                        .frame(width: 220)
                    Text("Downloading video… \(Int(downloadProgress * 100))%")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .onAppear(perform: startDownload)
        .onDisappear {
            task?.cancel()
            task = nil
            if let fileURL {
                try? FileManager.default.removeItem(at: fileURL)
            }
            fileURL = nil
        }
    }

    private func startDownload() {
        guard fileURL == nil, task == nil else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("photosifter-\(PhotoData.safeName(asset)).\(PhotoData.fileExtension(for: asset))")
        if FileManager.default.fileExists(atPath: url.path) {
            fileURL = url
            return
        }
        task = Task {
            do {
                try await PhotoData.streamOriginal(for: asset, to: url) { fraction in
                    downloadProgress = fraction
                }
                fileURL = url
            } catch {
                PhotoData.debugLog("video download failed for \(asset.localIdentifier): \(error.localizedDescription)")
                failureMessage = error.localizedDescription
            }
        }
    }
}

#if os(macOS)
struct PlatformVideoPlayer: NSViewRepresentable {
    let url: URL

    final class Coordinator {
        var currentURL: URL?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.videoGravity = .resizeAspect
        configure(view, url: url, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if context.coordinator.currentURL != url {
            configure(nsView, url: url, coordinator: context.coordinator)
        }
    }

    private func configure(_ view: AVPlayerView, url: URL, coordinator: Coordinator) {
        coordinator.currentURL = url
        let player = AVPlayer(url: url)
        player.isMuted = false
        view.player = player
        player.play()
    }
}
#else
struct PlatformVideoPlayer: View {
    let url: URL

    var body: some View {
        VideoPlayer(player: AVPlayer(url: url))
            .onAppear(perform: configureAudioSession)
    }

    private func configureAudioSession() {
        // Without an explicit category, iOS keeps playback routed to the
        // silent/ringer switch state, which mutes video audio.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }
}
#endif

// MARK: - Summary

struct SummaryView: View {
    @Environment(SifterModel.self) private var model

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "checkmark.seal")
                .font(.system(size: 52))
                .foregroundStyle(.green)

            Text("Done!")
                .font(.largeTitle.bold())

            HStack(spacing: 32) {
                stat("Deleted", model.deletedCount, .red)
                stat("Kept", model.keptCount, .blue)
                stat("Filed to album", model.albumCount, .purple)
            }

            VStack(alignment: .leading, spacing: 8) {
                Label("Deleted photos are in Photos → Recently Deleted. Empty that album (or wait 30 days) to actually free up iCloud.", systemImage: "info.circle")
                Label("iCloud frees the space once it syncs the deletions — check Apple Account → iCloud → Storage in a few minutes.", systemImage: "icloud")
                if model.safeBeforeDelete && model.deletedCount > 0 {
                    Label(safeFolderHint, systemImage: "lock.shield")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 520, alignment: .leading)

            HStack(spacing: 16) {
                if model.mode == .random {
                    Button("Sift again (reshuffle remaining)") {
                        Task { await model.reshuffleRemaining() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.index >= model.queue.count)
                }

                Button("Back to start") {
                    model.queue = []
                    model.index = 0
                    model.state = .idle
                }
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func stat(_ title: String, _ value: Int, _ color: Color) -> some View {
        VStack {
            Text("\(value)")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(color)
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private var safeFolderHint: String {
        #if os(macOS)
        return "Safety copies: ~/PhotoSifter-Safe"
        #else
        return "Safety copies: Files app → On My iPhone → PhotoSifter-Safe"
        #endif
    }
}
