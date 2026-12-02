// Persons and faces. A face gets a person only when the user says so;
// matches found by face recognition are suggestions and not stored.

import Foundation
import NIOCore
import PostgresNIO

extension PicDBError {
    static let personTablesMissing = PicDBError.faceRecognition(
        "This database lacks tables for face recognition. Run scripts/migrate_persons.sql, "
        + "scripts/migrate_face_rejections.sql and scripts/migrate_person_aliases.sql on it "
        + "(see README).")
}

public struct FaceScanReport: Sendable, Equatable {
    /// Number of pictures searched for faces now (not scanned before).
    public var scanned = 0
    /// Path and reason of files that could not be searched.
    public var skipped: [String: String] = [:]
    public init() {}
}

extension Repository {
    public typealias FaceDetector = @Sendable (URL) async throws -> [DetectedFace]

    /// Explain missing tables (database not migrated yet).
    private func withPersonTables<Result: Sendable>(
        _ body: () async throws -> Result
    ) async throws -> Result {
        do {
            return try await body()
        } catch let error as PSQLError where error.sqlState == "42P01" {
            throw PicDBError.personTablesMissing
        }
    }

    // MARK: Reads

    /// All persons, sorted by name.
    public func allPersons() async throws -> [Person] {
        try await withPersonTables {
            try await read { db in
                try await persons(on: db)
            }
        }
    }

    /// Persons identified in a picture, sorted by name. Empty, not an
    /// error, in a database without the person tables: the editor asks for
    /// every selected picture.
    public func persons(inPicture pictureID: Int) async throws -> [Person] {
        do {
            return try await read { db in
                try await persons(on: db, inPicture: pictureID)
            }
        } catch let error as PSQLError where error.sqlState == "42P01" {
            return []
        }
    }

    /// Fill in the names of identified persons. Like `persons(inPicture:)`,
    /// this does nothing in a database without the person tables.
    func withPersonNames(_ pictures: [PictureRecord]) async throws -> [PictureRecord] {
        guard !pictures.isEmpty else { return pictures }
        let ids = pictures.map(\.id)
        do {
            let names = try await read { db in
                let rows = try await db.query("""
                    SELECT DISTINCT f.picture, p.identifier
                    FROM faces f JOIN persons p ON p.id = f.person
                    WHERE f.picture = ANY(\(ids))
                    """, logger: logger)
                var result: [Int: [String]] = [:]
                for try await (picture, name) in rows.decode((Int, String).self) {
                    result[picture, default: []].append(name)
                }
                return result
            }
            return pictures.map { picture in
                var picture = picture
                picture.personNames = (names[picture.id] ?? []).sorted {
                    $0.localizedStandardCompare($1) == .orderedAscending
                }
                return picture
            }
        } catch let error as PSQLError where error.sqlState == "42P01" {
            return pictures
        }
    }

    /// Number of pictures each person was identified in, by person id;
    /// persons without any are absent.
    public func identifiedPictureCounts() async throws -> [Int: Int] {
        try await withPersonTables {
            try await read { db in
                let rows = try await db.query("""
                    SELECT person, count(DISTINCT picture) FROM faces
                    WHERE person IS NOT NULL GROUP BY person
                    """, logger: logger)
                var result: [Int: Int] = [:]
                for try await (person, count) in rows.decode((Int, Int).self) {
                    result[person] = count
                }
                return result
            }
        }
    }

    /// Faces of a scanned picture, largest first.
    public func faces(forPicture pictureID: Int) async throws -> [FaceRecord] {
        try await withPersonTables {
            try await read { db in
                try await db.query("""
                    SELECT id, picture, person, x, y, width, height, embedding FROM faces
                    WHERE picture = \(pictureID) ORDER BY width * height DESC, id
                    """, logger: logger).faces()
            }
        }
    }

    /// Persons rejected for the faces of a picture, by face id.
    public func rejections(forPicture pictureID: Int) async throws -> [Int: Set<Int>] {
        try await withPersonTables {
            try await read { db in
                let rows = try await db.query("""
                    SELECT r.face, r.person FROM face_rejections r JOIN faces f ON f.id = r.face
                    WHERE f.picture = \(pictureID)
                    """, logger: logger)
                var result: [Int: Set<Int>] = [:]
                for try await (face, person) in rows.decode((Int, Int).self) {
                    result[face, default: []].insert(person)
                }
                return result
            }
        }
    }

