// Preview of the selected picture (Python: canvas with Pillow image).
// ImageIO applies EXIF orientation and color profiles; videos play inline.

import AVKit
import ImageIO
import PicDBCore
import SwiftUI

/// What the preview can show for a path.
public enum PreviewKind: Equatable, Sendable {
    case image, video, unsupported

    /// AVFoundation plays MP4/MOV/M4V; MPEG-1/2 (.mpg) it cannot.
    public static func of(path: String) -> PreviewKind {
        switch MediaFiles.fileExtension(of: (path as NSString).lastPathComponent) {
        case "mp4", "mov", "m4v": .video
        case "mpg", "mpeg", "wmv": .unsupported
        default: .image
        }
    }
}

public struct PicturePreview: View {
    let picture: PictureRecord?

    public init(picture: PictureRecord?) { self.picture = picture }

    public var body: some View {
        Group {
            if let picture {
                switch PreviewKind.of(path: picture.path) {
                case .image: ImagePreview(path: picture.path)
                case .video: VideoPreview(path: picture.path)
                // A missing file matters more than its format.
                case .unsupported where !MediaFiles.exists(picture.path):
                    Placeholder(symbol: "exclamationmark.triangle", title: "File not found",
                                picture: nil)
                case .unsupported:
                    Placeholder(symbol: "questionmark.square.dashed",
                                title: "No preview for this format",
                                picture: picture)
                }
            } else {
                Placeholder(symbol: "photo", title: "No picture selected", picture: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background.secondary)
    }
}

/// Loads a downscaled image for the current view size, off the main thread.
struct ImagePreview: View {
    let path: String
    @State private var image: CGImage?
    @State private var failure: PreviewFailure?
    @Environment(\.displayScale) private var displayScale

    enum PreviewFailure { case missing, unreadable }

    var body: some View {
        GeometryReader { geometry in
            let pixels = Int(max(geometry.size.width, geometry.size.height) * displayScale)
            ZStack {
                if let image {
                    Image(decorative: image, scale: displayScale)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let failure {
                    Placeholder(
                        symbol: failure == .missing ? "exclamationmark.triangle" : "photo.badge.exclamationmark",
                        title: failure == .missing ? "File not found" : "Cannot read this file",
                        picture: nil)
                } else {
                    ProgressView()
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            // Bucket the size so window resizing does not reload constantly.
            .task(id: "\(path)|\(Self.bucket(pixels))") {
                await load(maxPixels: Self.bucket(pixels))
            }
        }
    }

    static func bucket(_ pixels: Int) -> Int { max(256, (pixels + 255) / 256 * 256) }

    private func load(maxPixels: Int) async {
        failure = nil
        let path = path
        guard MediaFiles.exists(path) else {
            image = nil
            failure = .missing
            return
        }
        let loaded = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let url = try? MediaFiles.localFileURL(for: path) else { return nil }
            return try? ImageLoading.displayImage(at: url, maxPixelSize: maxPixels)
        }.value
        guard !Task.isCancelled else { return }
        image = loaded
        if loaded == nil { failure = .unreadable }
    }
}

struct VideoPreview: View {
    let path: String
    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
            } else {
                Placeholder(symbol: "exclamationmark.triangle", title: "File not found", picture: nil)
            }
        }
        .task(id: path) {
            player?.pause()
            guard MediaFiles.exists(path), let url = try? MediaFiles.localFileURL(for: path) else {
                player = nil
                return
            }
            player = AVPlayer(url: url)
        }
        .onDisappear { player?.pause() }
    }
}

struct Placeholder: View {
    let symbol: String
    let title: String
    let picture: PictureRecord?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } actions: {
            if let picture {
                Button("Open in Default App") { PictureActions.open([picture]) }
            }
        }
    }
}
