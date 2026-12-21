import Foundation
import Testing
@testable import PicDBCore

@Suite struct FileNumberingTests {
    @Test func padsToTheWidestNumber() {
        #expect(FileNumbering.paddedNames(["img-1.jpg", "img-10.jpg", "img-100.jpg", "img-2.jpg"])
                == ["img-001.jpg", "img-010.jpg", "img-100.jpg", "img-002.jpg"])
    }

    @Test func onlyTheLastNumberChanges() {
        #expect(FileNumbering.paddedNames(["IMG_2024_5-edit.jpg", "IMG_2024_10-edit.jpg"])
                == ["IMG_2024_05-edit.jpg", "IMG_2024_10-edit.jpg"])
    }

    @Test func eachPrefixAndSuffixHasItsOwnWidth() {
        #expect(FileNumbering.paddedNames(["a1.jpg", "a100.jpg", "b2.jpg", "b20-x.jpg", "b3.jpg"])
                == ["a001.jpg", "a100.jpg", "b2.jpg", "b20-x.jpg", "b3.jpg"])
    }

    @Test func theExtensionDoesNotCount() {
        #expect(FileNumbering.paddedNames(["x1.jpg", "x10.PNG", "x3"])
                == ["x01.jpg", "x10.PNG", "x03"])
    }

    @Test func keepsNamesWithoutNumbersAndNeverShortens() {
        #expect(FileNumbering.paddedNames(["cover.jpg", "img-007.jpg", "img-12.jpg"])
                == ["cover.jpg", "img-007.jpg", "img-012.jpg"])
    }

    private func picture(_ id: Int, _ path: String, identifier: String? = nil) -> PictureRecord {
        PictureRecord(id: id, identifier: identifier ?? (path as NSString).lastPathComponent,
                      path: path, hash: "")
    }

    @Test func planRenamesAndCarriesTheIdentifierAlong() {
        let pictures = [picture(1, "/p/img-1.jpg"),
                        picture(2, "/p/img-10.jpg", identifier: "Beach"),
                        picture(3, "/q/img-100.jpg"),
                        picture(4, "file:///p/img-5.jpg")]
        let plan = FileNumbering.plan(for: pictures, registered: []) {
            !$0.contains("/img-0")  // the old files exist, the new names are free
        }
        #expect(plan.unchanged == 1)
        #expect(plan.skipped.isEmpty)
        #expect(plan.renames.map(\.newPath)
                == ["/p/img-001.jpg", "/p/img-010.jpg", "file:///p/img-005.jpg"])
        #expect(plan.renames.map(\.identifier) == ["img-001.jpg", "Beach", "img-005.jpg"])
        #expect(FileNumbering.newPaths(for: pictures) == plan.renames.map(\.newPath))
    }

    @Test func planSkipsFilesWhoseNewNameIsTaken() {
        let pictures = [picture(1, "/p/a1.jpg"), picture(2, "/p/b1.jpg"), picture(3, "/p/c1.jpg"),
                        picture(4, "/p/d1.jpg"), picture(5, "/p/d01.jpg"),
                        picture(6, "https://example.com/e1.jpg"),
                        picture(7, "/p/a10.jpg"), picture(8, "/p/b10.jpg"),
                        picture(9, "/p/c10.jpg"), picture(10, "/p/d100.jpg")]
        let onDisk: Set = ["/p/b1.jpg", "/p/b01.jpg", "/p/c1.jpg", "/p/d1.jpg", "/p/d01.jpg"]
        let plan = FileNumbering.plan(for: pictures, registered: ["/p/c01.jpg"],
                                      fileExists: onDisk.contains)
        #expect(plan.renames.map(\.newName) == ["d001.jpg"])
        #expect(plan.skipped.map(\.picture.id) == [1, 2, 3, 5, 6])
        #expect(plan.skipped.map(\.reason) == [
            "file not found", "b01.jpg exists already", "c01.jpg belongs to another picture",
            "d001.jpg is the new name of another file", "not a local file"])
    }
}
