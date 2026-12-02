// A Core ML model that maps an image or text to one embedding. Models are
// installed into Application Support (make face-model, make content-models)
// and not bundled with the app because of their licenses.

import CoreGraphics
import CoreML
import Foundation
import Vision

/// Loaded once; `MLModel` predictions are thread-safe.
final class EmbeddingModel: @unchecked Sendable {
    static let folder = URL.applicationSupportDirectory.appending(path: "PicDB/Models")

    let model: MLModel?
    private let input: String
    private let output: String

    init(_ name: String, input: String, output: String, computeUnits: MLComputeUnits = .all) {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        model = try? MLModel(contentsOf: Self.folder.appending(path: name + ".mlmodelc"),
                             configuration: configuration)
        self.input = input
        self.output = output
    }

    struct Failure: Error, CustomStringConvertible {
        let description = "The recognition model cannot be used or gave an unexpected result."
    }

    /// Core ML scales the image to the model's input size.
    func embedding(for image: CGImage, cropAndScale: VNImageCropAndScaleOption) throws -> [Float] {
        guard let constraint = model?.modelDescription.inputDescriptionsByName[input]?
            .imageConstraint else { throw Failure() }
        return try embedding(MLFeatureValue(cgImage: image, constraint: constraint,
                                            options: [.cropAndScale: cropAndScale.rawValue]))
    }

    /// For a model whose input is an Int32 array of shape [1, tokens.count].
    func embedding(forTokens tokens: [Int32]) throws -> [Float] {
        let array = try MLMultiArray(shape: [1, NSNumber(value: tokens.count)], dataType: .int32)
        array.withUnsafeMutableBufferPointer(ofType: Int32.self) { buffer, _ in
            for (index, token) in tokens.enumerated() { buffer[index] = token }
        }
        return try embedding(MLFeatureValue(multiArray: array))
    }

    private func embedding(_ value: MLFeatureValue) throws -> [Float] {
        guard let result = try model?.prediction(from: MLDictionaryFeatureProvider(
            dictionary: [input: value])).featureValue(for: output)?.multiArrayValue,
              result.dataType == .float32 else { throw Failure() }
        return result.withUnsafeBufferPointer(ofType: Float.self) { Array($0.prefix(result.count)) }
    }
}
