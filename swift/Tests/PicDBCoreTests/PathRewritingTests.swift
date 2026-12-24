import Foundation
import Testing
@testable import PicDBCore

@Suite struct PathRewritingTests {
    private func picture(_ id: Int, _ path: String, identifier: String? = nil,
                         hash: String? = nil) -> PictureRecord {
        PictureRecord(id: id, identifier: identifier ?? (path as NSString).lastPathComponent,
                      path: path, hash: hash)
    }

    private func plan(_ pictures: [PictureRecord], _ rule: PathRewriting.Rule,
                      registered: [String: Int] = [:],
                      existing: Set<String>? = nil) throws -> PathRewriting.Plan {
        try PathRewriting.plan(for: pictures, rule: rule, registered: registered,
                               fileExists: { existing?.contains($0) ?? true })
    }

    @Test func replacesTextInThePath() throws {
        let result = try plan([picture(1, "/Volumes/Old/2024/a.jpg", identifier: "Beach")],
                              .init(find: "/Volumes/Old/", replacement: "/Volumes/New/"))
        #expect(result.changes == [PathRewriting.Change(
            pictureID: 1, oldPath: "/Volumes/Old/2024/a.jpg", newPath: "/Volumes/New/2024/a.jpg",
            oldIdentifier: "Beach", newIdentifier: "Beach")])
    }

    @Test func textIgnoresCaseOnlyWhenAsked() throws {
        let pictures = [picture(1, "/photos/a.jpg")]
        #expect(try plan(pictures, .init(find: "/Photos/", replacement: "/p/")).unchanged == 1)
        #expect(try plan(pictures, .init(find: "/Photos/", replacement: "/p/", ignoresCase: true))
            .changes.map(\.newPath) == ["/p/a.jpg"])
    }

    @Test func regexReplacesWithGroups() throws {
        let result = try plan([picture(1, "/p/2023-05/IMG_1.jpg")],
                              .init(kind: .regex, find: #"/(\d{4})-(\d{2})/"#,
                                    replacement: "/$1/$2/"))
        #expect(result.changes.map(\.newPath) == ["/p/2023/05/IMG_1.jpg"])
    }

    @Test func invalidRegexIsAPatternError() {
        #expect(throws: PicDBError.self) {
            try PathRewriting.validate(.init(kind: .regex, find: "(unclosed"))
        }
    }

    @Test func identifierFollowsTheFileName() throws {
        let result = try plan([picture(1, "/p/old-1.jpg"), picture(2, "/p/old-2.jpg", identifier: "Mine")],
                              .init(find: "old", replacement: "new"))
        #expect(result.changes.map(\.newIdentifier) == ["new-1.jpg", "Mine"])
    }

    @Test func otherIdentifiersChangeOnlyWhenAsked() throws {
        let pictures = [picture(1, "/p/old/a.jpg", identifier: "old a")]
        #expect(try plan(pictures, .init(find: "old", replacement: "new"))
            .changes.map(\.newIdentifier) == ["old a"])
        #expect(try plan(pictures, .init(find: "old", replacement: "new", inIdentifiers: true))
            .changes.map(\.newIdentifier) == ["new a"])
    }

    @Test func changesTheExtension() throws {
        let pictures = [picture(1, "/p/a.TIF"), picture(2, "/p/b.png"), picture(3, "/p.d/c.tif")]
        let result = try plan(pictures, .init(kind: .fileExtension, find: ".tif", replacement: ".jpg"))
        #expect(result.changes.map(\.newPath) == ["/p/a.jpg", "/p.d/c.jpg"])
        #expect(result.changes.map(\.newIdentifier) == ["a.jpg", "c.jpg"])
        #expect(result.unchanged == 1)
    }

    @Test func emptyFromChangesAnyExtension() {
        #expect(PathRewriting.changingExtension(of: "/a/b.png", from: "", to: "heic") == "/a/b.heic")
        #expect(PathRewriting.changingExtension(of: "/a.d/b", from: "", to: "jpg") == "/a.d/b")
        #expect(PathRewriting.changingExtension(of: "/a/.hidden", from: "", to: "jpg") == "/a/.hidden")
        #expect(PathRewriting.changingExtension(of: "file:///a/b%20c.tif", from: "tif", to: "jpg")
                == "file:///a/b%20c.jpg")
    }

    @Test func extensionWithADotOrSlashIsRefused() {
        #expect(throws: PicDBError.self) {
            try PathRewriting.validate(.init(kind: .fileExtension, replacement: "tar.gz"))
        }
    }

    @Test func skipsTakenPathsAndNonMedia() throws {
        let pictures = [picture(1, "/old/a.jpg"), picture(2, "/old/b.jpg"),
                        picture(3, "/x/b.jpg"), picture(4, "/old/c.raw")]
        let result = try plan(pictures, .init(kind: .regex, find: "^/(old|x)/", replacement: "/new/"),
                              registered: ["/new/a.jpg": 9])
        // An extension that stays is kept, even if PicDB would not import it.
        #expect(result.changes.map(\.pictureID) == [2, 4])
        #expect(result.skipped.map(\.reason) == [
            "the new path belongs to another picture",
            "the new path is that of another picture here",
        ])
        let renamed = try plan([picture(1, "/p/a.jpg")],
                               .init(kind: .fileExtension, replacement: "txt"))
        #expect(renamed.skipped.map(\.reason) == ["not a picture or video extension"])
    }

    @Test func marksMissingFiles() throws {
        let result = try plan([picture(1, "/old/a.jpg"), picture(2, "/old/b.jpg")],
                              .init(find: "old", replacement: "new"), existing: ["/new/a.jpg"])
        #expect(result.changes.map(\.fileMissing) == [false, true])
        #expect(result.missingFiles == 1)
        #expect(result.changes(includingMissing: false).map(\.pictureID) == [1])
    }

    @Test func reversedUndoesAndRestoresTheHash() {
        let change = PathRewriting.Change(pictureID: 1, oldPath: "/a.tif", newPath: "/a.jpg",
                                          oldIdentifier: "a.tif", newIdentifier: "a.jpg",
                                          oldHash: "h")
        let back = change.reversed(restoringHash: true)
        #expect((back.oldPath, back.newPath, back.newIdentifier, back.hash)
                == ("/a.jpg", "/a.tif", "a.tif", "h"))
        #expect(change.reversed(restoringHash: false).hash == nil)
    }
}
