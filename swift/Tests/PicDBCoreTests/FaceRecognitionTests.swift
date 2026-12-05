// Face recognition: the rules, and persons and faces in pictest. Detection
// is replaced by fixed faces. Real photos: PICDB_TEST_FACES=folder, with
// files named person_anything.jpg, one face each.

import CoreGraphics
import Foundation
import Testing
@testable import PicDBCore
import PicDBTestSupport

@Suite struct FaceRuleTests {
    private func face(_ x: Double, _ embedding: [Float]) -> DetectedFace {
        DetectedFace(box: CGRect(x: x, y: 0, width: 0.1, height: 0.1), embedding: embedding)
    }

    @Test func referencesFindTheMostSimilar() {
        let references = [[1, 0, 0], [0.6, 0.8, 0], [0, 0, 1, 0]] as [[Float]]
        let matrix = FaceRecognition.References(references)
        for face in [[0, 1, 0], [0.8, 0.6, 0], [-1, 0, 0]] as [[Float]] {
            let expected = references.map { FaceRecognition.similarity($0, face) }.max()!
            #expect(abs(matrix.bestSimilarity(to: face) - expected) < 1e-6)
        }
        #expect(matrix.bestSimilarity(to: [0, 0, 0, 1]) == 0)  // the one of length 4
        #expect(matrix.bestSimilarity(to: [1, 0]) == -1)
        #expect(matrix.bestSimilarity(to: []) == -1)
        #expect(FaceRecognition.References([]).bestSimilarity(to: [1, 0, 0]) == -1)
        #expect(FaceRecognition.similarity([1, 2], [1]) == -1)
    }

    @Test func embeddingsSurviveEncoding() {
        let values: [Float] = [0, -1.5, 0.25, .pi]
        #expect(Embedding.decode(Embedding.encode(values)) == values)
    }

    @Test func similarity() {
        #expect(FaceRecognition.similarity([1, 0], [1, 0]) == 1)
        #expect(FaceRecognition.similarity([1, 0], [0, 1]) == 0)
        #expect(FaceRecognition.similarity([1], [1, 0]) == -1)
        #expect(FaceRecognition.normalized([0, 0]) == nil)
        #expect(FaceRecognition.normalized([3, 4]) == [0.6, 0.8])
    }

    @Test func alignmentRecoversRotationAndScale() throws {
        let source = FaceAlignment.template.map {
            CGPoint(x: 2 * $0.y + 30, y: -2 * $0.x + 500)
        }
        let t = try #require(FaceAlignment.estimate(from: source, to: FaceAlignment.template))
        for (from, to) in zip(source, FaceAlignment.template) {
            let mapped = t.apply(from)
            #expect(abs(mapped.x - to.x) < 1e-6 && abs(mapped.y - to.y) < 1e-6)
        }
    }

    @Test func namesFollowPlaceOrLikeness() {
        let old = [face(0, [1, 0, 0]), face(0.5, [0, 1, 0])]
        // First: same place. Second: moved, same embedding. Third: new.
        let new = [face(0.01, [0, 0, 1]), face(0.8, [0, 1, 0]), face(0.3, [0, 0, 1])]
        #expect(FaceRecognition.carryOver(old, to: new) == [0, 1, nil])
        #expect(FaceRecognition.carryOver(old, to: []) == [])
    }

    @Test func onlyLocalImagesAreSearched() {
        #expect(FaceRecognition.canSearch("/a/b.JPG"))
        #expect(!FaceRecognition.canSearch("/a/b.MOV"))
        #expect(!FaceRecognition.canSearch("https://example.com/b.jpg"))
    }
}

@Suite(.serialized) final class PersonRepositoryTests: Sendable {
    let db = TestDatabase()
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("picdb-faces-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        db.clear()
    }

    private func with(_ body: @Sendable (Repository) async throws -> Void) async throws {
        try await Repository.withRepository(TestDatabase.parameters, body)
    }

