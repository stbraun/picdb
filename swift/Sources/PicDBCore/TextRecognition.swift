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

    /// One recognition at a time: Vision's text recognizer crashed (in
    /// TextRecognition, freeing a finished request) when several ran in
    /// parallel (macOS 26.7, picdb-tool after about 7000 files). Loading
    /// the images stays parallel.
    public static func recognize(in image: CGImage) async throws -> String {
        await gate.acquire()
        do {
            try Task.checkCancellation()
            let text = try await recognizeNow(image)
            await gate.release()
            return text
        } catch {
            await gate.release()
            throw error
        }
    }

    private static let gate = Gate()

    private static func recognizeNow(_ image: CGImage) async throws -> String {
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

/// A first-come, first-served lock for async code.
private actor Gate {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        guard busy else {
            busy = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()  // stays busy for the next one
        }
    }
}
