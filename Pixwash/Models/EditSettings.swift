import CoreGraphics
import UniformTypeIdentifiers

nonisolated struct MosaicStroke: Equatable, Sendable {
    var points: [CGPoint]
    var width: CGFloat
    var effect: ConcealEffect

    func draw(in context: CGContext, unit: CGFloat) {
        let scaled = points.map { CGPoint(x: $0.x * unit, y: $0.y * unit) }
        let lineWidth = width * unit
        guard let first = scaled.first else { return }
        if scaled.count == 1 {
            context.fillEllipse(in: CGRect(x: first.x - lineWidth / 2, y: first.y - lineWidth / 2,
                                           width: lineWidth, height: lineWidth))
        } else {
            context.setLineWidth(lineWidth)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addLines(between: scaled)
            context.strokePath()
        }
    }
}

nonisolated enum ConcealKind: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    case mosaic, blur

    var id: Self { self }

    var label: String {
        switch self {
        case .mosaic: "モザイク"
        case .blur: "ぼかし"
        }
    }
}

nonisolated struct ConcealEffect: Hashable, Sendable {
    var kind: ConcealKind
    var fraction: CGFloat
}

nonisolated struct MosaicRun: Identifiable, Sendable {
    let id: Int
    let effect: ConcealEffect
    var strokes: [MosaicStroke]

    static func runs(of strokes: [MosaicStroke]) -> [MosaicRun] {
        var runs: [MosaicRun] = []
        for (index, stroke) in strokes.enumerated() {
            if let last = runs.indices.last, runs[last].effect == stroke.effect {
                runs[last].strokes.append(stroke)
            } else {
                runs.append(MosaicRun(id: index, effect: stroke.effect, strokes: [stroke]))
            }
        }
        return runs
    }
}

nonisolated struct PixelSize: Equatable, Sendable {
    var width: Int
    var height: Int

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    init(_ image: CGImage) {
        self.init(width: image.width, height: image.height)
    }

    var longEdge: Int { max(width, height) }

    func scaled(by factor: Double) -> PixelSize {
        PixelSize(width: max(1, Int((Double(width) * factor).rounded())),
                  height: max(1, Int((Double(height) * factor).rounded())))
    }

    var label: String { "\(width) × \(height)" }
}

nonisolated enum ResizeMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case original, longEdge, percent

    var id: Self { self }

    var label: String {
        switch self {
        case .original: "元のまま"
        case .longEdge: "長辺"
        case .percent: "割合"
        }
    }
}

nonisolated enum OutputFormat: String, CaseIterable, Identifiable, Sendable {
    case jpeg, png

    var id: Self { self }

    var label: String {
        switch self {
        case .jpeg: "JPEG"
        case .png: "PNG"
        }
    }

    var utType: UTType {
        switch self {
        case .jpeg: .jpeg
        case .png: .png
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .png: "png"
        }
    }

    var supportsGainMap: Bool { self == .jpeg }
}

nonisolated struct ExportSettings: Equatable, Sendable {
    var resizeMode: ResizeMode = .longEdge
    var percent: Double = 50
    var longEdge: Int = 1920
    var format: OutputFormat = .jpeg
    var jpegQuality: Double = 0.9
    var stripMetadata = true
    var keepsHDR = true

    func outputSize(for size: PixelSize) -> PixelSize {
        switch resizeMode {
        case .original:
            return size
        case .percent:
            return size.scaled(by: percent / 100)
        case .longEdge:
            guard longEdge > 0, longEdge < size.longEdge else { return size }
            return size.scaled(by: Double(longEdge) / Double(size.longEdge))
        }
    }
}

nonisolated struct ExportKey: Equatable, Sendable {
    var strokes: [MosaicStroke]
    var settings: ExportSettings
}
