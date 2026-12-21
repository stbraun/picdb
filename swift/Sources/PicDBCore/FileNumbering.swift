// Unify the numbering of file names: `img-1`, `img-10`, `img-100` become
// `img-001`, `img-010`, `img-100`, so the names sort in number order.
// The rules follow ImageSorter's "keep names" renaming.

import Foundation

public enum FileNumbering {
    /// A file name split around its *last* run of digits:
    /// `IMG_2024_42-edit.JPG` → prefix `IMG_2024_`, digits `42`, suffix
    /// `-edit`, extension `JPG`.
    struct ParsedName: Equatable {
        var prefix: String
        /// The digits as written; empty when the name has no number.
        var digits: String
        var suffix: String
        /// Without the dot; empty when the file has none.
        var ext: String

        init(_ fileName: String) {
            let name = fileName as NSString
            ext = name.pathExtension
            let stem = name.deletingPathExtension
            if let range = stem.range(of: "[0-9]+(?=[^0-9]*$)", options: .regularExpression) {
                prefix = String(stem[..<range.lowerBound])
                digits = String(stem[range])
                suffix = String(stem[range.upperBound...])
            } else {
                (prefix, digits, suffix) = (stem, "", "")
            }
        }

        /// Files whose numbers are unified together.
        var key: String { prefix + "\u{0}" + suffix }

        func padded(to width: Int) -> String {
            let stem = prefix + String(repeating: "0", count: max(0, width - digits.count))
                + digits + suffix
            return ext.isEmpty ? stem : "\(stem).\(ext)"
        }
    }

    /// New names for `names`, in the same order. Only the last group of
    /// digits changes: it gets leading zeros up to the widest number among
    /// the names with the same prefix and suffix (the extension does not
    /// count). Names without a number stay as they are; numbers are never
    /// shortened.
    public static func paddedNames(_ names: [String]) -> [String] {
        let parsed = names.map(ParsedName.init)
        var widths: [String: Int] = [:]
        for name in parsed where !name.digits.isEmpty {
            widths[name.key] = max(widths[name.key] ?? 0, name.digits.count)
        }
        return zip(names, parsed).map { original, name in
            name.digits.isEmpty ? original : name.padded(to: widths[name.key] ?? 0)
        }
    }

    /// One file to rename, with its picture record.
    public struct Rename: Equatable, Sendable {
        public let pictureID: Int
        public let oldPath: String
        public let newPath: String
        public let oldName: String
        public let newName: String
        /// The new identifier: the new file name when the identifier was the
        /// old file name, else the identifier unchanged.
        public let identifier: String
    }

    /// A picture whose file is not renamed, and why.
    public struct Skipped: Equatable, Sendable {
        public let picture: PictureRecord
        public let reason: String
    }

    public struct Plan: Equatable, Sendable {
        public var renames: [Rename] = []
        public var skipped: [Skipped] = []
        /// Pictures whose names already have the right number of digits.
        public var unchanged = 0
    }

    /// A local picture file with its padded name.
    struct Target {
        let picture: PictureRecord
        let url: URL
        let newName: String

        var changes: Bool { newName != url.lastPathComponent }
        var newURL: URL { url.deletingLastPathComponent().appendingPathComponent(newName) }
        /// Written like the stored path: plain path or `file://` URL.
        var newPath: String {
            picture.path.hasPrefix("file://") ? newURL.absoluteString : newURL.path
        }
    }

    /// The padded names of the local pictures; nil for the others.
    static func targets(for pictures: [PictureRecord]) -> [Target?] {
        let urls = pictures.map { try? MediaFiles.localFileURL(for: $0.path) }
        var names = paddedNames(urls.compactMap { $0?.lastPathComponent })[...]
        return zip(pictures, urls).map { picture, url in
            url.map { Target(picture: picture, url: $0, newName: names.popFirst()!) }
        }
    }

    /// The paths the pictures would get; ask which belong to picture
    /// records before `plan(for:registered:fileExists:)`.
    public static func newPaths(for pictures: [PictureRecord]) -> [String] {
        targets(for: pictures).compactMap { $0?.changes == true ? $0?.newPath : nil }
    }

    /// The renames that unify the numbering of the pictures' file names,
    /// over the whole set (all folders). A file is skipped when it is not
    /// local, does not exist, or its new name is taken: by a file on disk,
    /// by another picture record (`registered`) or by another file of the
    /// set.
    ///
    /// - Parameters:
    ///   - registered: those of `newPaths(for:)` that belong to picture records.
    ///   - fileExists: whether a file exists at a path (tests replace it).
    public static func plan(for pictures: [PictureRecord], registered: Set<String>,
                            fileExists: (String) -> Bool = FileManager.default.fileExists)
        -> Plan {
        var plan = Plan()
        var claimed = Set<String>()
        for (picture, target) in zip(pictures, targets(for: pictures)) {
            guard let target else {
                plan.skipped.append(Skipped(picture: picture, reason: "not a local file"))
                continue
            }
            guard target.changes else {
                plan.unchanged += 1
                continue
            }
            let (oldName, newName) = (target.url.lastPathComponent, target.newName)
            // Case-insensitive volumes: one name for both spellings.
            let claim = target.newURL.path.lowercased()
            let reason: String? =
                !fileExists(target.url.path) ? "file not found"
                : fileExists(target.newURL.path) ? "\(newName) exists already"
                : registered.contains(target.newPath) ? "\(newName) belongs to another picture"
                : claimed.contains(claim) ? "\(newName) is the new name of another file"
                : nil
            if let reason {
                plan.skipped.append(Skipped(picture: picture, reason: reason))
                continue
            }
            claimed.insert(claim)
            plan.renames.append(Rename(
                pictureID: picture.id, oldPath: picture.path, newPath: target.newPath,
                oldName: oldName, newName: newName,
                identifier: picture.identifier == oldName ? newName : picture.identifier))
        }
        return plan
    }
}
