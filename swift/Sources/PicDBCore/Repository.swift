// Database access, the Swift counterpart of picdb/persistence.py.
//
// SQL is kept close to the Python originals, but every value is bound as a
// parameter (PostgresQuery string interpolation). Only fixed table and
// column names from the closed enums below are spliced in with
// `\(unescaped:)`.
//
// Differences from the Python layer, all deliberate:
// - Every write runs in one transaction. (Python commits an ancestor chain
//   one row at a time.)
// - No entity caches. Models are values and reads are fast (see
//   docs/swift_migration_assessment.md §9.1), so there is nothing to
//   invalidate.
// - Results with several pictures are sorted by path in code-point order,
//   as `records.sort()` does in Python, so ordering is always deterministic.

import Logging
import PostgresNIO

public struct Repository: Sendable {
    public let parameters: DatabaseParameters
    let client: PostgresClient
    let logger: Logger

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
    /// cancel the surrounding task to shut the pool down. Prefer
    /// `startPool()`, which waits until the pool task has started.
    public func run() async {
        await client.run()
    }

    /// Start the connection pool in a background task; cancel the returned
    /// task to shut it down.
    ///
    /// Returns once that task has begun, right before it enters
    /// `PostgresClient.run()`, which marks the client as running in its first
    /// statement. Queries issued before that only work after a delay, and
    /// PostgresNIO warns "run() hasn't been called yet". Starting the task
    /// and querying at once lost that race regularly.
    public func startPool() async -> Task<Void, Never> {
        let (started, signal) = AsyncStream<Void>.makeStream()
        let pool = Task.detached { [client] in
            signal.finish()
            await client.run()
        }
        for await _ in started {}
        return pool
    }

    /// Open and close one connection, outside the pool, to report why the
    /// database cannot be reached. The pool retries a failing connection
    /// until its circuit breaker trips and then throws only
    /// `connectionCreationCircuitBreakerTripped`, which hides the cause
    /// (unknown database, wrong password, server down).
    public static func checkConnection(
        _ parameters: DatabaseParameters, logger: Logger = Logger(label: "picdb.db")
    ) async throws {
        let config = PostgresConnection.Configuration(
            host: parameters.host,
            port: parameters.port,
            username: parameters.user,
            password: parameters.effectivePassword(),
            database: parameters.name,
            tls: .disable)
        let connection: PostgresConnection
        do {
            connection = try await PostgresConnection.connect(
                configuration: config, id: 0, logger: logger)
        } catch let error as PSQLError {
            // PSQLError's description is deliberately generic.
            let reason = error.serverInfo?[.message] ?? String(reflecting: error)
            throw PicDBError.connection(
                "Cannot connect to \(parameters.user)@\(parameters.host):\(parameters.port)/"
                    + "\(parameters.name): \(reason)")
        }
        try? await connection.close()
    }

    /// Run `body` with the connection pool running, then shut it down.
    public static func withRepository<Result: Sendable>(
        _ parameters: DatabaseParameters,
        _ body: @Sendable (Repository) async throws -> Result
    ) async throws -> Result {
        let repository = Repository(parameters: parameters)
        let pool = await repository.startPool()
        defer { pool.cancel() }
        return try await body(repository)
    }

    // MARK: Connections, transactions and errors

    /// Run `body` on a pooled connection, outside a transaction.
    func read<Result: Sendable>(
        _ body: (PostgresConnection) async throws -> Result
    ) async throws -> Result {
        try await client.withConnection { connection in try await body(connection) }
    }

    /// Run `body` in one transaction: committed if it returns, rolled back if
    /// it throws. The original error is rethrown (not PostgresNIO's wrapper),
    /// with unique violations mapped to `PicDBError.duplicate(entity)`.
    func transaction<Result: Sendable>(
        duplicate entity: String? = nil,
        _ body: (PostgresConnection) async throws -> Result
    ) async throws -> Result {
        do {
            do {
                return try await client.withTransaction(logger: logger) { connection in
                    try await body(connection)
                }
            } catch let error as PostgresTransactionError {
                throw error.closureError ?? error.commitError ?? error.beginError ?? error
            }
        } catch let error as PSQLError where error.sqlState == "23505" {
            throw PicDBError.duplicate(entity ?? "entry")
        } catch let error as PSQLError where error.sqlState == "23503" {
            throw PicDBError.unknownEntity(
                "Referenced entry does not exist: \(error.serverInfo?[.constraintName] ?? "?")")
        }
    }

    // MARK: Counts

    public func numberOfPictures() async throws -> Int { try await count(.pictures) }
    public func numberOfTags() async throws -> Int { try await count(.tags) }
    public func numberOfGroups() async throws -> Int { try await count(.groups) }

    enum Table: String { case pictures, tags, groups }

    private func count(_ table: Table) async throws -> Int {
        try await read { db in
            try await db.query("SELECT count(*) FROM \(unescaped: table.rawValue)",
                               logger: logger).collect(Int.self).first ?? 0
        }
    }
}

extension PSQLError {
    var sqlState: String? { serverInfo?[.sqlState] }
}

// MARK: Row decoding

extension PostgresRowSequence {
    func collect<T: PostgresDecodable & Sendable>(_ type: T.Type) async throws -> [T] {
        var result: [T] = []
        for try await value in decode(T.self) { result.append(value) }
        return result
    }

    /// Rows of `id, identifier, description, parent`.
    func tags() async throws -> [Tag] {
        var result: [Tag] = []
        for try await (id, identifier, description, parent)
            in decode((Int, String, String?, Int?).self) {
            result.append(Tag(id: id, identifier: identifier, description: description,
                              parentID: parent))
        }
        return result
    }

    /// Rows of `id, identifier, description, parent`.
    func groups() async throws -> [PictureGroup] {
        var result: [PictureGroup] = []
        for try await (id, identifier, description, parent)
            in decode((Int, String, String?, Int?).self) {
            result.append(PictureGroup(id: id, identifier: identifier, description: description,
                                       parentID: parent))
        }
        return result
    }

    /// Rows of `id, identifier, path, description, hash`, without tags.
    func pictures() async throws -> [PictureRecord] {
        var result: [PictureRecord] = []
        for try await (id, identifier, path, description, hash)
            in decode((Int, String, String, String?, String?).self) {
            result.append(PictureRecord(id: id, identifier: identifier, path: path,
                                        description: description, hash: hash))
        }
        return result
    }
}

/// Python's str ordering: compare Unicode scalars without normalization.
/// (Swift's `<` on String compares canonically equivalent forms.)
func codePointLess(_ lhs: String, _ rhs: String) -> Bool {
    lhs.unicodeScalars.lexicographicallyPrecedes(rhs.unicodeScalars)
}

extension Array where Element == PictureRecord {
    /// Sorted by path in code-point order (Python str order).
    public func sortedByPath() -> [PictureRecord] { sorted { codePointLess($0.path, $1.path) } }
}