    /// Faces the user identified, of one person or of all.
    public func identifiedFaces(of personID: Int? = nil) async throws -> [FaceRecord] {
        try await withPersonTables {
            try await read { db in
                try await db.query("""
                    SELECT f.id, f.picture, f.person, f.x, f.y, f.width, f.height, f.embedding
                    FROM faces f JOIN face_scans s ON s.picture = f.picture
                    JOIN pictures p ON p.id = f.picture
                    WHERE s.model = \(FaceRecognition.modelID) AND f.person IS NOT NULL
                      AND (\(personID)::int IS NULL OR f.person = \(personID)::int)
                    ORDER BY p.path, f.id
                    """, logger: logger).faces()
            }
        }
    }

    /// Pictures of a person: identified ones first (by path), then
    /// suggestions, the most similar first. Faces identified as somebody
    /// else, or rejected for this person, are never suggested.
    public func matches(forPerson personID: Int,
                        threshold: Float = FaceRecognition.matchThreshold)
        async throws -> [PersonMatch] {
        let references = try await identifiedFaces(of: personID)
        let identified = Set(references.map(\.pictureID))
        let best = try await withPersonTables { try await read { db in
            var best: [Int: PersonMatch] = [:]
            let rows = try await db.query("""
                SELECT f.id, f.picture, f.embedding
                FROM faces f JOIN face_scans s ON s.picture = f.picture
                WHERE s.model = \(FaceRecognition.modelID) AND f.person IS NULL
                  AND NOT EXISTS (SELECT 1 FROM face_rejections r
                                  WHERE r.face = f.id AND r.person = \(personID))
                """, logger: logger)
            for try await (id, picture, data) in rows.decode((Int, Int, ByteBuffer).self) {
                guard !identified.contains(picture) else { continue }
                let embedding = Embedding.decode(data)
                let similarity = references.map {
                    FaceRecognition.similarity($0.embedding, embedding)
                }.max() ?? -1
                if similarity >= threshold, similarity > best[picture]?.similarity ?? -1 {
                    best[picture] = PersonMatch(pictureID: picture, faceID: id,
                                                similarity: similarity)
                }
            }
            return best
        } }
        var seen = Set<Int>()
        let known = references.filter { seen.insert($0.pictureID).inserted }.map {
            PersonMatch(pictureID: $0.pictureID, faceID: $0.id, similarity: nil)
        }
        return known + best.values.sorted {
            let (a, b) = ($0.similarity ?? 1, $1.similarity ?? 1)
            return a != b ? a > b : $0.pictureID < $1.pictureID
        }
    }

    // MARK: Scanning

