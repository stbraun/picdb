// Text in pictures, recognized by Vision on the Mac (no network). Stored in
// table picture_text (Repository+Text.swift) for the filter field Text.

import CoreGraphics
import Foundation
import Vision

public enum TextRecognition {
    /// Stored with the text; change it when the recognition changes, so
    /// `picdb-tool recognize-text` analyzes the pictures again.
    public static let recognizerID = "vision-accurate-1"
    /// Recognizer of text corrected by the user: kept by later recognition
    /// runs unless the file changes.
    public static let editedID = "edited"

    /// Longest side of the analyzed image: enough for small print, bounded
    /// memory for huge files (PSB).
    static let maxPixelSize = 4096

    /// Whether the path names a local image (no videos, no web addresses).
    public static func canRecognize(_ path: String) -> Bool {
        FaceRecognition.canSearch(path)
    }

    /// The text of an image file, one line per recognized line, top to
    /// bottom; "" if there is none. Pass it to `Repository.recognizeText`
    /// by name, not as a closure in a default argument (see
    /// `FaceRecognition.detectFaces(at:)`).
    public static func recognize(at url: URL) async throws -> String {
        try await recognize(in: ImageLoading.displayImage(at: url, maxPixelSize: maxPixelSize))
    }

    public static func recognize(in image: CGImage) async throws -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let observations = try await request.perform(on: image)
        return observations
            .compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// LIKE patterns for the filter: every word must occur, any case.
    /// `\`, `%` and `_` in a word match themselves.
    public static func patterns(forWords text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map { word in
            var escaped = ""
            for character in word {
                if character == "\\" || character == "%" || character == "_" { escaped.append("\\") }
                escaped.append(character)
            }
            return "%" + escaped + "%"
        }
    }
}
