// Domain models, mirroring picdb/entity.py, tag.py, group.py and picture.py.
//
// Persisted entities always carry their database `id`, which is their
// identity (`Identifiable`): identifiers are only unique among siblings, so
// two tags may share a name under different parents. Code that asks "is
// this the same entry?" compares ids. Equality (`==`) is value equality over
// all fields, unlike Python's Entity.__eq__ (key only): SwiftUI decides by
// `==` whether a view's input changed, and id-only equality hid edits such
// as a new description from the editor and the outline. Entities that are
// not saved yet are separate draft types (NewTag, NewGroup, NewPicture).
//
// Hierarchies are expressed by `parentID` instead of object references,
// which keeps the models plain `Sendable` values.
//
// Names avoid clashes in UI code: SwiftUI exports `Group`, and AppKit
// imports QuickDraw's `struct Picture`.

import CoreGraphics
import Foundation

public struct Tag: Identifiable, Hashable, Sendable {
    public let id: Int
    public var identifier: String
    public var description: String?
    public var parentID: Int?

    public init(id: Int, identifier: String, description: String? = nil, parentID: Int? = nil) {
        self.id = id
        self.identifier = identifier
        self.description = description
        self.parentID = parentID
    }
}

public struct PictureGroup: Identifiable, Hashable, Sendable {
    public let id: Int
    public var identifier: String
    public var description: String?
    public var parentID: Int?

    public init(id: Int, identifier: String, description: String? = nil, parentID: Int? = nil) {
        self.id = id
        self.identifier = identifier
        self.description = description
        self.parentID = parentID
    }
}

public struct PictureRecord: Identifiable, Hashable, Sendable {
    public let id: Int
    public var identifier: String
    public var path: String
    public var description: String?
    public var hash: String?
    /// Assigned tags, including implied ancestors, as loaded or to be saved.
    public var tags: [Tag]
    /// Names of the persons identified in the picture, as loaded (sorted);
    /// never saved with the picture.
    public var personNames: [String] = []
    /// Ids of the persons identified in the picture, as loaded (sorted).
    public var personIDs: [Int] = []
    /// Faces found in the picture that nobody named yet, as loaded; faces
    /// marked as not relevant do not count.
    public var unnamedFaces = 0

    public init(id: Int, identifier: String, path: String, description: String? = nil,
                hash: String? = nil, tags: [Tag] = []) {
        self.id = id
        self.identifier = identifier
        self.path = path
        self.description = description
        self.hash = hash
        self.tags = tags
    }
}

/// File size and picture size of a picture's file (table
/// picture_properties). Width and height are as displayed, EXIF orientation
/// applied; nil where they cannot be read (e.g. MPEG-1/2 videos).
public struct PictureProperties: Hashable, Sendable {
    public var fileSize: Int
    public var width: Int?
    public var height: Int?

    public init(fileSize: Int, width: Int? = nil, height: Int? = nil) {
        self.fileSize = fileSize
        self.width = width
        self.height = height
    }

    /// E.g. "2.4 MB · 4032 × 3024 pixels"; the picture size is left out
    /// if unknown.
    public var displayText: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(fileSize), countStyle: .file)
        guard let width, let height else { return size }
        return "\(size) · \(width) × \(height) pixels"
    }
}

/// Color of a flag; stored by name.
public enum FlagColor: String, CaseIterable, Sendable {
    case red, orange, yellow, green, blue, purple, pink, gray

    public var name: String { rawValue.capitalized }
}

/// A flagged tag: pictures and groups with this tag get a star in its color.
/// A database has at most `limit` of them.
public struct TagFlag: Hashable, Sendable {
    public static let limit = 5

    public let tagID: Int
    public var color: FlagColor

    public init(tagID: Int, color: FlagColor) {
        self.tagID = tagID
        self.color = color
    }

    /// One slot per flag, in the order of `flags`: the color where `tagIDs`
    /// contains the flagged tag, else nil.
    public static func slots(_ flags: [TagFlag], for tagIDs: Set<Int>) -> [FlagColor?] {
        flags.map { tagIDs.contains($0.tagID) ? $0.color : nil }
    }
}

/// A person identified in pictures. Identifiers and aliases are unique
/// together, regardless of case.
public struct Person: Identifiable, Hashable, Sendable {
    public let id: Int
    public var identifier: String
    public var description: String?
    /// Other names, sorted.
    public var aliases: [String]

