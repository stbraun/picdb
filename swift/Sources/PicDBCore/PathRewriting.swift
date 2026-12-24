// Change Paths: point picture records to files that were moved or converted
// on disk. A rule rewrites the stored paths (and identifiers that are the
// file name); the files themselves are not touched.

import Foundation

public enum PathRewriting {
    public enum Kind: String, CaseIterable, Sendable {
        /// Replace every occurrence of a text.
        case text
        /// Replace every match of a regular expression; `$1` in the
        /// replacement inserts a capture group.
        case regex
        /// Change the file extension (`From` empty: any extension).
        case fileExtension
    }

    public struct Rule: Equatable, Hashable, Sendable {
        public var kind: Kind
        /// Text or pattern to find; for `.fileExtension` the old extension
        /// (empty: any).
        public var find: String
        /// Replacement; for `.fileExtension` the new extension.
        public var replacement: String
        public var ignoresCase: Bool
        /// Also rewrite identifiers that are not the file name. An
        /// identifier that is the file name always follows the new name.
        public var inIdentifiers: Bool

        public init(kind: Kind = .text, find: String = "", replacement: String = "",
                    ignoresCase: Bool = false, inIdentifiers: Bool = false) {
            self.kind = kind
            self.find = find
            self.replacement = replacement
            self.ignoresCase = ignoresCase
            self.inIdentifiers = inIdentifiers
        }

        /// Nothing to do yet: no text to find, or no new extension.
        public var isEmpty: Bool {
            kind == .fileExtension ? Self.bareExtension(replacement).isEmpty : find.isEmpty
        }

        static func bareExtension(_ text: String) -> String {
            var ext = text.trimmingCharacters(in: .whitespaces)
            while ext.hasPrefix(".") { ext.removeFirst() }
            return ext
        }
    }

    /// New path and identifier of one picture.
    public struct Change: Equatable, Hashable, Sendable {
        public let pictureID: Int
        public let oldPath: String
        public let newPath: String
        public let oldIdentifier: String
        public let newIdentifier: String
        /// No file at the new path (a mistake, or not moved yet).
        public let fileMissing: Bool
        /// Hash to store with the change; nil keeps the stored hash.
        public let hash: String?
        /// The stored hash when planned, to restore it on undo.
        public let oldHash: String?

        public init(pictureID: Int, oldPath: String, newPath: String, oldIdentifier: String,
                    newIdentifier: String, fileMissing: Bool = false, hash: String? = nil,
                    oldHash: String? = nil) {
            self.pictureID = pictureID
            self.oldPath = oldPath
            self.newPath = newPath
            self.oldIdentifier = oldIdentifier
            self.newIdentifier = newIdentifier
            self.fileMissing = fileMissing
            self.hash = hash
            self.oldHash = oldHash
        }

        public var changesIdentifier: Bool { newIdentifier != oldIdentifier }

        /// The change that undoes this one; with `restoringHash` it also
        /// stores the hash from before (after hashes were recalculated).
        public func reversed(restoringHash: Bool) -> Change {
            Change(pictureID: pictureID, oldPath: newPath, newPath: oldPath,
                   oldIdentifier: newIdentifier, newIdentifier: oldIdentifier,
                   hash: restoringHash ? oldHash : nil, oldHash: nil)
        }
    }

    /// A picture the rule would change but does not, and why.
    public struct Skipped: Equatable, Sendable {
        public let picture: PictureRecord
        public let newPath: String
        public let reason: String
    }

    public struct Plan: Equatable, Sendable {
        public var changes: [Change] = []
        public var skipped: [Skipped] = []
        /// Pictures the rule does not change.
        public var unchanged = 0

        public init() {}

        /// The changes to apply; without `includingMissing` those whose new
        /// file does not exist are left out.
        public func changes(includingMissing: Bool) -> [Change] {
            includingMissing ? changes : changes.filter { !$0.fileMissing }
        }

        public var missingFiles: Int { changes.count { $0.fileMissing } }
    }

    /// A rule ready to apply.
    struct Rewriter {
        let rule: Rule
        let regex: NSRegularExpression?

        init(_ rule: Rule) throws {
            self.rule = rule
            switch rule.kind {
            case .regex:
                do {
                    regex = try NSRegularExpression(
                        pattern: rule.find, options: rule.ignoresCase ? [.caseInsensitive] : [])
                } catch {
                    throw PicDBError.pattern("Not a valid regular expression: \(rule.find)")
                }
            case .text, .fileExtension:
                regex = nil
            }
            if rule.kind == .fileExtension {
                let ext = Rule.bareExtension(rule.replacement)
                if ext.contains("/") || ext.contains(".") {
                    throw PicDBError.pattern("Not a file extension: \(rule.replacement)")
                }
            }
        }

