// Application state shared by all tabs: the database connection, master
// data (all tags and groups) and the status bar figures.

import Foundation
import Logging
import Observation
import PicDBCore

@MainActor @Observable
public final class AppModel {
    public let repository: Repository
    public var parameters: DatabaseParameters { repository.parameters }

    public private(set) var tags: [Tag] = []
    public private(set) var groups: [PictureGroup] = []
    public private(set) var tagsByID: [Int: Tag] = [:]
    public private(set) var groupsByID: [Int: PictureGroup] = [:]
    public private(set) var tagTree: [TreeNode<Tag>] = []
    public private(set) var groupTree: [TreeNode<PictureGroup>] = []
    public private(set) var tagParents: Hierarchy.ParentMap = [:]
    public private(set) var groupParents: Hierarchy.ParentMap = [:]
    /// Pictures per tag and per group (subtrees included, as assignments
    /// include ancestors); entries without pictures are absent.
    public private(set) var tagPictureCounts: [Int: Int] = [:]
    public private(set) var groupPictureCounts: [Int: Int] = [:]
    /// Flagged tags of this database, in the order of their stars.
    public private(set) var flags: [TagFlag] = []
    /// Flagged tags of each group (groups without any are absent).
    public private(set) var groupFlagTags: [Int: Set<Int>] = [:]

    public struct Counts: Equatable, Sendable {
        public var pictures = 0, tags = 0, groups = 0
    }
    public private(set) var counts = Counts()

    /// The connection pool runs, so queries are possible.
    public private(set) var isStarted = false

    /// Last error, shown as an alert. Set to nil to dismiss.
    public var errorMessage: String?

    @ObservationIgnored private var pool: Task<Void, Never>?
    @ObservationIgnored let logger = Logger(label: "picdb.ui")

    public init(parameters: DatabaseParameters) {
        repository = Repository(parameters: parameters)
    }

    /// Start the connection pool and load master data.
    public func start() async {
        if pool == nil {
            pool = await repository.startPool()
            isStarted = true
        }
        await reloadMasterData()
    }

    public func stop() {
        pool?.cancel()
        pool = nil
        isStarted = false
    }

    public func reloadMasterData() async {
        await perform {
            async let tags = repository.allTags()
            async let groups = repository.allGroups()
            async let pictureCount = repository.numberOfPictures()
            let (loadedTags, loadedGroups, pictures) = try await (tags, groups, pictureCount)
            self.tags = loadedTags
            self.groups = loadedGroups
            tagsByID = Dictionary(uniqueKeysWithValues: loadedTags.map { ($0.id, $0) })
            groupsByID = Dictionary(uniqueKeysWithValues: loadedGroups.map { ($0.id, $0) })
            tagTree = TreeNode.forest(loadedTags)
            groupTree = TreeNode.forest(loadedGroups)
            tagParents = Self.parents(of: loadedTags)
            groupParents = Self.parents(of: loadedGroups)
            counts = Counts(pictures: pictures, tags: loadedTags.count, groups: loadedGroups.count)
        }
        await reloadFlags()
        await reloadPictureCounts()
    }

    /// Reload the pictures per tag and group (after changing assignments).
    public func reloadPictureCounts() async {
        await perform {
            async let tagCounts = repository.pictureCountsByTag()
            async let groupCounts = repository.pictureCountsByGroup()
            (tagPictureCounts, groupPictureCounts) = try await (tagCounts, groupCounts)
        }
    }

    /// Reload flags and the flagged tags of groups (after changing either,
    /// or the tags of a group).
    public func reloadFlags() async {
        await perform {
            async let flags = repository.tagFlags()
            async let groupTags = repository.flaggedTagsOfGroups()
            (self.flags, groupFlagTags) = try await (flags, groupTags)
        }
    }

    /// Flag a tag in this color, or remove its flag (nil).
    public func setFlag(_ color: FlagColor?, forTag tagID: Int) async {
        await perform { try await repository.setFlag(color, forTag: tagID) }
        await reloadFlags()
    }

    /// The flag of a tag, if it has one.
    public func flag(ofTag tagID: Int) -> TagFlag? { flags.first { $0.tagID == tagID } }

    /// Reload only the counts of the status bar and the pictures per tag
    /// and group (after adding or deleting pictures).
    public func reloadCounts() async {
        await perform {
            counts.pictures = try await repository.numberOfPictures()
        }
        await reloadPictureCounts()
    }

    static func parents<Entry: HierarchyEntry>(of entries: [Entry]) -> Hierarchy.ParentMap {
        var parents: Hierarchy.ParentMap = [:]
        for entry in entries { if let parent = entry.parentID { parents[entry.id] = parent } }
        return parents
    }

    /// Run `body`, reporting errors in the alert instead of throwing.
    /// Returns whether `body` succeeded.
    @discardableResult
    public func perform(_ body: () async throws -> Void) async -> Bool {
        do {
            try await body()
            return true
        } catch is CancellationError {
            return false  // a newer request replaced this one
        } catch {
            errorMessage = String(describing: error)
            logger.error("\(errorMessage ?? "")")
            return false
        }
    }

    public func tagPath(_ tag: Tag) -> String { hierarchyPath(of: tag, in: tagsByID) }
    public func groupPath(_ group: PictureGroup) -> String {
        hierarchyPath(of: group, in: groupsByID)
    }
}
