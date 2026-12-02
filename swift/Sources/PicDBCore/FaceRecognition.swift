// Face recognition, following ImageSearch's person criterion: Vision finds
// faces, InsightFace MobileFaceNet (Core ML) turns each into an embedding.
// Everything runs on this Mac; nothing here uses the network.
//
// The model is installed by `make face-model`, not bundled, because its
// license allows non-commercial research use only.

import CoreGraphics
import CoreML
import Foundation
import Vision

/// A face found in an image.
public struct DetectedFace: Sendable, Equatable {
    /// Relative to the upright image (0...1), upper-left origin.
    public var box: CGRect
    /// Unit length.
    public var embedding: [Float]

    public init(box: CGRect, embedding: [Float]) {
        self.box = box
        self.embedding = embedding
    }
}

public enum FaceRecognition {
    /// Stored with every scan; change it whenever the model, the detection
    /// or the preprocessing changes, so pictures are scanned again.
    public static let modelID = "insightface-mbf.1"

    /// Minimum cosine of two embeddings to suggest the same person. Same
    /// person: typically 0.4...0.8, different people: below 0.2.
    public static let matchThreshold: Float = 0.35

    /// Longest side of the decoded image, large enough for group photos.
    static let inputPixels = 1600
    /// Smaller faces cannot be recognized reliably.
    static let minimumFaceSide: CGFloat = 40

    public static let modelURL = URL.applicationSupportDirectory
        .appending(path: "PicDB/Models/InsightFace-MBF.mlmodelc")

    public static var isAvailable: Bool { FaceModel.shared.model != nil }

    /// - Throws: `.faceRecognition` when the model cannot be used.
    public static func requireModel() throws {
        guard !isAvailable else { return }
        throw PicDBError.faceRecognition(
            "The face recognition model is not installed. "
            + "Run “make face-model” in the PicDB sources, then restart PicDB.")
    }

    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "mpg", "mpeg", "wmv"]

    /// Whether the path names a local image (faces in videos are not searched).
    public static func canSearch(_ path: String) -> Bool {
        guard let url = try? MediaFiles.localFileURL(for: path) else { return false }
        return !videoExtensions.contains(url.pathExtension.lowercased())
    }

    /// Identifies the version of a file by size and modification date.
    static func stamp(of url: URL) throws -> String {
        let values = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (values[.size] as? NSNumber)?.int64Value ?? 0
        let date = (values[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(size):\(Int64(date * 1000))"
    }

    /// Faces in an image file, largest first. Pass it to
    /// `Repository.scanFaces` by name: as a closure in a default argument it
    /// crashed (Swift 6.3, "freed pointer was not the last allocation").
    public static func detectFaces(at url: URL) async throws -> [DetectedFace] {
        try requireModel()
        return try await detectFaces(
            in: ImageLoading.displayImage(at: url, maxPixelSize: inputPixels))
    }

    static func detectFaces(in image: CGImage) async throws -> [DetectedFace] {
        let size = CGSize(width: image.width, height: image.height)
        let candidates = try await DetectFaceLandmarksRequest().perform(on: image)
            .map { ($0, $0.boundingBox.toImageCoordinates(size, origin: .upperLeft)) }
            .filter { min($0.1.width, $0.1.height) >= minimumFaceSide }
            .sorted { $0.1.width * $0.1.height > $1.1.width * $1.1.height }
        var faces: [DetectedFace] = []
        for (observation, box) in candidates {
            try Task.checkCancellation()
            guard let landmarks = fivePoints(observation, imageSize: size),
                  let aligned = FaceAlignment.alignedFace(in: image, landmarks: landmarks),
                  let embedding = normalized(try FaceModel.shared.embedding(for: aligned))
            else { continue }
            faces.append(DetectedFace(
                box: CGRect(x: box.minX / size.width, y: box.minY / size.height,
                            width: box.width / size.width, height: box.height / size.height),
                embedding: embedding))
        }
        return faces
    }

    static func normalized(_ values: [Float]) -> [Float]? {
        let norm = similarity(values, values).squareRoot()
        return norm > 0 && norm.isFinite ? values.map { $0 / norm } : nil
    }

    /// Cosine of two unit-length embeddings; -1 if they do not fit together.
    public static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return -1 }
        return a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                var sum: Float = 0
                for index in a.indices { sum += a[index] * b[index] }
                return sum
            }
        }
    }

    /// Overlap of two boxes: intersection over union, 0...1.
    static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let shared = a.intersection(b)
        guard !shared.isNull else { return 0 }
        let area = shared.width * shared.height
        let union = a.width * a.height + b.width * b.height - area
        return union > 0 ? area / union : 0
    }

    /// Persons for newly detected faces of a picture, taken from its earlier
    /// faces: the same place, or the same embedding after a crop. Every
    /// earlier face names at most one new face.
    static func carryOver(_ old: [(face: DetectedFace, person: Int)],
                          to new: [DetectedFace]) -> [Int?] {
        var pairs: [(old: Int, new: Int, score: CGFloat)] = []
        for (i, named) in old.enumerated() {
            for (j, face) in new.enumerated() {
                let place = overlap(named.face.box, face.box)
                let likeness = CGFloat(similarity(named.face.embedding, face.embedding))
                if place >= 0.4 || likeness >= 0.5 { pairs.append((i, j, max(place, likeness))) }
            }
        }
        var result = [Int?](repeating: nil, count: new.count)
        var used = Set<Int>()
        for pair in pairs.sorted(by: { $0.score > $1.score })
        where result[pair.new] == nil && used.insert(pair.old).inserted {
            result[pair.new] = old[pair.old].person
        }
        return result
    }

    /// Eye centers, nose tip and mouth corners in pixels (upper-left
    /// origin), in the order of `FaceAlignment.template`.
    private static func fivePoints(_ face: FaceObservation, imageSize: CGSize) -> [CGPoint]? {
        guard let landmarks = face.landmarks else { return nil }
        func points(_ region: FaceObservation.Landmarks2D.Region) -> [CGPoint] {
            region.pointsInImageCoordinates(imageSize, origin: .upperLeft)
        }
        func center(_ points: [CGPoint]) -> CGPoint? {
            guard !points.isEmpty else { return nil }
            let count = CGFloat(points.count)
            return CGPoint(x: points.map(\.x).reduce(0, +) / count,
                           y: points.map(\.y).reduce(0, +) / count)
        }
        let pupilA = points(landmarks.leftPupil).first ?? center(points(landmarks.leftEye))
        let pupilB = points(landmarks.rightPupil).first ?? center(points(landmarks.rightEye))
        let lips = points(landmarks.outerLips)
        guard let eyeA = pupilA, let eyeB = pupilB,
              let nose = points(landmarks.noseCrest).max(by: { $0.y < $1.y })
                ?? center(points(landmarks.nose)),
              let mouthLeft = lips.min(by: { $0.x < $1.x }),
              let mouthRight = lips.max(by: { $0.x < $1.x })
        else { return nil }
        // Ordered by image position, so mirrored conventions cannot swap them.
        let (left, right) = eyeA.x <= eyeB.x ? (eyeA, eyeB) : (eyeB, eyeA)
        return [left, right, nose, mouthLeft, mouthRight]
    }
}

