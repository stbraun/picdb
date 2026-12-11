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

    @Test func videosAndRemoteFilesAreNotRecognized() {
        #expect(TextRecognition.canRecognize("/a/b.jpg"))
        #expect(!TextRecognition.canRecognize("/a/b.mov"))
        #expect(!TextRecognition.canRecognize("https://example.com/b.jpg"))
    }
}