    /// Search pictures for faces and store them. Pictures whose file was
    /// scanned before and has not changed are skipped, so an interrupted
    /// scan continues where it stopped. Videos and web addresses are left out.
    ///
    /// - Throws: `CancellationError` when the task is cancelled.
    public func scanFaces(
        of pictures: [(id: Int, path: String)], parallelism: Int = 4,
        detector: @escaping FaceDetector,
        progress: @escaping @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async throws -> FaceScanReport {
        let ids = pictures.map(\.id)
        let stamps = try await withPersonTables {
            try await read { db in
                var stamps: [Int: String] = [:]
                let rows = try await db.query("""
                    SELECT picture, stamp FROM face_scans
                    WHERE model = \(FaceRecognition.modelID) AND picture = ANY(\(ids))
                    """, logger: logger)
                for try await (id, stamp) in rows.decode((Int, String).self) { stamps[id] = stamp }
                return stamps
            }
        }
        let targets = pictures.filter { FaceRecognition.canSearch($0.path) }
        var report = FaceScanReport()
        let step = max(1, targets.count / 200)

        var done = 0
        try await withThrowingTaskGroup(of: (String, FaceScanOutcome).self) { group in
            var remaining = targets.makeIterator()
            for _ in 0..<max(1, parallelism) {
                guard let next = remaining.next() else { break }
                group.addTask {
                    (next.path, try await scan(next.id, next.path, known: stamps[next.id], detector))
                }
            }
            while let (path, outcome) = try await group.next() {
                switch outcome {
                case .current: break
                case .scanned: report.scanned += 1
                case .failed(let reason): report.skipped[path] = reason
                }
                done += 1
                if done % step == 0 { await progress(done, targets.count) }
                if let next = remaining.next() {
                    group.addTask {
                        (next.path, try await scan(next.id, next.path, known: stamps[next.id], detector))
                    }
                }
            }
        }
        logger.info("Face scan: \(report.scanned) pictures scanned, \(report.skipped.count) skipped")
        for (path, reason) in report.skipped {
            logger.warning("Not searched for faces: \(path) (\(reason))")
        }
        return report
    }

    private enum FaceScanOutcome: Sendable { case current, scanned, failed(String) }

    /// Scan one picture. Throws only what concerns the whole scan:
    /// cancellation and database errors.
    private func scan(_ id: Int, _ path: String, known: String?, _ detector: FaceDetector)
        async throws -> FaceScanOutcome {
        try Task.checkCancellation()
        let faces: [DetectedFace]
        let stamp: String
        do {
            let url = try MediaFiles.localFileURL(for: path)
            stamp = try FaceRecognition.stamp(of: url)
            if known == stamp { return .current }
            faces = try await detector(url)
        } catch {
            try Task.checkCancellation()
            if let error = error as? ImageLoading.Error { return .failed(error.description) }
            return .failed(MediaFiles.reason(error))
        }
        try Task.checkCancellation()
        do {
            try await saveFaces(faces, ofPicture: id, stamp: stamp)
        } catch PicDBError.unknownEntity {
            return .failed("deleted meanwhile")
        }
        return .scanned
    }

    /// Ids and paths of the pictures whose path matches the LIKE pattern,
    /// by default all.
    public func picturesToScan(pathPattern: String = "%") async throws -> [(id: Int, path: String)] {
        try await read { db in
            var result: [(id: Int, path: String)] = []
            let rows = try await db.query("SELECT id, path FROM pictures WHERE path LIKE \(pathPattern) ORDER BY path",
                                          logger: logger)
            for try await (id, path) in rows.decode((Int, String).self) { result.append((id, path)) }
            return result
        }
    }

    /// Replace the faces of a picture, keeping identifications and
    /// rejections where the face is still there. Does nothing if this scan is stored already, so
    /// face ids stay valid when two scans meet.
    func saveFaces(_ faces: [DetectedFace], ofPicture pictureID: Int, stamp: String)
        async throws {
        try await withPersonTables { try await transaction { db in
            // The upsert locks the row until the end of the transaction.
            let changed = try await db.query("""
                INSERT INTO face_scans AS s (picture, model, stamp)
                VALUES (\(pictureID), \(FaceRecognition.modelID), \(stamp))
                ON CONFLICT (picture) DO UPDATE SET model = EXCLUDED.model, stamp = EXCLUDED.stamp
                  WHERE (s.model, s.stamp) IS DISTINCT FROM (EXCLUDED.model, EXCLUDED.stamp)
                RETURNING picture
                """, logger: logger).collect(Int.self)
            guard !changed.isEmpty else { return }
            let old = try await db.query("""
                SELECT id, picture, person, x, y, width, height, embedding FROM faces
                WHERE picture = \(pictureID)
                """, logger: logger).faces()
            let origins = FaceRecognition.carryOver(old.map {
                DetectedFace(box: $0.box, embedding: $0.embedding)
            }, to: faces)
            for (face, origin) in zip(faces, origins) {
                let earlier = origin.map { old[$0] }
                let person = earlier?.personID
                let id = try await db.query("""
                    INSERT INTO faces (picture, person, x, y, width, height, embedding)
                    VALUES (\(pictureID), \(person), \(Double(face.box.minX)),
                            \(Double(face.box.minY)), \(Double(face.box.width)),
                            \(Double(face.box.height)), \(Embedding.encode(face.embedding)))
                    RETURNING id
                    """, logger: logger).collect(Int.self)[0]
                if let earlier {
                    _ = try await db.query("""
                        INSERT INTO face_rejections (face, person)
                        SELECT \(id)::int, person FROM face_rejections WHERE face = \(earlier.id)
                        """, logger: logger)
                }
            }
            let oldIDs = old.map(\.id)
            _ = try await db.query("DELETE FROM faces WHERE id = ANY(\(oldIDs))", logger: logger)
        } }
    }

    // MARK: Identification

    /// Identify a face: the person with this name or alias, created if
    /// necessary.
    @discardableResult
    public func identifyFace(_ faceID: Int, as name: String) async throws -> Person {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw PicDBError.faceRecognition("Enter the name of the person.")
        }
        return try await withPersonTables {
            try await transaction(duplicate: name) { db in
                let known = try await persons(on: db)
                let person: Person
                if let match = known.first(where: { $0.identifier == name })
                    ?? known.first(where: { $0.isNamed(name) }) {
                    person = match
                } else {
                    let id = try await db.query(
                        "INSERT INTO persons (identifier) VALUES (\(name)) RETURNING id",
                        logger: logger).collect(Int.self)[0]
                    person = Person(id: id, identifier: name)
                }
                let updated = try await db.query("""
                    UPDATE faces SET person = \(person.id) WHERE id = \(faceID) RETURNING id
                    """, logger: logger).collect(Int.self)
                guard !updated.isEmpty else {
                    throw PicDBError.unknownEntity("The picture has changed. Open it again.")
                }
                _ = try await db.query("""
                    DELETE FROM face_rejections WHERE face = \(faceID) AND person = \(person.id)
                    """, logger: logger)
                return person
            }
        }
    }