        /// `text` rewritten; for `.fileExtension` the extension of its last
        /// path component.
        func apply(_ text: String) -> String {
            switch rule.kind {
            case .text:
                guard !rule.find.isEmpty else { return text }
                return text.replacingOccurrences(
                    of: rule.find, with: rule.replacement,
                    options: rule.ignoresCase ? [.caseInsensitive] : [])
            case .regex:
                guard let regex, !rule.find.isEmpty else { return text }
                return regex.stringByReplacingMatches(
                    in: text, range: NSRange(text.startIndex..., in: text),
                    withTemplate: rule.replacement)
            case .fileExtension:
                return PathRewriting.changingExtension(
                    of: text, from: Rule.bareExtension(rule.find),
                    to: Rule.bareExtension(rule.replacement))
            }
        }
    }

    /// `path` with the extension of its last component replaced, if it is
    /// `from` (any case; empty: any extension). Names without an extension
    /// and hidden files (`.name`) stay. Works on the text as stored, so
    /// `file://` URLs keep their form.
    static func changingExtension(of path: String, from: String, to: String) -> String {
        guard !to.isEmpty else { return path }
        let nameStart = path.lastIndex(of: "/").map(path.index(after:)) ?? path.startIndex
        guard let dot = path[nameStart...].lastIndex(of: "."), dot > nameStart else {
            return path
        }
        let ext = path[path.index(after: dot)...]
        guard from.isEmpty || ext.caseInsensitiveCompare(from) == .orderedSame else {
            return path
        }
        return path[..<dot] + "." + to
    }

    /// File name of a stored path or `file://` URL.
    static func fileName(_ path: String) -> String {
        if let url = try? MediaFiles.localFileURL(for: path) { return url.lastPathComponent }
        return (path as NSString).lastPathComponent
    }

    /// The path and identifier `rule` gives the picture.
    static func rewrite(_ picture: PictureRecord, with rewriter: Rewriter)
        -> (path: String, identifier: String) {
        let path = rewriter.apply(picture.path)
        let (oldName, newName) = (fileName(picture.path), fileName(path))
        let identifier =
            picture.identifier == oldName ? newName
            : rewriter.rule.inIdentifiers ? rewriter.apply(picture.identifier)
            : picture.identifier
        return (path, identifier)
    }

    /// Check the rule; throws a message for an invalid pattern.
    public static func validate(_ rule: Rule) throws { _ = try Rewriter(rule) }

    /// The new paths of the pictures; ask which belong to picture records
    /// before `plan(for:rule:registered:fileExists:)`.
    public static func newPaths(for pictures: [PictureRecord], rule: Rule) throws -> [String] {
        let rewriter = try Rewriter(rule)
        return pictures.map { rewriter.apply($0.path) }.filter { !$0.isEmpty }
    }

    /// What the rule does to the pictures. A picture is skipped when its new
    /// path is empty, gets an extension other than a picture or video
    /// one, belongs to another
    /// picture record (`registered`: path → id) or is the new path of
    /// another picture of the set. Changes whose file does not exist are
    /// kept but marked (`fileMissing`).
    ///
    /// - Parameter fileExists: whether a file exists at a stored path
    ///   (tests replace it).
    public static func plan(for pictures: [PictureRecord], rule: Rule,
                            registered: [String: Int],
                            fileExists: (String) -> Bool = MediaFiles.exists) throws -> Plan {
        let rewriter = try Rewriter(rule)
        var plan = Plan()
        var claimed = Set<String>()
        for picture in pictures {
            let (path, identifier) = rewrite(picture, with: rewriter)
            guard path != picture.path || identifier != picture.identifier else {
                plan.unchanged += 1
                continue
            }
            let ext = (fileName(path) as NSString).pathExtension.lowercased()
            let oldExt = (fileName(picture.path) as NSString).pathExtension.lowercased()
            // Case-insensitive volumes: one file for both spellings.
            let claim = path.lowercased()
            let owner = registered[path]
            let reason: String? =
                path.trimmingCharacters(in: .whitespaces).isEmpty ? "the new path is empty"
                : ext != oldExt && !MediaFiles.extensions.contains(ext)
                    ? "not a picture or video extension"
                : owner != nil && owner != picture.id ? "the new path belongs to another picture"
                : claimed.contains(claim) ? "the new path is that of another picture here"
                : nil
            if let reason {
                plan.skipped.append(Skipped(picture: picture, newPath: path, reason: reason))
                continue
            }
            claimed.insert(claim)
            plan.changes.append(Change(
                pictureID: picture.id, oldPath: picture.path, newPath: path,
                oldIdentifier: picture.identifier, newIdentifier: identifier,
                fileMissing: path != picture.path && !fileExists(path),
                oldHash: picture.hash))
        }
        return plan
    }
}
