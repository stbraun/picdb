// The filter by content: tokenizer, database with a fake engine, and the
// real models (if installed) with photos that ship with macOS.

import Foundation
import Testing
@testable import PicDBCore
import PicDBTestSupport

@Suite(.enabled(if: (try? CLIPTokenizer.installed()) != nil))
struct CLIPTokenizerTests {
    @Test func matchesReferenceTokens() throws {
        let tokenizer = try CLIPTokenizer.installed()
        // From OpenAI's clip.tokenize.
        #expect(tokenizer.tokenize("a photo of a cat") == [320, 1125, 539, 320, 2368])
        #expect(tokenizer.tokenize("  Beach   at\nSUNSET!") == tokenizer.tokenize("beach at sunset !"))
        let long = tokenizer.encode(Array(repeating: "cat", count: 200).joined(separator: " "))
        #expect(long.count == CLIPTokenizer.contextLength && long.last == CLIPTokenizer.endOfText)
        #expect(!tokenizer.tokenize("Café am Strand, 東京").isEmpty)
    }
}

@Suite(.serialized) final class ContentRepositoryTests: Sendable {
    let db = TestDatabase()
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("picdb-content-\(UUID().uuidString)")

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        db.clear()
    }

    /// The content of a file is its embedding: "1,0".
    static let engine = ContentSearch.Engine(text: { _ in [1, 0] }, image: { url in
        try String(contentsOf: url, encoding: .utf8).split(separator: ",").map { Float($0)! }
    })

    private func picture(_ repo: Repository, _ content: String, ext: String = "jpg",
                         description: String? = nil) async throws -> PictureRecord {
        let identifier = db.name("P")
        let url = folder.appendingPathComponent(identifier + "." + ext)
        try Data(content.utf8).write(to: url)
        return try await repo.addPicture(NewPicture(identifier: identifier, path: url.path,
                                                    description: description))
    }

    @Test func filterByContent() async throws {
        try await Repository.withRepository(TestDatabase.parameters) { [self] repo in
            let good = try await picture(repo, "0.6,0.8")
            let best = try await picture(repo, "1,0", description: "x")
            let poor = try await picture(repo, "0.1,0.99")
            let video = try await picture(repo, "1,0", ext: "mov")
            let missing = try await repo.addPicture(NewPicture(
                identifier: db.name("P"), path: "/UT/gone/\(db.name("P")).jpg"))
            var filter = PictureFilter(path: "%" + db.prefix + "%", limit: 1)
            #expect(try await repo.picturesToScan(matching: filter).count == 5)  // not limited
            filter.limit = nil

            let before = try await repo.pictures(matching: filter, content: [1, 0])
            #expect(before.pictures.isEmpty && before.notAnalyzed == 4)  // without the video

            let all = try await repo.picturesToScan(matching: filter)
            let report = try await repo.scanContent(of: all, engine: Self.engine)
            #expect(report.scanned == 3 && Array(report.skipped.keys) == [missing.path])
            #expect(try await repo.scanContent(of: all, engine: Self.engine).scanned == 0)

            let found = try await repo.pictures(matching: filter, content: [1, 0])
            #expect(found.pictures.map(\.id) == [best.id, good.id])
            #expect(found.notAnalyzed == 1)
            _ = (poor, video)

            // Limit and other criteria apply.
            filter.limit = 1
            #expect(try await repo.pictures(matching: filter, content: [1, 0])
                .pictures.map(\.id) == [best.id])
            filter.description = "y"
            #expect(try await repo.pictures(matching: filter, content: [1, 0]).pictures.isEmpty)
            filter = PictureFilter(path: "%" + db.prefix + "%", limit: nil)

            // A changed file is analyzed again; deleting a picture is fine.
            try Data("0,1,0".utf8).write(to: URL(fileURLWithPath: best.path))
            #expect(try await repo.scanContent(of: all, engine: Self.engine).scanned == 1)
            #expect(try await repo.pictures(matching: filter, content: [1, 0])
                .pictures.map(\.id) == [good.id])  // also: another vector size never matches
            try await repo.deletePicture(good)
            #expect(try await repo.scanContent(of: all, engine: Self.engine)
                .skipped[good.path] == "deleted meanwhile")
            #expect(try await repo.pictures(matching: filter, content: [1, 0]).pictures.isEmpty)
        }
    }
}

@Suite(.enabled(if: ContentSearch.isAvailable))
struct RealContentTests {
    static let photos = [
        ("Zebras", "zebras"), ("Flamingos", "pink birds standing in water"),
        ("Beach", "a sandy beach with the ocean"), ("Moon", "the moon"),
        ("Galaxy", "stars in space"), ("Frog", "a frog"),
        ("Forest in Mist", "a foggy forest"), ("Mojave Night", "desert at night"),
    ]
    static func url(_ name: String) -> URL {
        URL(fileURLWithPath: "/Library/Desktop Pictures/\(name).jpg")
    }
    static var hasPhotos: Bool {
        photos.allSatisfy { FileManager.default.fileExists(atPath: url($0.0).path) }
    }

    @Test func emptyTextIsRefused() async {
        await #expect(throws: PicDBError.contentSearch("Describe what the pictures show.")) {
            _ = try await ContentSearch.embedding(ofText: "  ")
        }
    }

    /// Through a scan with the real engine, as the app uses it.
    @Test(.enabled(if: hasPhotos)) func descriptionsFindTheirPhotos() async throws {
        let db = TestDatabase()
        defer { db.clear() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(db.prefix)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await Repository.withRepository(TestDatabase.parameters) { repo in
            for (name, _) in Self.photos {
                let copy = folder.appendingPathComponent(name + ".jpg")
                try FileManager.default.copyItem(at: Self.url(name), to: copy)
                _ = try await repo.addPicture(NewPicture(identifier: db.prefix + name, path: copy.path))
            }
            let filter = PictureFilter(path: "%" + db.prefix + "%", limit: nil)
            let report = try await repo.scanContent(
                of: repo.picturesToScan(matching: filter), engine: .mobileCLIP)
            #expect(report.scanned == Self.photos.count)
            for (name, text) in Self.photos {
                let found = try await repo.pictures(
                    matching: filter, content: ContentSearch.embedding(ofText: text)).pictures
                print("CONTENT \(text): \(found.map { $0.identifier.dropFirst(db.prefix.count) })")
                #expect(found.first?.identifier == db.prefix + name, "\(text)")
                #expect(found.count <= 3, "\(text)")
            }
        }
    }
}