    /// A picture whose file has this content.
    private func picture(_ repo: Repository, _ content: String) async throws -> PictureRecord {
        let identifier = db.name("P")
        let url = folder.appendingPathComponent(identifier + ".jpg")
        try Data(content.utf8).write(to: url)
        return try await repo.addPicture(NewPicture(identifier: identifier, path: url.path))
    }

    /// The content of a file is the list of its embeddings: "1,0;0,1".
    private static let detector: Repository.FaceDetector = { url in
        try String(contentsOf: url, encoding: .utf8).split(separator: ";").enumerated().map {
            DetectedFace(box: CGRect(x: Double($0) * 0.3, y: 0.1, width: 0.2, height: 0.2),
                         embedding: $1.split(separator: ",").map { Float($0)! })
        }
    }

    private func scan(_ repo: Repository, _ pictures: [PictureRecord]) async throws
        -> ScanReport {
        try await repo.scanFaces(of: pictures.map { ($0.id, $0.path) }, detector: Self.detector)
    }

    @Test func identifyAndMatch() async throws {
        try await with { [self] repo in
            let a = try await picture(repo, "1,0,0,0")
            let similar = try await picture(repo, "0,0,1,0;0.8,0.6,0,0")
            let closer = try await picture(repo, "0.96,0.28,0,0")
            let other = try await picture(repo, "0,1,0,0")
            let namedOther = try await picture(repo, "1,0,0,0")
            let none = try await picture(repo, "")
            let all = [a, similar, closer, other, namedOther, none]
            #expect(try await scan(repo, all).scanned == 6)
            #expect(try await scan(repo, all).scanned == 0)  // all current

            let name = db.name("Person")
            let face = try #require(try await repo.faces(forPicture: a.id).first)
            let person = try await repo.identifyFace(face.id, as: "  \(name) ")
            #expect(person.identifier == name)
            let otherFace = try #require(try await repo.faces(forPicture: namedOther.id).first)
            _ = try await repo.identifyFace(otherFace.id, as: db.name("Person"))

            var matches = try await repo.matches(forPerson: person.id)
            let ours = Set(all.map(\.id))
            matches.removeAll { !ours.contains($0.pictureID) }
            #expect(matches.map(\.pictureID) == [a.id, closer.id, similar.id])
            #expect(matches[0].similarity == nil && matches[1].similarity != nil)

            try await repo.confirmFaces([matches[1].faceID, otherFace.id], as: person.id)
            let confirmed = try await repo.identifiedFaces(of: person.id)
            #expect(Set(confirmed.map(\.pictureID)) == [a.id, closer.id])

            // The same name again is the same person.
            #expect(try await repo.identifyFace(face.id, as: name).id == person.id)
            try await repo.removeIdentification(ofFace: face.id)
            #expect(try await repo.faces(forPicture: a.id)[0].personID == nil)
            #expect(try await repo.allPersons().contains { $0.id == person.id })
        }
    }

    @Test func rejectedFacesAreNotSuggested() async throws {
        try await with { [self] repo in
            let a = try await picture(repo, "1,0,0,0,0")
            let b = try await picture(repo, "0.96,0.28,0,0,0;0.8,0.6,0,0,0")
            let c = try await picture(repo, "0.8,0.6,0,0,0")
            _ = try await scan(repo, [a, b, c])
            let face = try await repo.faces(forPicture: a.id)[0]
            let anna = try await repo.identifyFace(face.id, as: db.name("Person"))
            func matches() async throws -> [PersonMatch] {
                try await repo.matches(forPerson: anna.id).filter { $0.similarity != nil }
            }
            let first = try await matches()
            #expect(first.map(\.pictureID) == [b.id, c.id])
            try await repo.rejectPerson(anna.id, faceIDs: first.map(\.faceID), identifiedIn: [])
            // The other face of b is still similar; c is gone.
            let second = try await matches()
            #expect(second.map(\.pictureID) == [b.id])
            #expect(second[0].faceID != first[0].faceID)
            #expect(try await repo.rejections(forPicture: c.id) == [first[1].faceID: [anna.id]])

            // Still suggested for somebody else.
            let other = try await repo.identifyFace(second[0].faceID, as: db.name("Person"))
            #expect(try await repo.matches(forPerson: other.id).contains {
                $0.pictureID == c.id && $0.similarity != nil
            })

