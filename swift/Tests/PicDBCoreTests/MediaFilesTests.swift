import Foundation
import Testing
@testable import PicDBCore
import PicDBTestSupport

/// A class suite: one instance per test, so `deinit` removes its directory.
@Suite final class MediaFilesTests {
    let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("picdb-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func file(_ relative: String, _ contents: String = "img") throws -> String {
        let url = directory.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url)
        return url.path
    }

    @Test func propertiesOfAnImage() async throws {
        let url = directory.appendingPathComponent("wide.jpg")
        try TestImages.writeJPEG(to: url, width: 40, height: 30)
        let properties = try await MediaFiles.properties(of: url.path)
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int
        #expect(properties == PictureProperties(fileSize: size ?? -1, width: 40, height: 30))
    }

    @Test func propertiesOfARotatedImageAreAsDisplayed() async throws {
        let url = directory.appendingPathComponent("rotated.jpg")
        try TestImages.writeJPEG(to: url, width: 40, height: 30, orientation: 6)
        let properties = try await MediaFiles.properties(of: url.path)
        #expect(properties.width == 30 && properties.height == 40)
    }

    @Test func propertiesWithoutPictureSize() async throws {
        let path = try file("broken.jpg", "not a picture")
        #expect(try await MediaFiles.properties(of: path)
                == PictureProperties(fileSize: 13, width: nil, height: nil))
        let video = try file("broken.mov", "not a video")
        #expect(try await MediaFiles.properties(of: video).width == nil)
        await #expect(throws: (any Error).self) {
            try await MediaFiles.properties(of: self.directory.path + "/gone.jpg")
        }
    }

    @Test func propertiesDisplayText() {
        #expect(PictureProperties(fileSize: 10, width: 4, height: 3).displayText.hasSuffix(
            " · 4 × 3 pixels"))
        #expect(!PictureProperties(fileSize: 10).displayText.contains("pixels"))
    }

    @Test func hashMatchesPython() throws {
        // test_hash_picture: same bytes, same digest as hashlib.sha256.
        let path = try file("picture.jpg", "picture contents")
        #expect(try MediaFiles.hash(contentsOf: path)
                == "48551902ce9f7df17880c3ed98a8e6ab3f91675aa0c8c079ba62c68fd5a219a7")
    }

    @Test func hashOfLargeFileSpansChunks() throws {
        let url = directory.appendingPathComponent("big.bin")
        try Data(repeating: 0x61, count: 3 * (1 << 20) + 7).write(to: url)
        // hashlib.sha256(b'a' * (3 * (1 << 20) + 7)).hexdigest()
        #expect(try MediaFiles.hash(contentsOf: url.path)
                == "7d8aedf62548b6943c912ca5192d7a2c13322cd689d7a47d4b3944b4bb2e30c6")
    }

    @Test func scanSortsAcrossDirectoriesBeforeLimit() throws {
        // test_scan_folder_for_new_media_sorts_across_directories_before_limit
        _ = try file("z_dir/b.jpg")
        let first = try file("a_dir/a.jpg")
        let result = try MediaFiles.newMedia(in: directory.path, recursive: true,
                                             existing: [], limit: 1)
        #expect(result == [first])
    }

    @Test func scanSkipsRegisteredOtherTypesAndSubfoldersWhenFlat() throws {
        let registered = try file("one.JPG")
        let fresh = try file("two.heic")
        _ = try file("notes.txt")
        _ = try file(".jpg")  // no extension, like os.path.splitext
        _ = try file("sub/three.png")
        let flat = try MediaFiles.newMedia(in: directory.path + "/", recursive: false,
                                           existing: [registered], limit: 10)
        #expect(flat == [fresh])
        let deep = try MediaFiles.newMedia(in: directory.path, recursive: true,
                                           existing: [registered], limit: 10)
        #expect(deep == [directory.path + "/sub/three.png", fresh])
    }

    @Test func scanWithZeroLimitFindsNothing() throws {
        _ = try file("a.jpg")
        #expect(try MediaFiles.newMedia(in: directory.path, recursive: true,
                                        existing: [], limit: 0) == [])
    }

    @Test func fileExtensionFollowsSplitext() {
        #expect(MediaFiles.fileExtension(of: "a.JPG") == "jpg")
        #expect(MediaFiles.fileExtension(of: "archive.tar.gz") == "gz")
        #expect(MediaFiles.fileExtension(of: ".jpg") == nil)
        #expect(MediaFiles.fileExtension(of: "..hidden.png") == "png")
        #expect(MediaFiles.fileExtension(of: "README") == nil)
    }

    @Test func missingPictures() throws {
        // test_retrieve_missing_pictures
        let existing = try file("existing.jpg")
        let picture1 = PictureRecord(id: 1, identifier: "pic1", path: existing)
        let picture2 = PictureRecord(id: 2, identifier: "pic2",
                                     path: directory.appendingPathComponent("missing.jpg").path)
        let remote = PictureRecord(id: 3, identifier: "web", path: "https://example.com/a.jpg")
        let fileURL = PictureRecord(id: 4, identifier: "url",
                                    path: URL(fileURLWithPath: existing).absoluteString)
        #expect(MediaFiles.missing([picture1, picture2, remote, fileURL]) == [picture2])
    }

    @Test func missingPicturesReportProgress() async throws {
        let existing = try file("existing.jpg")
        let pictures = (0..<250).map {
            PictureRecord(id: $0, identifier: "p\($0)",
                          path: $0 % 50 == 0 ? existing : "/nonexistent/\($0).jpg")
        }
        let reports = Reports()
        let missing = try await MediaFiles.missing(pictures) { done, total in
            await reports.add(done, total)
        }
        #expect(missing.count == 245)
        let seen = await reports.values
        #expect(seen.allSatisfy { $0.total == 250 })
        #expect(seen.last?.done == 250)
        #expect(seen.map(\.done) == seen.map(\.done).sorted())
    }

    @Test func missingPicturesCanBeCancelled() async throws {
        let pictures = [PictureRecord(id: 1, identifier: "a", path: "/nonexistent/a.jpg")]
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await MediaFiles.missing(pictures) { _, _ in }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func remoteReferencesCannotBeLocalFiles() {
        #expect(throws: PicDBError.self) {
            try MediaFiles.localFileURL(for: "ftp://host/a.jpg")
        }
    }
}

private actor Reports {
    var values: [(done: Int, total: Int)] = []
    func add(_ done: Int, _ total: Int) { values.append((done, total)) }
}
