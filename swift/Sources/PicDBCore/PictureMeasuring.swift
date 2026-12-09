// File size and picture size of media files (table picture_properties).

import AVFoundation
import Foundation
import ImageIO

extension MediaFiles {
    /// Extensions of videos, measured with AVFoundation; everything else
    /// with ImageIO.
    static let videoExtensions: Set<String> = ["mp4", "mov", "mpg"]

    /// File size and picture size of the file at `path` (a local path).
    /// The picture size is nil if the file cannot be read as an image or
    /// video.
    ///
    /// - Throws: if the file does not exist or its size cannot be read.
    public static func properties(of path: String) async throws -> PictureProperties {
        let url = URL(fileURLWithPath: path)
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        let fileSize = (attributes[.size] as? NSNumber)?.intValue ?? 0
        let size = videoExtensions.contains(fileExtension(of: path) ?? "")
            ? await videoSize(at: url) : imageSize(at: url)
        return PictureProperties(fileSize: fileSize, width: size?.width, height: size?.height)
    }

    /// Pixel size of the first image as displayed: orientations 5 to 8
    /// (rotated by 90°) swap width and height. Only the header is read.
    static func imageSize(at url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        return orientation >= 5 ? (height, width) : (width, height)
    }

    /// Size of the first video track as displayed (its transform applied).
    static func videoSize(at url: URL) async -> (width: Int, height: Int)? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (natural, transform) = try? await track.load(.naturalSize, .preferredTransform)
        else { return nil }
        let size = natural.applying(transform)
        let (width, height) = (Int(abs(size.width).rounded()), Int(abs(size.height).rounded()))
        return width > 0 && height > 0 ? (width, height) : nil
    }

    /// `body` for many paths, `parallelism` at a time. Results are keyed by
    /// path; `progress` gets (done, total) after each path. When the task
    /// is cancelled, no further paths are started and the result is
    /// partial.
    public static func forEach<T: Sendable>(
        _ paths: [String], parallelism: Int = 4,
        progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in },
        _ body: @escaping @Sendable (String) async throws -> T
    ) async -> [String: Result<T, Error>] {
        var results: [String: Result<T, Error>] = [:]
        await withTaskGroup(of: (String, Result<T, Error>).self) { group in
            var next = paths.makeIterator()
            func submit() {
                guard !Task.isCancelled, let path = next.next() else { return }
                group.addTask(priority: .userInitiated) {
                    do { return (path, .success(try await body(path))) }
                    catch { return (path, .failure(error)) }
                }
            }
            for _ in 0..<max(1, parallelism) { submit() }
            while let (path, result) = await group.next() {
                results[path] = result
                await progress(results.count, paths.count)
                submit()
            }
        }
        return results
    }
}
