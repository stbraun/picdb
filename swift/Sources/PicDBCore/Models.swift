// Domain models, mirroring picdb/entity.py, tag.py, group.py and picture.py.
//
// Persisted entities always carry their database `id`. As in the Python
// code (Entity.__eq__), identity is the id alone: identifiers are only
// unique among siblings, so two tags may share a name under different
// parents. (Python's Picture compares by path, which is unique, so id
// equality is equivalent for persisted pictures.) Unsaved entities will
// get separate draft types in P0 rather than an optional id.
// Hierarchies are expressed by `parentID` instead of object
// references, which keeps the models plain `Sendable` values.

public struct Tag: Identifiable, Hashable, Sendable {
    public let id: Int
    public var identifier: String
    public var description: String?
    public var parentID: Int?

    public init(id: Int, identifier: String, description: String?, parentID: Int?) {
        self.id = id
        self.identifier = identifier
        self.description = description
        self.parentID = parentID
    }

    public static func == (lhs: Tag, rhs: Tag) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public struct Group: Identifiable, Hashable, Sendable {
    public let id: Int
    public var identifier: String
    public var description: String?
    public var parentID: Int?

    public init(id: Int, identifier: String, description: String?, parentID: Int?) {
        self.id = id
        self.identifier = identifier
        self.description = description
        self.parentID = parentID
    }

    public static func == (lhs: Group, rhs: Group) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public struct Picture: Identifiable, Hashable, Sendable {
    public let id: Int
    public var identifier: String
    public var path: String
    public var description: String?
    public var hash: String?
    /// Currently assigned tags, including implied ancestors.
    public var tags: [Tag]

    public init(id: Int, identifier: String, path: String, description: String?,
                hash: String?, tags: [Tag] = []) {
        self.id = id
        self.identifier = identifier
        self.path = path
        self.description = description
        self.hash = hash
        self.tags = tags
    }

    public static func == (lhs: Picture, rhs: Picture) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