    /// Identify several faces as a person. Faces identified meanwhile keep
    /// their person.
    public func confirmFaces(_ faceIDs: [Int], as personID: Int) async throws {
        try await withPersonTables {
            try await transaction { db in
                _ = try await db.query("""
                    UPDATE faces SET person = \(personID)
                    WHERE id = ANY(\(faceIDs)) AND person IS NULL
                    """, logger: logger)
                _ = try await db.query("""
                    DELETE FROM face_rejections r USING faces f
                    WHERE f.id = r.face AND f.id = ANY(\(faceIDs))
                      AND f.person = \(personID) AND r.person = \(personID)
                    """, logger: logger)
            }
        }
    }

    /// Remember that faces do not show a person: the given (suggested) faces
    /// and those identified as the person in the given pictures, which lose
    /// the name. Other persons of the faces are not affected.
    public func rejectPerson(_ personID: Int, faceIDs: [Int], identifiedIn pictureIDs: [Int])
        async throws {
        try await withPersonTables {
            try await transaction { db in
                _ = try await db.query("""
                    INSERT INTO face_rejections (face, person)
                    SELECT id, \(personID)::int FROM faces
                    WHERE id = ANY(\(faceIDs))
                       OR (picture = ANY(\(pictureIDs)) AND person = \(personID))
                    ON CONFLICT DO NOTHING
                    """, logger: logger)
                _ = try await db.query("""
                    UPDATE faces SET person = NULL
                    WHERE person = \(personID)
                      AND (id = ANY(\(faceIDs)) OR picture = ANY(\(pictureIDs)))
                    """, logger: logger)
            }
        }
    }

    /// Take back the identification of a face. The person stays.
    public func removeIdentification(ofFace faceID: Int) async throws {
        try await withPersonTables {
            try await transaction { db in
                _ = try await db.query("UPDATE faces SET person = NULL WHERE id = \(faceID)",
                                       logger: logger)
            }
        }
    }
}

extension Repository {
    // MARK: Persons

    /// Groups with a picture in which one of the persons was identified.
    /// Ancestors are included, as pictures are assigned to them, too.
    func groupIDs(withPersons personIDs: [Int]) async throws -> [Int] {
        try await withPersonTables {
            try await read { db in
                try await db.query("""
                    SELECT DISTINCT x."group" FROM picture2group x
                    JOIN faces f ON f.picture = x.picture
                    WHERE f.person = ANY(\(personIDs))
                    """, logger: logger).collect(Int.self)
            }
        }
    }

    /// Persons with their aliases, sorted by name; of one picture or all.
    func persons(on db: PostgresConnection, inPicture pictureID: Int? = nil) async throws
        -> [Person] {
        var result: [Person] = []
        let rows = try await db.query("""
            SELECT id, identifier, description FROM persons
            WHERE \(pictureID)::int IS NULL
               OR id IN (SELECT person FROM faces WHERE picture = \(pictureID)::int)
            """, logger: logger)
        for try await (id, identifier, description) in rows.decode((Int, String, String?).self) {
            result.append(Person(id: id, identifier: identifier, description: description))
        }
        if !result.isEmpty {
            let aliases = try await aliases(on: db)
            for index in result.indices {
                result[index].aliases = (aliases[result[index].id] ?? []).sorted {
                    $0.localizedStandardCompare($1) == .orderedAscending
                }
            }
        }
        return result.sorted {
            $0.identifier.localizedStandardCompare($1.identifier) == .orderedAscending
        }
    }