/// The Core ML model, loaded once. `MLModel` predictions are thread-safe.
private final class FaceModel: @unchecked Sendable {
    static let shared = FaceModel()
    let model: MLModel?

    private init() { model = try? MLModel(contentsOf: FaceRecognition.modelURL) }

    func embedding(for face: CGImage) throws -> [Float] {
        guard let model,
              let constraint = model.modelDescription.inputDescriptionsByName["face"]?.imageConstraint
        else { throw PicDBError.faceRecognition("The face recognition model cannot be used.") }
        let pixels = try MLFeatureValue(cgImage: face, constraint: constraint, options: [
            .cropAndScale: VNImageCropAndScaleOption.scaleFill.rawValue])
        let output = try model.prediction(from: MLDictionaryFeatureProvider(
            dictionary: ["face": pixels]))
        guard let array = output.featureValue(for: "embedding")?.multiArrayValue,
              array.dataType == .float32 else {
            throw PicDBError.faceRecognition("The face recognition model gave an unexpected result.")
        }
        return array.withUnsafeBufferPointer(ofType: Float.self) { Array($0.prefix(array.count)) }
    }
}

/// Aligns faces to the 112 × 112 ArcFace template InsightFace expects. All
/// points are in pixels with an upper-left origin.
enum FaceAlignment {
    static let side = 112

    /// Left eye, right eye, nose tip, left and right mouth corner.
    static let template: [CGPoint] = [
        CGPoint(x: 38.2946, y: 51.6963), CGPoint(x: 73.5318, y: 51.5014),
        CGPoint(x: 56.0252, y: 71.7366),
        CGPoint(x: 41.5493, y: 92.3655), CGPoint(x: 70.7299, y: 92.2041),
    ]

    /// Rotation, uniform scale and translation:
    /// u = a·x − b·y + tx, v = b·x + a·y + ty.
    struct Similarity {
        var a: Double, b: Double, tx: Double, ty: Double

        func apply(_ p: CGPoint) -> CGPoint {
            CGPoint(x: a * p.x - b * p.y + tx, y: b * p.x + a * p.y + ty)
        }
    }

    /// Least-squares transform mapping `source` onto `target`.
    static func estimate(from source: [CGPoint], to target: [CGPoint]) -> Similarity? {
        guard source.count == target.count, source.count >= 2 else { return nil }
        let n = Double(source.count)
        let sx = source.reduce(0) { $0 + $1.x } / n, sy = source.reduce(0) { $0 + $1.y } / n
        let tx = target.reduce(0) { $0 + $1.x } / n, ty = target.reduce(0) { $0 + $1.y } / n
        var dot = 0.0, cross = 0.0, norm = 0.0
        for (s, t) in zip(source, target) {
            let x = s.x - sx, y = s.y - sy, u = t.x - tx, v = t.y - ty
            dot += x * u + y * v
            cross += x * v - y * u
            norm += x * x + y * y
        }
        guard norm > 1e-9 else { return nil }
        let a = dot / norm, b = cross / norm
        return Similarity(a: a, b: b, tx: tx - a * sx + b * sy, ty: ty - b * sx - a * sy)
    }

    /// The face with these five landmarks as a 112 × 112 image.
    static func alignedFace(in image: CGImage, landmarks: [CGPoint]) -> CGImage? {
        guard let t = estimate(from: landmarks, to: template),
              let context = CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.interpolationQuality = .high
        // CoreGraphics has a lower-left origin: flip source and target.
        let h = Double(image.height), s = Double(side)
        context.concatenate(CGAffineTransform(
            a: t.a, b: -t.b, c: t.b, d: t.a,
            tx: t.tx - t.b * h, ty: s - t.a * h - t.ty))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}