            // A changed file keeps the rejection, also with a new face id.
            try Data("0.8,0.6,0,0,0;0,0,0,0,1".utf8).write(to: URL(fileURLWithPath: c.path))
            _ = try await scan(repo, [c])
            #expect(try await matches().isEmpty)
            let cFace = try #require(try await repo.rejections(forPicture: c.id).keys.first)
            #expect(cFace != first[1].faceID)

            // Naming the face takes the rejection back.
            _ = try await repo.identifyFace(cFace, as: anna.identifier)
            #expect(try await repo.rejections(forPicture: c.id).isEmpty)

            // Confirmed pictures lose the name.
            try await repo.rejectPerson(anna.id, faceIDs: [], identifiedIn: [c.id])
            #expect(try await repo.persons(inPicture: c.id).isEmpty)
            #expect(try await repo.rejections(forPicture: c.id) == [cFace: [anna.id]])
            try await repo.confirmFaces([cFace], as: anna.id)
            #expect(try await repo.rejections(forPicture: c.id).isEmpty)
            #expect(try await repo.persons(inPicture: a.id) == [anna])
        }
    }

    @Test func ignoredFacesAreNeitherCountedNorSuggested() async throws {
        try await with { [self] repo in
            let a = try await picture(repo, "1,0,0,0,0")
            let b = try await picture(repo, "0.96,0.28,0,0,0;0,0,1,0,0")
            _ = try await scan(repo, [a, b])
            let anna = try await repo.identifyFace(
                try await repo.faces(forPicture: a.id)[0].id, as: db.name("Person"))
            func suggested() async throws -> [Int] {
                try await repo.matches(forPerson: anna.id).filter { $0.similarity != nil }
                    .map(\.pictureID)
            }
            func unnamed() async throws -> Int {
                try await repo.pictures(ids: [b.id])[0].unnamedFaces
            }
            let faces = try await repo.faces(forPicture: b.id)
            #expect(faces.map(\.isIgnored) == [false, false])
            #expect(try await suggested() == [b.id])
            #expect(try await unnamed() == 2)

            // A bystander: not counted.
            try await repo.setFaceIgnored(faces[1].id, true)
            #expect(try await unnamed() == 1)
            #expect(try await suggested() == [b.id])

            // A named face marked as not relevant loses its name; it is not suggested.
            _ = try await repo.identifyFace(faces[0].id, as: anna.identifier)
            try await repo.setFaceIgnored(faces[0].id, true)
            let ignored = try await repo.faces(forPicture: b.id)
            #expect(ignored.map(\.isIgnored) == [true, true])
            #expect(ignored.map(\.personID) == [nil, nil])
            #expect(try await repo.pictures(ids: [b.id])[0].personNames.isEmpty)
            #expect(try await unnamed() == 0)
            #expect(try await suggested().isEmpty)

            // A changed file keeps the mark, also with a new face id.
            try Data("0.96,0.28,0,0,0;0,0,1,0,0;0,0,0,0,1".utf8)
                .write(to: URL(fileURLWithPath: b.path))
            #expect(try await scan(repo, [b]).scanned == 1)
            let rescanned = try await repo.faces(forPicture: b.id)
            #expect(rescanned.map(\.isIgnored) == [true, true, false])
            #expect(rescanned[0].id != faces[0].id)
            #expect(try await unnamed() == 1)

            // Naming a face, or taking the mark back, counts it again.
            _ = try await repo.identifyFace(rescanned[0].id, as: anna.identifier)
            try await repo.setFaceIgnored(rescanned[1].id, false)
            #expect(try await repo.faces(forPicture: b.id).map(\.isIgnored)
                    == [false, false, false])
            #expect(try await unnamed() == 2)
        }
    }

    @Test func personDetailsAndAliases() async throws {
        try await with { [self] repo in
            let a = try await picture(repo, "1,0,0,0,0,0,0,0;0,1,0,0,0,0,0,0")
            let b = try await picture(repo, "1,0,0,0,0,0,0,0")
            _ = try await scan(repo, [a, b])
            let faces = try await repo.faces(forPicture: a.id)
            let karl = try await repo.identifyFace(faces[0].id, as: db.name("Karl"))
            let bob = try await repo.identifyFace(faces[1].id, as: db.name("Bob"))
            let (opa, boss) = (db.name("Opa"), db.name("Boss"))

            let saved = try await repo.updatePerson(Person(
                id: karl.id, identifier: karl.identifier, description: " from Berlin ",
                aliases: [" \(opa) ", "", opa.uppercased(), karl.identifier.lowercased(), boss]))
            #expect(saved == Person(id: karl.id, identifier: karl.identifier,
                                    description: "from Berlin", aliases: [boss, opa]))
            #expect(try await repo.allPersons().first { $0.id == karl.id } == saved)
            #expect(try await repo.persons(inPicture: a.id).contains(saved))

            // Names and aliases are unique together, in any case.
            func taken(_ name: String, by owner: String, _ person: Person) async {
                await #expect(throws: PicDBError.nameTaken(name, person: owner)) {
                    try await repo.updatePerson(person)
                }
            }
            await taken(opa.uppercased(), by: karl.identifier,
                        Person(id: bob.id, identifier: opa.uppercased()))
            await taken(opa.lowercased(), by: karl.identifier,
                        Person(id: bob.id, identifier: bob.identifier, aliases: [opa.lowercased()]))
            await taken(bob.identifier.uppercased(), by: bob.identifier,
                        Person(id: karl.id, identifier: karl.identifier,
                               aliases: [bob.identifier.uppercased()]))
            #expect(try await repo.allPersons().first { $0.id == karl.id } == saved)  // rolled back

            // An alias names its person, in any case; nobody is added.
            let bFace = try await repo.faces(forPicture: b.id)[0]
            #expect(try await repo.identifyFace(bFace.id, as: opa.uppercased()) == saved)
            #expect(try await repo.pictures(withPerson: karl.id).map(\.id).sorted() == [a.id, b.id].sorted())
            #expect(try await repo.pictures(withPerson: karl.id, limit: 1).count == 1)
            #expect(try await repo.pictures(withPerson: bob.id).map(\.id) == [a.id])

            // Swapping name and alias is possible; saving without clears them.
            let swapped = try await repo.updatePerson(Person(
                id: karl.id, identifier: opa, aliases: [karl.identifier]))
            #expect(swapped.aliases == [karl.identifier] && swapped.description == nil)

            try await repo.deletePerson(karl.id)
            let reused = try await repo.updatePerson(Person(
                id: bob.id, identifier: bob.identifier, aliases: [opa]))  // free again
            #expect(reused.aliases == [opa])
        }
    }

    /// A database before migrate_person_aliases.sql: no aliases, no error.
    @Test func aliasesWithoutTheirTable() async throws {
        try await with { repo in
            try await repo.transaction { db in
                #expect(try await repo.hasAliases(on: db))
                // Only for this transaction: the table is out of sight.
                _ = try await db.query("SET LOCAL search_path TO pg_catalog", logger: repo.logger)
                #expect(try await !repo.hasAliases(on: db))
                #expect(try await repo.aliases(on: db).isEmpty)
            }
        }
    }

    @Test func groupsWithPersons() async throws {
        try await with { [self] repo in
            let parent = try await repo.addGroup(NewGroup(identifier: db.name("G")))
            let child = try await repo.addGroup(NewGroup(identifier: db.name("G"), parentID: parent.id))
            let other = try await repo.addGroup(NewGroup(identifier: db.name("G")))
            let empty = try await repo.addGroup(NewGroup(identifier: db.name("G")))
            let a = try await picture(repo, "1,0,0,0,0,0,0")
            let b = try await picture(repo, "0,1,0,0,0,0,0")
            let unconfirmed = try await picture(repo, "1,0,0,0,0,0,0")
            _ = try await scan(repo, [a, b, unconfirmed])
            try await repo.addPicture(a.id, toGroup: child.id)
            try await repo.addPicture(b.id, toGroup: other.id)
            try await repo.addPicture(unconfirmed.id, toGroup: empty.id)
            let anna = try await repo.identifyFace(
                try await repo.faces(forPicture: a.id)[0].id, as: db.name("Anna"))
            let bob = try await repo.identifyFace(
                try await repo.faces(forPicture: b.id)[0].id, as: db.name("Bob"))
            func groups(_ persons: [Int]?) async throws -> [Int] {
                try await repo.groups(matching: db.prefix + "%", anyPerson: persons).map(\.id)
            }
            #expect(try await groups([anna.id]) == [parent.id, child.id])
            #expect(try await groups([bob.id]) == [other.id])
            #expect(try await groups([anna.id, bob.id]) == [parent.id, child.id, other.id])
            #expect(try await groups([]).isEmpty)  // unknown name
            #expect(try await groups(nil) == [parent.id, child.id, other.id, empty.id])
        }
    }

    @Test func loadedPicturesCountUnnamedFaces() async throws {
        try await with { [self] repo in
            let a = try await picture(repo, "1,0,0,0,0;0,1,0,0,0;0,0,1,0,0")
            let b = try await picture(repo, "0,0,0,1,0")
            _ = try await scan(repo, [a, b])
            let faces = try await repo.faces(forPicture: a.id)
            let anna = try await repo.identifyFace(faces[0].id, as: db.name("Anna"))
            let loaded = try await repo.pictures(ids: [a.id, b.id]).sorted { $0.id < $1.id }
            #expect(loaded.map(\.personIDs) == [[anna.id], []])
            #expect(loaded.map(\.personNames) == [[anna.identifier], []])
            #expect(loaded.map(\.unnamedFaces) == [2, 1])
        }
    }

    @Test func renameAndDeletePersons() async throws {
        try await with { [self] repo in
            let a = try await picture(repo, "1,0,0,0,0,0")
            let b = try await picture(repo, "0,1,0,0,0,0")
            _ = try await scan(repo, [a, b])
            let face = try await repo.faces(forPicture: a.id)[0]
            let other = try await repo.faces(forPicture: b.id)[0]
            let anna = try await repo.identifyFace(face.id, as: db.name("Anna"))
            let bob = try await repo.identifyFace(other.id, as: db.name("Bob"))
            try await repo.rejectPerson(anna.id, faceIDs: [other.id], identifiedIn: [])

            let name = db.name("Anne")
            #expect(try await repo.updatePerson(Person(id: anna.id, identifier: " \(name) ")).identifier == name)
            #expect(try await repo.persons(inPicture: a.id).map(\.identifier) == [name])
            #expect(try await repo.pictures(ids: [a.id])[0].personNames == [name])
            // Own name in another case is fine, somebody else's is not.
            _ = try await repo.updatePerson(Person(
                id: anna.id, identifier: name.replacingOccurrences(of: "Anne", with: "ANNE")))
            for taken in [bob.identifier, bob.identifier.replacingOccurrences(of: "Bob", with: "BOB")] {
                await #expect(throws: PicDBError.nameTaken(taken, person: bob.identifier)) {
                    try await repo.updatePerson(Person(id: anna.id, identifier: taken))
                }
            }
            await #expect(throws: PicDBError.self) {
                try await repo.updatePerson(Person(id: anna.id, identifier: " "))
            }

            try await repo.deletePerson(anna.id)
            #expect(try await repo.faces(forPicture: a.id).map(\.personID) == [nil])
            #expect(try await repo.rejections(forPicture: b.id).isEmpty)
            #expect(try await repo.persons(inPicture: b.id) == [bob])
            #expect(try await repo.picture(id: a.id) != nil)
            await #expect(throws: PicDBError.unknownEntity("The person does not exist any more.")) {
                try await repo.updatePerson(Person(id: anna.id, identifier: db.name("X")))
            }
        }
    }

    @Test func changedFileKeepsNames() async throws {
        try await with { [self] repo in
            let a = try await picture(repo, "1,0,0,0")
            _ = try await scan(repo, [a])
            let face = try await repo.faces(forPicture: a.id)[0]
            let person = try await repo.identifyFace(face.id, as: db.name("Person"))
            try Data("0.6,0.8,0,0;0,0,1,0".utf8).write(to: URL(fileURLWithPath: a.path))
            #expect(try await scan(repo, [a]).scanned == 1)
            let faces = try await repo.faces(forPicture: a.id)
            #expect(faces.count == 2)
            #expect(faces.map(\.personID).filter { $0 == person.id }.count == 1)
            await #expect(throws: PicDBError.self) {
                try await repo.identifyFace(face.id, as: "UT_gone")  // replaced
            }
            #expect(try await !repo.allPersons().contains { $0.identifier == "UT_gone" })
        }
    }

    @Test func missingFilesAndDeletedPictures() async throws {
        try await with { [self] repo in
            let a = try await picture(repo, "1,0,0,0")
            let gone = try await repo.addPicture(NewPicture(
                identifier: db.name("P"), path: "/UT/gone/\(db.name("P")).jpg"))
            let report = try await scan(repo, [a, gone])
            #expect(report.scanned == 1 && report.skipped[gone.path] == "file not found")
            let face = try await repo.faces(forPicture: a.id)[0]
            _ = try await repo.identifyFace(face.id, as: db.name("Person"))
            try await repo.deletePicture(a)
            #expect(try await repo.faces(forPicture: a.id).isEmpty)
            #expect(try await scan(repo, [a]).skipped[a.path] == "deleted meanwhile")
            await #expect(throws: PicDBError.self) { try await repo.identifyFace(face.id, as: " ") }
        }
    }
}

