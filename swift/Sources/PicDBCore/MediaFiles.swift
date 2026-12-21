// File-system side of pictureservices.py and the import scan of
// PictureManagement (uipictures.py): hashing, missing files, discovery.

import CryptoKit
import Foundation

public enum MediaFiles {
    /// Extensions PicDB imports (uipictures.MEDIA_FILE_EXTENSIONS), lower case.
    public static let extensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "bmp", "tif", "tiff", "webp",
        "heic", "heif", "psd", "psb", "mp4", "mov", "mpg",
    ]

    /// Extensions of videos, lower case; files with other extensions count
    /// as pictures (filter, measuring).
    public static let videoExtensions: Set<String> = ["mp4", "mov", "mpg"]

    /// SHA-256 of the file as lower-case hex, read in 1 MiB chunks
    /// (hash_picture). Identical to Python's hexdigest.
    public static func hash(contentsOf path: String) throws -> String {
        let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static let remoteSchemes = ["http://", "https://", "ftp://"]

    /// Whether the referenced file exists (_path_exists). Remote URLs count
    /// as existing; `file://` URLs are resolved to local paths.
    public static func exists(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        if remoteSchemes.contains(where: path.hasPrefix) { return true }
        guard let url = try? localFileURL(for: path) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// Local file URL for a stored path or `file://` URL.
    ///
    /// - Throws: `PicDBError.invalidFile` for remote references.
    public static func localFileURL(for path: String) throws -> URL {
        if remoteSchemes.contains(where: path.hasPrefix) {
            throw PicDBError.invalidFile("Cannot use a remote file reference: \(path)")
        }
        if path.hasPrefix("file://"), let url = URL(string: path), url.isFileURL {
            return url
        }
        return URL(fileURLWithPath: path)
    }

    /// A short reason for a failed file access, e.g. "file not found",
    /// instead of the full Cocoa error description.
    public static func reason(_ error: Error) -> String {
        switch (error as? CocoaError)?.code {
        case .fileReadNoSuchFile?, .fileNoSuchFile?: return "file not found"
        case .fileReadNoPermission?: return "permission denied"
        default: break
        }
        if let picdb = error as? PicDBError { return picdb.description }
        return (error as NSError).localizedDescription
    }

    /// Pictures whose files are missing (retrieve_missing_pictures).
    public static func missing(_ pictures: [PictureRecord]) -> [PictureRecord] {
        pictures.filter { !exists($0.path) }
    }

    /// `missing(_:)` off the caller's actor, cancellable; `progress` gets
    /// (checked, total) about every percent and at the end.
    public static func missing(
        _ pictures: [PictureRecord],
        progress: @escaping @Sendable (Int, Int) async -> Void
    ) async throws -> [PictureRecord] {
        let step = max(1, pictures.count / 100)
        var result: [PictureRecord] = []
        for (index, picture) in pictures.enumerated() {
            if index % step == 0 {
                try Task.checkCancellation()
                await progress(index, pictures.count)
            }
            if !exists(picture.path) { result.append(picture) }
        }
        await progress(pictures.count, pictures.count)
        return result
    }

    /// Up to `limit` media files below `folder` whose paths are not in
    /// `existing` (_scan_folder_for_new_media). Candidates of the whole tree
    /// are sorted by path first, so the limit always takes the earliest
    /// paths, not an arbitrary directory-walk order. Paths are built from
    /// `folder` as given, like os.path.join.
    public static func newMedia(in folder: String, recursive: Bool, existing: Set<String>,
                                limit: Int) throws -> [String] {
        guard limit > 0 else { return [] }
        let fileManager = FileManager.default
        let base = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        let relativePaths: [String]
        if recursive {
            guard let enumerator = fileManager.enumerator(atPath: folder) else {
                throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: folder])
            }
            relativePaths = enumerator.compactMap { $0 as? String }
        } else {
            relativePaths = try fileManager.contentsOfDirectory(atPath: folder)
        }
        var found: [String] = []
        for relative in relativePaths {
            let name = (relative as NSString).lastPathComponent
            guard let ext = fileExtension(of: name), extensions.contains(ext) else { continue }
            let path = base + "/" + relative
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory),
                  !isDirectory.boolValue, !existing.contains(path) else { continue }
            found.append(path)
        }
        found.sort(by: codePointLess)
        return Array(found.prefix(limit))
    }

    /// Whether a local file may be handed to other apps (Open, Open With):
    /// an existing regular file with a media extension, also after
    /// resolving symbolic links. Stored paths come from the database, so a
    /// path to an app, a script or a link to one must not be launched.
    public static func isOpenableMedia(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let resolved = url.resolvingSymlinksInPath()
        for candidate in [url, resolved] {
            guard let ext = fileExtension(of: candidate.lastPathComponent),
                  extensions.contains(ext) else { return false }
        }
        let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey, .isPackageKey])
        return values?.isRegularFile == true && values?.isPackage != true
    }

    /// Lower-cased extension without the dot, following os.path.splitext:
    /// leading dots do not start an extension (".jpg" has none).
    public static func fileExtension(of name: String) -> String? {
        let trimmed = name.drop(while: { $0 == "." })
        guard let dot = trimmed.lastIndex(of: ".") else { return nil }
        return String(trimmed[trimmed.index(after: dot)...]).lowercased()
    }
}
