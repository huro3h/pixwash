import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import Security

nonisolated struct ExportResult: Sendable {
    let data: Data
    let size: PixelSize
    let fileURL: URL
}

nonisolated enum ImageExporter {
    enum Failure: LocalizedError {
        case renderFailed
        case encodeFailed

        var errorDescription: String? {
            switch self {
            case .renderFailed: "画像の合成に失敗しました。"
            case .encodeFailed: "画像の書き出しに失敗しました。"
            }
        }
    }

    private static let ciContext = CIContext()

    static let exportDirectory = FileManager.default.temporaryDirectory
        .appending(path: "Export", directoryHint: .isDirectory)

    @concurrent
    static func concealed(_ image: CGImage, effect: ConcealEffect) async -> CGImage? {
        conceal(image, effect: effect)
    }

    @concurrent
    static func export(_ photo: LoadedPhoto, key: ExportKey) async throws -> ExportResult {
        let target = key.settings.outputSize(for: photo.size)
        let sdr = try edited(photo.full, to: target, strokes: key.strokes)
        let keepsHDR = key.settings.keepsHDR && photo.hasHDR && key.settings.format.supportsGainMap
        let data: Data
        if keepsHDR, let decoded = ImageDecoder.hdrImage(photo.data, maxPixelSize: target.longEdge) {
            let hdr = try edited(decoded, to: target, strokes: key.strokes)
            data = try encodeHDR(sdr: sdr, hdr: hdr, settings: key.settings, sourceData: photo.data)
        } else {
            data = try encode(sdr, settings: key.settings, sourceData: photo.data)
        }
        let url = try write(data, fileExtension: key.settings.format.fileExtension)
        return ExportResult(data: data, size: PixelSize(sdr), fileURL: url)
    }

    private static func edited(_ image: CGImage, to target: PixelSize, strokes: [MosaicStroke]) throws -> CGImage {
        var image = image
        if target != PixelSize(image) {
            guard let resized = resize(image, to: target) else { throw Failure.renderFailed }
            image = resized
        }
        if !strokes.isEmpty {
            guard let composed = compose(base: image, strokes: strokes) else { throw Failure.renderFailed }
            image = composed
        }
        return image
    }

    static func clearExportDirectory() {
        try? FileManager.default.removeItem(at: exportDirectory)
    }

    private static func conceal(_ image: CGImage, effect: ConcealEffect) -> CGImage? {
        let input = CIImage(cgImage: image)
        let amount = max(2, CGFloat(PixelSize(image).longEdge) * effect.fraction)
        let output: CIImage?
        switch effect.kind {
        case .mosaic:
            let filter = CIFilter.pixellate()
            filter.inputImage = input.clampedToExtent()
            filter.scale = Float(amount)
            filter.center = .zero
            output = filter.outputImage
        case .blur:
            let filter = CIFilter.gaussianBlur()
            filter.inputImage = input.clampedToExtent()
            filter.radius = Float(amount)
            output = filter.outputImage
        }
        guard let output = output?.cropped(to: input.extent) else { return nil }
        let concealed = ciContext.createCGImage(output, from: input.extent, format: isHDR(image) ? .RGBAh : .RGBA8,
                                                colorSpace: drawableColorSpace(of: image))
        return concealed.map { preservingHeadroom(of: image, in: $0) }
    }

    private static func compose(base: CGImage, strokes: [MosaicStroke]) -> CGImage? {
        let width = base.width
        let height = base.height
        guard let context = makeContext(width: width, height: height, like: base) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        context.draw(base, in: rect)
        var concealed: [ConcealEffect: CGImage] = [:]
        for run in MosaicRun.runs(of: strokes) {
            guard let mosaic = concealed[run.effect] ?? conceal(base, effect: run.effect),
                  let mask = mask(for: run.strokes, width: width, height: height) else { return nil }
            concealed[run.effect] = mosaic
            context.saveGState()
            context.clip(to: rect, mask: mask)
            context.draw(mosaic, in: rect)
            context.restoreGState()
        }
        return context.makeImage().map { preservingHeadroom(of: base, in: $0) }
    }

    private static func mask(for strokes: [MosaicStroke], width: Int, height: Int) -> CGImage? {
        guard let maskContext = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        maskContext.translateBy(x: 0, y: CGFloat(height))
        maskContext.scaleBy(x: 1, y: -1)
        maskContext.setFillColor(gray: 1, alpha: 1)
        maskContext.setStrokeColor(gray: 1, alpha: 1)
        let unit = CGFloat(max(width, height))
        for stroke in strokes {
            stroke.draw(in: maskContext, unit: unit)
        }
        return maskContext.makeImage()
    }

    private static func resize(_ image: CGImage, to size: PixelSize) -> CGImage? {
        guard let context = makeContext(width: size.width, height: size.height, like: image) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        return context.makeImage().map { preservingHeadroom(of: image, in: $0) }
    }

    private static func makeContext(width: Int, height: Int, like image: CGImage) -> CGContext? {
        if isHDR(image) {
            return CGContext(data: nil, width: width, height: height, bitsPerComponent: 16, bytesPerRow: 0,
                             space: drawableColorSpace(of: image),
                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                 | CGBitmapInfo.floatComponents.rawValue
                                 | CGImageByteOrderInfo.order16Little.rawValue)
        }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: drawableColorSpace(of: image),
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    private static func drawableColorSpace(of image: CGImage) -> CGColorSpace {
        if isHDR(image) {
            return CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
        }
        if let space = image.colorSpace, space.model == .rgb, space.supportsOutput {
            return space
        }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }

    static func isHDR(_ image: CGImage) -> Bool {
        guard let space = image.colorSpace else { return false }
        return CGColorSpaceUsesExtendedRange(space) || CGColorSpaceUsesITUR_2100TF(space)
    }

    private static func preservingHeadroom(of source: CGImage, in image: CGImage) -> CGImage {
        let headroom = source.contentHeadroom
        guard isHDR(image), headroom >= 1 else { return image }
        return CGImageCreateCopyWithContentHeadroom(headroom, image) ?? image
    }

    private static func encode(_ image: CGImage, settings: ExportSettings, sourceData: Data) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData, settings.format.utType.identifier as CFString, 1, nil
        ) else { throw Failure.encodeFailed }

        var properties = metadata(for: image, settings: settings, sourceData: sourceData)
        if settings.format == .jpeg {
            properties[kCGImageDestinationLossyCompressionQuality] = settings.jpegQuality
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.encodeFailed }
        return output as Data
    }

    private static func encodeHDR(sdr: CGImage, hdr: CGImage, settings: ExportSettings, sourceData: Data) throws -> Data {
        let properties = metadata(for: sdr, settings: settings, sourceData: sourceData)
        let base = CIImage(cgImage: sdr).settingProperties(properties as [AnyHashable: Any])
        let options: [CIImageRepresentationOption: Any] = [
            .hdrImage: CIImage(cgImage: hdr),
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): settings.jpegQuality,
        ]
        guard let colorSpace = sdr.colorSpace,
              let data = ciContext.jpegRepresentation(of: base, colorSpace: colorSpace, options: options) else {
            throw Failure.encodeFailed
        }
        return data
    }

    private static func metadata(for image: CGImage, settings: ExportSettings, sourceData: Data) -> [CFString: Any] {
        var properties: [CFString: Any] = [:]
        if !settings.stripMetadata {
            properties = carriedMetadata(from: sourceData, size: PixelSize(image))
        }
        properties[kCGImagePropertyOrientation] = 1
        return properties
    }

    private static func carriedMetadata(from data: Data, size: PixelSize) -> [CFString: Any] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let original = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return [:] }
        var properties: [CFString: Any] = [:]
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary] {
            properties[key] = original[key]
        }
        if var tiff = original[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = size.width
            exif[kCGImagePropertyExifPixelYDimension] = size.height
            properties[kCGImagePropertyExifDictionary] = exif
        }
        return properties
    }

    private static func write(_ data: Data, fileExtension: String) throws -> URL {
        try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
        let url = exportDirectory.appending(path: "\(randomFileName()).\(fileExtension)")
        try data.write(to: url)
        return url
    }

    private static func randomFileName() -> String {
        let characters = Array("abcdefghijkmnpqrstuvwxyz23456789")
        let length = secureRandom(in: 16...30)
        return String((0..<length).map { _ in characters[secureRandom(in: 0...(characters.count - 1))] })
    }

    private static func secureRandom(in range: ClosedRange<Int>) -> Int {
        let count = UInt32(range.count)
        let limit = UInt32.max - UInt32.max % count
        while true {
            var value: UInt32 = 0
            let status = withUnsafeMutableBytes(of: &value) {
                SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!)
            }
            guard status == errSecSuccess else { return Int.random(in: range) }
            if value < limit {
                return range.lowerBound + Int(value % count)
            }
        }
    }
}