    public init(id: Int, identifier: String, description: String? = nil,
                aliases: [String] = []) {
        self.id = id
        self.identifier = identifier
        self.description = description
        self.aliases = aliases
    }

    /// The name and the aliases.
    public var allNames: [String] { [identifier] + aliases }

    /// Whether `text` is the name or an alias, regardless of case.
    public func isNamed(_ text: String) -> Bool {
        allNames.contains { $0.compare(text, options: .caseInsensitive) == .orderedSame }
    }

    /// As stored: trimmed, without empty or repeated aliases, or aliases
    /// equal to the name; an empty description is none.
    public var normalized: Person {
        func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var result = Person(id: id, identifier: trim(identifier))
        let text = trim(description ?? "")
        result.description = text.isEmpty ? nil : text
        for alias in aliases.map(trim) where !alias.isEmpty && !result.isNamed(alias) {
            result.aliases.append(alias)
        }
        result.aliases.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        return result
    }
}

/// A face found in a picture.
public struct FaceRecord: Identifiable, Equatable, Sendable {
    public let id: Int
    public let pictureID: Int
    /// Set when the user identified the face.
    public var personID: Int?
    /// Relative to the upright picture (0...1), upper-left origin.
    public var box: CGRect
    /// Unit length.
    public var embedding: [Float]
    /// The user marked the face as not relevant (a bystander, or no face
    /// at all). Such a face has no person.
    public var isIgnored = false
}

/// A picture showing a person.
public struct PersonMatch: Hashable, Sendable {
    public let pictureID: Int
    public let faceID: Int
    /// Cosine to the most similar identified face; nil if the user
    /// identified the person in this picture.
    public let similarity: Float?
}

// MARK: Drafts for entities that are not saved yet

public struct NewTag: Sendable, Equatable {
    public var identifier: String
    public var description: String?
    public var parentID: Int?

    public init(identifier: String, description: String? = nil, parentID: Int? = nil) {
        self.identifier = identifier
        self.description = description
        self.parentID = parentID
    }
}

public struct NewGroup: Sendable, Equatable {
    public var identifier: String
    public var description: String?
    public var parentID: Int?

    public init(identifier: String, description: String? = nil, parentID: Int? = nil) {
        self.identifier = identifier
        self.description = description
        self.parentID = parentID
    }
}

public struct NewPicture: Sendable, Equatable {
    public var identifier: String
    public var path: String
    public var description: String?
    public var hash: String?

    public init(identifier: String, path: String, description: String? = nil,
                hash: String? = nil) {
        self.identifier = identifier
        self.path = path
        self.description = description
        self.hash = hash
    }
}

// MARK: Errors

/// Errors of the domain layer, mirroring the exceptions in persistence.py.
public enum PicDBError: Error, Equatable, CustomStringConvertible {
    /// An entry with the same identifier (below the same parent) or the
    /// same path already exists. DuplicateException in Python.
    case duplicate(String)
    /// The entry still has children. HasChildrenException in Python.
    case hasChildren(String)
    /// The entry cannot be moved below itself or one of its descendants.
    case hierarchy(String)
    /// The entry does not exist (any more). UnknownEntityException in Python.
    case unknownEntity(String)
    /// A file operation was refused, e.g. deleting a remote reference.
    case invalidFile(String)
    /// A name or alias already belongs to a person.
    case nameTaken(String, person: String)
    /// Face recognition is not set up, or an identification is not possible.
    case faceRecognition(String)
    /// The filter by content is not set up, or the description is empty.
    case contentSearch(String)
    /// Flags are not set up, or there are too many.
    case flags(String)
    /// The text in pictures is not set up (table picture_text missing).
    case textSearch(String)
    /// The database cannot be reached (unknown database, password, server).
    case connection(String)
    /// A search-and-replace rule cannot be used (invalid pattern or extension).
    case pattern(String)

    public var description: String {
        switch self {
        case .duplicate(let entity): "An entry with the same identifier already exists: \(entity)"
        case .nameTaken(let name, let person):
            name == person ? "There is already a person named “\(name)”."
                : "“\(name)” is already used for \(person)."
        case .hasChildren(let message), .hierarchy(let message),
             .unknownEntity(let message), .invalidFile(let message),
             .faceRecognition(let message), .contentSearch(let message),
             .flags(let message), .textSearch(let message),
             .connection(let message), .pattern(let message): message
        }
    }
}
