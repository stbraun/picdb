// Persons and faces. A face gets a person only when the user says so;
// matches found by face recognition are suggestions and not stored.

import Foundation
import NIOCore
import PostgresNIO

extension PicDBError {
    static let personTablesMissing = PicDBError.faceRecognition(
        "This database lacks tables for face recognition. Run scripts/migrate_persons.sql, "
        + "scripts/migrate_face_rejections.sql, scripts/migrate_person_aliases.sql and "
        + "scripts/migrate_ignored_faces.sql on it (see README).")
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

    /// Fill in the identified persons and the number of faces nobody named
    /// yet, apart from those marked as not relevant. Like
    /// `persons(inPicture:)`, this does nothing in a database without the
    /// person tables.
    func withPersonNames(_ pictures: [PictureRecord]) async throws -> [PictureRecord] {
        guard !pictures.isEmpty else { return pictures }
        let ids = pictures.map(\.id)
        do {
            let (named, unnamed) = try await read { db in
                let ignored = try await ignoredFaceIDs(on: db, inPictures: ids)
                let rows = try await db.query("""
                    SELECT f.id, f.picture, p.id, p.identifier
                    FROM faces f LEFT JOIN persons p ON p.id = f.person
                    WHERE f.picture = ANY(\(ids))
                    """, logger: logger)
                var named: [Int: [Int: String]] = [:]
                var unnamed: [Int: Int] = [:]
                for try await (face, picture, person, name)
                    in rows.decode((Int, Int, Int?, String?).self) {
                    if let person, let name {
                        named[picture, default: [:]][person] = name
                    } else if !ignored.contains(face) {
                        unnamed[picture, default: 0] += 1
                    }
                }
                return (named, unnamed)
            }
            return pictures.map { picture in
                var picture = picture
                let persons = named[picture.id] ?? [:]
                picture.personNames = persons.values.sorted {
                    $0.localizedStandardCompare($1) == .orderedAscending
                }
                picture.personIDs = persons.keys.sorted()
                picture.unnamedFaces = unnamed[picture.id] ?? 0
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
                let ignored = try await ignoredFaceIDs(on: db, inPictures: [pictureID])
                return try await db.query("""
                    SELECT id, picture, person, x, y, width, height, embedding FROM faces
                    WHERE picture = \(pictureID) ORDER BY width * height DESC, id
                    """, logger: logger).faces().map { face in
                        var face = face
                        face.isIgnored = ignored.contains(face.id)
                        return face
                    }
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
    /// else, rejected for this person or marked as not relevant are never
    /// suggested.
    public func matches(forPerson personID: Int,
                        threshold: Float = FaceRecognition.matchThreshold)
        async throws -> [PersonMatch] {
        let references = try await identifiedFaces(of: personID)
        let identified = Set(references.map(\.pictureID))
        let matrix = FaceRecognition.References(references.map(\.embedding))
        let best = try await withPersonTables { try await read { db in
            var best: [Int: PersonMatch] = [:]
            let ignored = try await ignoredFaceIDs(on: db)
            let rows = try await db.query("""
                SELECT f.id, f.picture, f.embedding
                FROM faces f JOIN face_scans s ON s.picture = f.picture
                WHERE s.model = \(FaceRecognition.modelID) AND f.person IS NULL
                  AND NOT EXISTS (SELECT 1 FROM face_rejections r
                                  WHERE r.face = f.id AND r.person = \(personID))
                """, logger: logger)
            for try await (id, picture, data) in rows.decode((Int, Int, ByteBuffer).self) {
                guard !identified.contains(picture), !ignored.contains(id) else { continue }
                let similarity = matrix.bestSimilarity(to: Embedding.decode(data))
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
    ) async throws -> ScanReport {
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
        let report = try await scan(
            pictures, known: stamps, parallelism: parallelism, analyze: detector,
            save: { faces, id, stamp in try await saveFaces(faces, ofPicture: id, stamp: stamp) },
            progress: progress)
        logger.info("Face scan: \(report.scanned) pictures scanned, \(report.skipped.count) skipped")
        for (path, reason) in report.skipped {
            logger.warning("Not searched for faces: \(path) (\(reason))")
        }
        return report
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

    /// Replace the faces of a picture, keeping identifications, rejections
    /// and not-relevant marks where the face is still there. Does nothing if this scan is stored already, so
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
            let keepsIgnored = try await hasIgnoredFaces(on: db)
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
                    if keepsIgnored {
                        _ = try await db.query("""
                            INSERT INTO ignored_faces (face)
                            SELECT \(id)::int FROM ignored_faces WHERE face = \(earlier.id)
                            """, logger: logger)
                    }
                }
            }
            let oldIDs = old.map(\.id)
            _ = try await db.query("DELETE FROM faces WHERE id = ANY(\(oldIDs))", logger: logger)
        } }
    }

    // MARK: Identification

    /// Identify a face: the person with this name or alias, created if
    /// necessary. A face marked as not relevant becomes relevant.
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
                try await unignore([faceID], on: db)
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
                let named = try await db.query("""
                    SELECT id FROM faces WHERE id = ANY(\(faceIDs)) AND person = \(personID)
                    """, logger: logger).collect(Int.self)
                try await unignore(named, on: db)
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

    /// Mark a face as not relevant (a bystander, or no face at all), or
    /// take the mark back. A face marked as not relevant loses its name.
    public func setFaceIgnored(_ faceID: Int, _ ignored: Bool) async throws {
        try await withPersonTables {
            try await transaction { db in
                guard try await hasIgnoredFaces(on: db) else {
                    throw PicDBError.personTablesMissing
                }
                guard ignored else {
                    try await unignore([faceID], on: db)
                    return
                }
                let updated = try await db.query("""
                    UPDATE faces SET person = NULL WHERE id = \(faceID) RETURNING id
                    """, logger: logger).collect(Int.self)
                guard !updated.isEmpty else {
                    throw PicDBError.unknownEntity("The picture has changed. Open it again.")
                }
                _ = try await db.query("""
                    INSERT INTO ignored_faces (face) VALUES (\(faceID)) ON CONFLICT DO NOTHING
                    """, logger: logger)
            }
        }
    }

    /// Whether the database has the table of faces marked as not relevant
    /// (later migration). Asked first, because a failed query would end the
    /// transaction.
    func hasIgnoredFaces(on db: PostgresConnection) async throws -> Bool {
        try await db.query("SELECT to_regclass('ignored_faces') IS NOT NULL", logger: logger)
            .collect(Bool.self).first ?? false
    }

    /// Faces marked as not relevant, of the given pictures or all; none
    /// without the table.
    func ignoredFaceIDs(on db: PostgresConnection, inPictures pictureIDs: [Int]? = nil)
        async throws -> Set<Int> {
        guard try await hasIgnoredFaces(on: db) else { return [] }
        let query: PostgresQuery = if let pictureIDs {
            """
            SELECT i.face FROM ignored_faces i JOIN faces f ON f.id = i.face
            WHERE f.picture = ANY(\(pictureIDs))
            """
        } else {
            "SELECT face FROM ignored_faces"
        }
        return Set(try await db.query(query, logger: logger).collect(Int.self))
    }

    /// Take back the not-relevant mark of faces; nothing without the table.
    private func unignore(_ faceIDs: [Int], on db: PostgresConnection) async throws {
        guard !faceIDs.isEmpty, try await hasIgnoredFaces(on: db) else { return }
        _ = try await db.query("DELETE FROM ignored_faces WHERE face = ANY(\(faceIDs))",
                               logger: logger)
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
            let count = bytes.count / 4
            #if _endian(little)
            // One copy instead of a conversion per value: fast in debug builds.
            return [Float](unsafeUninitializedCapacity: count) { values, initialized in
                UnsafeMutableRawBufferPointer(values)
                    .copyMemory(from: UnsafeRawBufferPointer(rebasing: bytes[..<(count * 4)]))
                initialized = count
            }
            #else
            return (0..<count).map {
                Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(
                    fromByteOffset: $0 * 4, as: UInt32.self)))
            }
            #endif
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
