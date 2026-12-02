// Search pictures by a description of what they show ("beach at sunset"),
// following ImageSearch's text search: MobileCLIP-S0 embeds texts and images
// into the same space, so a text can be compared with every picture.
// Everything runs on this Mac; nothing here uses the network.

import CoreGraphics
import Foundation

public enum ContentSearch {
    /// Stored with every picture; change it whenever the model or the
    /// preprocessing changes, so pictures are analyzed again.
    public static let modelID = "mobileclip-s0.1"

    /// Minimum cosine of text and picture. A fitting picture is usually at
    /// 0.19...0.28, others at 0.0...0.17, typically 0.1.
    public static let matchThreshold: Float = 0.15

    /// The model crops to 256 x 256; the short side stays above that.
    private static let inputPixels = 512

    private static let imageModel = EmbeddingModel(
        "MobileCLIP-S0-Image", input: "image", output: "final_emb_1")
    /// The CPU is fast enough for one text; the GPU logs warnings on Intel.
    private static let textModel = EmbeddingModel(
        "MobileCLIP-S0-Text", input: "text", output: "final_emb_1", computeUnits: .cpuOnly)
    private static let tokenizer = Result { try CLIPTokenizer.installed() }

    public static var isAvailable: Bool {
        imageModel.model != nil && textModel.model != nil && (try? tokenizer.get()) != nil
    }

    /// - Throws: `.contentSearch` when the models cannot be used.
    public static func requireModels() throws {
        guard !isAvailable else { return }
        throw PicDBError.contentSearch(
            "The models for the content filter are not installed. "
            + "Run “make content-models” in the PicDB sources, then restart PicDB.")
    }

    /// Embedding of a description, unit length.
    public static func embedding(ofText text: String) async throws -> [Float] {
        try requireModels()
        let tokenizer = try tokenizer.get()
        guard !tokenizer.tokenize(text).isEmpty,
              let result = FaceRecognition.normalized(
                try textModel.embedding(forTokens: tokenizer.encode(text)))
        else { throw PicDBError.contentSearch("Describe what the pictures show.") }
        return result
    }

    /// Embedding of an image file, unit length.
    public static func embedding(ofImageAt url: URL) async throws -> [Float] {
        try requireModels()
        let image = try ImageLoading.displayImage(at: url, maxPixelSize: inputPixels)
        guard let result = FaceRecognition.normalized(
            try imageModel.embedding(for: image, cropAndScale: .centerCrop))
        else { throw EmbeddingModel.Failure() }
        return result
    }

    /// How texts and images are embedded; tests use their own.
    public struct Engine: Sendable {
        public var prepare: @Sendable () throws -> Void
        public var text: @Sendable (String) async throws -> [Float]
        public var image: @Sendable (URL) async throws -> [Float]

        public init(prepare: @escaping @Sendable () throws -> Void = {},
                    text: @escaping @Sendable (String) async throws -> [Float],
                    image: @escaping @Sendable (URL) async throws -> [Float]) {
            self.prepare = prepare
            self.text = text
            self.image = image
        }

        public static let mobileCLIP = Engine(
            prepare: ContentSearch.requireModels,
            text: ContentSearch.embedding(ofText:), image: ContentSearch.embedding(ofImageAt:))
    }
}
