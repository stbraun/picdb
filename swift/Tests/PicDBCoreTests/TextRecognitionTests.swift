// Text recognition (Vision, local) and the word patterns of the filter.

import Foundation
import Testing
@testable import PicDBCore
import PicDBTestSupport

struct TextRecognitionTests {
    @Test func patternsMatchEveryWordLiterally() {
        #expect(TextRecognition.patterns(forWords: "  exit  Berlin\n") == ["%exit%", "%Berlin%"])
        #expect(TextRecognition.patterns(forWords: "50% a_b c\\d")
                == ["%50\\%%", "%a\\_b%", "%c\\\\d%"])
        #expect(TextRecognition.patterns(forWords: " ").isEmpty)
    }

    @Test func recognizesLinesOfText() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("picdb-text-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try TestImages.writeText(["PICDB 4711", "Hello World"], to: url)

        let text = try await TextRecognition.recognize(at: url)

        #expect(text.split(separator: "\n").count == 2)
        #expect(text.contains("4711"))
        #expect(text.localizedCaseInsensitiveContains("hello world"))
    }

    /// Many callers at once (as picdb-tool's parallel jobs): one runs at a
    /// time, and every one gets its result.
    @Test func parallelCallsAreSerialized() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("picdb-text-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try TestImages.writeText(["GATE 12"], to: url)
        let texts = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 { group.addTask { try await TextRecognition.recognize(at: url) } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(texts.count == 8)
        #expect(texts.allSatisfy { $0.contains("12") })
    }

        @Test func videosAndRemoteFilesAreNotRecognized() {
        #expect(TextRecognition.canRecognize("/a/b.jpg"))
        #expect(!TextRecognition.canRecognize("/a/b.mov"))
        #expect(!TextRecognition.canRecognize("https://example.com/b.jpg"))
    }
}
