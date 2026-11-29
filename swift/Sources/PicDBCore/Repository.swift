// Read-only database access for the spike, mirroring the retrieval methods
// of picdb/persistence.py. SQL is kept close to the Python originals; values
// are always bound as parameters (PostgresQuery string interpolation).
//
// Not yet ported: writes, hierarchy maintenance, LRU caches, group/tag
// include and exclude filters. These belong to phase P0.

import Logging
import PostgresNIO

public struct Repository: Sendable {
    public let parameters: DatabaseParameters
    private let client: PostgresClient
    private let logger: Logger

    public init(parameters: DatabaseParameters, logger: Logger = Logger(label: "picdb.db")) {
        self.parameters = parameters
        self.logger = logger
        let config = PostgresClient.Configuration(
            host: parameters.host,
            port: parameters.port,
            username: parameters.user,
            password: parameters.effectivePassword(),
            database: parameters.name,
            tls: .disable)
        self.client = PostgresClient(configuration: config, backgroundLogger: logger)
    }

    /// Run the connection pool. Must be running while queries are issued;
    /// cancel the surrounding task to shut the pool down.
    public func run() async {
        await client.run()
    }

    /// Run `body` with the connection pool running, then shut it down.
    public static func withRepository<Result: Sendable>(
        _ parameters: DatabaseParameters,
        _ body: @Sendable (Repository) async throws -> Result
    ) async throws -> Result {
        let repository = Repository(parameters: parameters)
        return try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { await repository.run() }
            defer { group.cancelAll() }
            return try await body(repository)
        }
    }

    // MARK: Counts

    public func numberOfPictures() async throws -> Int { try await count("pictures") }
    public func numberOfTags() async throws -> Int { try await count("tags") }
    public func numberOfGroups() async throws -> Int { try await count("groups") }

    private func count(_ table: StaticString) async throws -> Int {
        // Table names cannot be bound; only fixed literals are accepted here.
        let query = PostgresQuery(unsafeSQL: "SELECT count(*) FROM \(table)")
        for try await count in try await client.query(query, logger: logger).decode(Int.self) {
            return count
        }
        return 0
    }

    // MARK: Tags and groups

    public func retrieveAllTags() async throws -> [Tag] {
        let rows = try await client.query(
            "SELECT id, identifier, description, parent FROM tags", logger: logger)
        var tags: [Tag] = []
        for try await (id, identifier, description, parent)
            in rows.decode((Int, String, String?, Int?).self) {
            tags.append(Tag(id: id, identifier: identifier, description: description,
                            parentID: parent))
        }
        return tags
    }

    public func retrieveAllGroups() async throws -> [Group] {
        let rows = try await client.query(
            "SELECT id, identifier, description, parent FROM groups", logger: logger)
        var groups: [Group] = []
        for try await (id, identifier, description, parent)
            in rows.decode((Int, String, String?, Int?).self) {
            groups.append(Group(id: id, identifier: identifier, description: description,
                                parentID: parent))
        }
        return groups
    }

    // MARK: Pictures

    /// Paths of all registered pictures, for import discovery. Path-only on
    /// purpose: no Picture or tag hydration (see CLAUDE.md).
    public func retrieveAllPicturePaths() async throws -> Set<String> {
        let rows = try await client.query("SELECT path FROM pictures", logger: logger)
        var paths = Set<String>()
        for try await path in rows.decode(String.self) {
            paths.insert(path)
        }
        return paths
    }

    /// Pictures whose path and description match the LIKE patterns. SQL picks
    /// the first `limit` rows in the database collation's path order; the
    /// result is then re-sorted by path in code-point order, as the Python
    /// version does (`records.sort()` with `Picture.__lt__`). A nil limit
    /// means no limit.
    public func retrieveFilteredPictures(path: String = "%", description: String = "%",
                                         limit: Int?) async throws -> [Picture] {
        let rows = try await client.query("""
            SELECT id, identifier, path, description, hash FROM pictures
            WHERE path LIKE \(path) AND COALESCE(description, '') LIKE \(description)
            ORDER BY path LIMIT \(limit)
            """, logger: logger)
        var pictures: [Picture] = []
        for try await (id, identifier, path, description, hash)
            in rows.decode((Int, String, String, String?, String?).self) {
            pictures.append(Picture(id: id, identifier: identifier, path: path,
                                    description: description, hash: hash))
        }
        let tagsByPicture = try await batchTags(forPictures: pictures.map(\.id))
        for index in pictures.indices {
            pictures[index].tags = tagsByPicture[pictures[index].id] ?? []
        }
        return pictures.sorted { Self.codePointLess($0.path, $1.path) }
    }

    /// Python's str ordering: compare Unicode scalars without normalization.
    /// (Swift's `<` on String compares canonically equivalent forms.)
    static func codePointLess(_ lhs: String, _ rhs: String) -> Bool {
        lhs.unicodeScalars.lexicographicallyPrecedes(rhs.unicodeScalars)
    }

    /// Tags of many pictures in one query (no N+1), keyed by picture id.
    func batchTags(forPictures ids: [Int]) async throws -> [Int: [Tag]] {
        guard !ids.isEmpty else { return [:] }
        let rows = try await client.query("""
            SELECT p2t.picture, t.id, t.identifier, t.description, t.parent
            FROM picture2tag p2t JOIN tags t ON t.id = p2t.tag
            WHERE p2t.picture = ANY(\(ids))
            """, logger: logger)
        var result: [Int: [Tag]] = [:]
        for try await (pictureID, id, identifier, description, parent)
            in rows.decode((Int, Int, String, String?, Int?).self) {
            result[pictureID, default: []].append(
                Tag(id: id, identifier: identifier, description: description, parentID: parent))
        }
        return result
    }

    /// Up to `limit` picture paths with one of the given extensions
    /// (case-insensitive, without dot), ordered by path.
    public func retrievePicturePaths(withExtensions extensions: [String],
                                     limit: Int) async throws -> [String] {
        let patterns = extensions.map { "%." + $0.lowercased() }
        let rows = try await client.query("""
            SELECT path FROM pictures WHERE lower(path) LIKE ANY(\(patterns))
            ORDER BY path LIMIT \(limit)
            """, logger: logger)
        var paths: [String] = []
        for try await path in rows.decode(String.self) {
            paths.append(path)
        }
        return paths
    }
}
