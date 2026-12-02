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

/// A person identified in pictures. Identifiers are unique.
public struct Person: Identifiable, Hashable, Sendable {
    public let id: Int
    public var identifier: String
    public var description: String?

    public init(id: Int, identifier: String, description: String? = nil) {
        self.id = id
        self.identifier = identifier
        self.description = description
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
    /// Face recognition is not set up, or an identification is not possible.
    case faceRecognition(String)

    public var description: String {
        switch self {
        case .duplicate(let entity): "An entry with the same identifier already exists: \(entity)"
        case .hasChildren(let message), .hierarchy(let message),
             .unknownEntity(let message), .invalidFile(let message),
             .faceRecognition(let message): message
        }
    }
}