/// The real detector through a scan, as the app uses it.
@Suite(.enabled(if: FaceRecognition.isAvailable)) struct RealDetectorTests {
    @Test func scansAFileWithoutFaces() async throws {
        let db = TestDatabase()
        defer { db.clear() }
        let icon = URL(fileURLWithPath: #filePath)
            .appendingPathComponent("../../../../resrc/Icon.icns").standardizedFileURL
        try await Repository.withRepository(TestDatabase.parameters) { repo in
            let picture = try await repo.addPicture(NewPicture(
                identifier: db.name("P"), path: icon.absoluteString + "?" + db.prefix))
            let report = try await repo.scanFaces(of: [(picture.id, icon.path)],
                                                  detector: FaceRecognition.detectFaces(at:))
            #expect(report.scanned == 1 && report.skipped.isEmpty)
            #expect(try await repo.faces(forPicture: picture.id).isEmpty)
        }
    }
}

@Suite(.enabled(if: FaceRecognition.isAvailable
                && ProcessInfo.processInfo.environment["PICDB_TEST_FACES"] != nil))
struct RealFaceTests {
    @Test func tellsPersonsApart() async throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PICDB_TEST_FACES"]!)
        var faces: [(person: String, embedding: [Float])] = []
        for url in try FileManager.default.contentsOfDirectory(at: folder,
                                                              includingPropertiesForKeys: nil) {
            let found = try await FaceRecognition.detectFaces(at: url)
            let face = try #require(found.first, "no face in \(url.lastPathComponent)")
            faces.append((String(url.lastPathComponent.prefix { $0 != "_" }), face.embedding))
        }
        for i in faces.indices {
            for j in faces.indices where j > i {
                let value = FaceRecognition.similarity(faces[i].embedding, faces[j].embedding)
                print("REALFACES \(faces[i].person) \(faces[j].person) \(value)")
                #expect((value >= FaceRecognition.matchThreshold)
                        == (faces[i].person == faces[j].person))
            }
        }
    }
}
