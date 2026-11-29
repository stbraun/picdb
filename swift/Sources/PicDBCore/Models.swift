// Domain models, mirroring picdb/entity.py, tag.py, group.py and picture.py.
//
// Persisted entities always carry their database `id`. As in the Python
// code (Entity.__eq__), identity is the id alone: identifiers are only
// unique among siblings, so two tags may share a name under different
// parents. (Python's Picture compares by path, which is unique, so id
// equality is equivalent for persisted pictures.) Entities that are not
// saved yet are separate draft types (NewTag, NewGroup, NewPicture).
//
// Hierarchies are expressed by `parentID` instead of object references,
// which keeps the models plain `Sendable` values.
//
// Names avoid clashes in UI code: SwiftUI exports `Group`, and AppKit
// imports QuickDraw's `struct Picture`.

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

    public static func == (lhs: Tag, rhs: Tag) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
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

    public static func == (lhs: PictureGroup, rhs: PictureGroup) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public struct PictureRecord: Identifiable, Hashable, Sendable {
    public let id: Int
    public var identifier: String
    public var path: String
    public var description: String?
    public var hash: String?
    /// Assigned tags, including implied ancestors, as loaded or to be saved.
    public var tags: [Tag]

    public init(id: Int, identifier: String, path: String, description: String? = nil,
                hash: String? = nil, tags: [Tag] = []) {
        self.id = id
        self.identifier = identifier
        self.path = path
        self.description = description
        self.hash = hash
        self.tags = tags
    }

    public static func == (lhs: PictureRecord, rhs: PictureRecord) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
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

    public var description: String {
        switch self {
        case .duplicate(let entity): "An entry with the same identifier already exists: \(entity)"
        case .hasChildren(let message), .hierarchy(let message),
             .unknownEntity(let message), .invalidFile(let message): message
        }
    }
}