    /// Whether the database has the aliases table (later migration). Asked
    /// first, because a failed query would end the transaction.
    func hasAliases(on db: PostgresConnection) async throws -> Bool {
        try await db.query("SELECT to_regclass('person_aliases') IS NOT NULL", logger: logger)
            .collect(Bool.self).first ?? false
    }

    /// Aliases by person id; none without the table.
    func aliases(on db: PostgresConnection) async throws -> [Int: [String]] {
        guard try await hasAliases(on: db) else { return [:] }
        var result: [Int: [String]] = [:]
        let rows = try await db.query("SELECT person, alias FROM person_aliases", logger: logger)
        for try await (person, alias) in rows.decode((Int, String).self) {
            result[person, default: []].append(alias)
        }
        return result
    }

    /// Save name, description and aliases. Returns the person as stored.
    ///
    /// - Throws: `.nameTaken` if a name or alias belongs to somebody else.
    @discardableResult
    public func updatePerson(_ person: Person) async throws -> Person {
        let person = person.normalized
        guard !person.identifier.isEmpty else {
            throw PicDBError.faceRecognition("Enter the name of the person.")
        }
        return try await withPersonTables {
            try await transaction(duplicate: person.identifier) { db in
                let others = try await persons(on: db).filter { $0.id != person.id }
                for name in person.allNames {
                    if let other = others.first(where: { $0.isNamed(name) }) {
                        throw PicDBError.nameTaken(name, person: other.identifier)
                    }
                }
                let updated = try await db.query("""
                    UPDATE persons SET identifier = \(person.identifier),
                      description = \(person.description)
                    WHERE id = \(person.id) RETURNING id
                    """, logger: logger).collect(Int.self)
                guard !updated.isEmpty else {
                    throw PicDBError.unknownEntity("The person does not exist any more.")
                }
                if try await hasAliases(on: db) {
                    _ = try await db.query(
                        "DELETE FROM person_aliases WHERE person = \(person.id)", logger: logger)
                    _ = try await db.query("""
                        INSERT INTO person_aliases (alias, person)
                        SELECT unnest(\(person.aliases)::text[]), \(person.id)::int
                        """, logger: logger)
                } else if !person.aliases.isEmpty {
                    throw PicDBError.personTablesMissing
                }
                return person
            }
        }
    }

    /// Pictures in which the person was identified, by path, with tags.
    public func pictures(withPerson personID: Int, limit: Int? = nil) async throws
        -> [PictureRecord] {
        let pictures = try await withPersonTables {
            try await read { db in
                try await db.query("""
                    SELECT id, identifier, path, description, hash FROM pictures
                    WHERE id IN (SELECT picture FROM faces WHERE person = \(personID))
                    ORDER BY path LIMIT \(limit)
                    """, logger: logger).pictures()
            }
        }
        return try await withTags(pictures).sortedByPath()
    }

    /// Delete a person. The faces stay, without the name; rejections and
    /// aliases of the person go.
    public func deletePerson(_ personID: Int) async throws {
        try await withPersonTables {
            try await transaction { db in
                _ = try await db.query("DELETE FROM persons WHERE id = \(personID)",
                                       logger: logger)
            }
        }
    }
}

/// Embeddings in the database: little-endian 32-bit floats.
enum Embedding {
    static func encode(_ values: [Float]) -> ByteBuffer {
        var buffer = ByteBufferAllocator().buffer(capacity: values.count * 4)
        for value in values { buffer.writeInteger(value.bitPattern, endianness: .little) }
        return buffer
    }

    static func decode(_ buffer: ByteBuffer) -> [Float] {
        buffer.withUnsafeReadableBytes { bytes in
            (0..<bytes.count / 4).map {
                Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(
                    fromByteOffset: $0 * 4, as: UInt32.self)))
            }
        }
    }
}

extension PostgresRowSequence {
    /// Rows of `id, picture, person, x, y, width, height, embedding`.
    func faces() async throws -> [FaceRecord] {
        var result: [FaceRecord] = []
        for try await (id, picture, person, x, y, width, height, embedding)
            in decode((Int, Int, Int?, Double, Double, Double, Double, ByteBuffer).self) {
            result.append(FaceRecord(
                id: id, pictureID: picture, personID: person,
                box: CGRect(x: x, y: y, width: width, height: height),
                embedding: Embedding.decode(embedding)))
        }
        return result
    }
}
