// Picture loading via ImageIO, replacing Pillow/psd-tools in
// picdb/uipictures.py (_open_image_for_display, _apply_color_profile).
//
// ImageIO applies EXIF orientation when asked (kCGImageSourceCreateThumbnailWithTransform)
// and keeps the embedded ICC profile on the CGImage, so drawing into an sRGB
// context converts colors; no manual profile handling is needed.

import CoreGraphics
import Foundation
import ImageIO

public enum ImageLoading {
    public enum Error: Swift.Error, CustomStringConvertible {
        case unreadable(URL)
        case undecodable(URL)

        public var description: String {
            switch self {
            case .unreadable(let url): "Cannot open image: \(url.path)"
            case .undecodable(let url): "Cannot decode image: \(url.path)"
            }
        }
    }

    /// Basic facts about an image file as ImageIO sees it.
    public struct Info: Sendable {
        public var typeIdentifier: String?
        public var pixelWidth: Int?
        public var pixelHeight: Int?
        public var bitsPerComponent: Int?
        public var colorModel: String?
        public var profileName: String?
        public var orientation: Int?
        public var imageCount: Int
    }

    public static func info(for url: URL) throws -> Info {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw Error.unreadable(url)
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        return Info(
            typeIdentifier: CGImageSourceGetType(source) as String?,
            pixelWidth: props[kCGImagePropertyPixelWidth] as? Int,
            pixelHeight: props[kCGImagePropertyPixelHeight] as? Int,
            bitsPerComponent: props[kCGImagePropertyDepth] as? Int,
            colorModel: props[kCGImagePropertyColorModel] as? String,
            profileName: props[kCGImagePropertyProfileName] as? String,
            orientation: props[kCGImagePropertyOrientation] as? Int,
            imageCount: CGImageSourceGetCount(source))
    }

    /// Display image with EXIF orientation applied, longest side at most
    /// `maxPixelSize` (nil = full size). The source is never upscaled.
    public static func displayImage(at url: URL, maxPixelSize: Int? = nil) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw Error.unreadable(url)
        }
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let maxPixelSize {
            options[kCGImageSourceThumbnailMaxPixelSize] = maxPixelSize
        } else {
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let width = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
            let height = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
            options[kCGImageSourceThumbnailMaxPixelSize] = max(width, height, 1)
        }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw Error.undecodable(url) }
        return image
    }

    /// Render `image` onto white into an sRGB RGBA8 bitmap of the given size.
    /// Color-managed: an embedded profile (e.g. Adobe RGB) is converted.
    public static func renderSRGB(_ image: CGImage, width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels
    }
}
