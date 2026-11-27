import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated struct LoadedPhoto: Identifiable, Sendable {
    let id = UUID()
    let data: Data
    let full: CGImage
    let preview: CGImage
    let metadata: PhotoMetadata
    let type: UTType?
    let hasHDR: Bool

    var size: PixelSize { PixelSize(full) }
}

nonisolated enum ImageDecoder {
    enum Failure: LocalizedError {
        case unreadable

        var errorDescription: String? { "画像を読み込めませんでした。" }
    }

    static let previewLongEdge = 2048

    @concurrent
    static func decode(_ data: Data) async throws -> LoadedPhoto {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            throw Failure.unreadable
        }
        let longEdge = max(width, height)
        guard let full = orientedImage(source, maxPixelSize: longEdge),
              let preview = orientedImage(source, maxPixelSize: min(longEdge, previewLongEdge)) else {
            throw Failure.unreadable
        }
        return LoadedPhoto(
            data: data,
            full: full,
            preview: preview,
            metadata: PhotoMetadata(properties: properties),
            type: CGImageSourceGetType(source).flatMap { UTType($0 as String) },
            hasHDR: [kCGImageAuxiliaryDataTypeISOGainMap, kCGImageAuxiliaryDataTypeHDRGainMap].contains {
                CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, 0, $0) != nil
            }
        )
    }

    static func hdrImage(_ data: Data, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceDecodeRequest: kCGImageSourceDecodeToHDR,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              ImageExporter.isHDR(image) else { return nil }
        return image
    }

    private static func orientedImage(_ source: CGImageSource, maxPixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
