import CoreGraphics
import Foundation
import Observation

@Observable
final class EditorModel {
    private(set) var photo: LoadedPhoto?
    var strokes: [MosaicStroke] = []
    var concealKind: ConcealKind { didSet { savePreferences() } }
    var strength: Double { didSet { savePreferences() } }
    var brushSize: Double { didSet { savePreferences() } }
    var settings: ExportSettings { didSet { savePreferences() } }

    init() {
        let preferences = EditorPreferences.load()
        concealKind = preferences.concealKind
        strength = preferences.strength
        brushSize = preferences.brushSize
        var settings = ExportSettings()
        settings.resizeMode = preferences.resizeMode
        settings.percent = preferences.percent
        settings.longEdge = preferences.longEdge
        settings.jpegQuality = preferences.jpegQuality
        settings.stripMetadata = preferences.stripMetadata
        settings.keepsHDR = preferences.keepsHDR
        self.settings = settings
    }

    private func savePreferences() {
        var preferences = EditorPreferences()
        preferences.concealKind = concealKind
        preferences.strength = strength
        preferences.brushSize = brushSize
        preferences.resizeMode = settings.resizeMode
        preferences.percent = settings.percent
        preferences.longEdge = settings.longEdge
        preferences.jpegQuality = settings.jpegQuality
        preferences.stripMetadata = settings.stripMetadata
        preferences.keepsHDR = settings.keepsHDR
        preferences.save()
    }

    private(set) var concealedPreviews: [ConcealEffect: CGImage] = [:]
    private(set) var exported: (key: ExportKey, result: ExportResult)?

    func open(_ photo: LoadedPhoto) {
        ImageExporter.clearExportDirectory()
        self.photo = photo
        strokes = []
        concealedPreviews = [:]
        exported = nil
        settings.format = photo.type?.conforms(to: .png) == true ? .png : .jpeg
    }

    var effect: ConcealEffect {
        switch concealKind {
        case .mosaic: ConcealEffect(kind: .mosaic, fraction: 0.02 + 0.04 * strength)
        case .blur: ConcealEffect(kind: .blur, fraction: 0.01 + 0.03 * strength)
        }
    }

    var exportKey: ExportKey {
        ExportKey(strokes: strokes, settings: settings)
    }

    var currentResult: ExportResult? {
        guard let exported, exported.key == exportKey else { return nil }
        return exported.result
    }

    var outputSize: PixelSize? { photo.map { settings.outputSize(for: $0.size) } }

    func prepareConcealedPreview() async {
        let effect = effect
        guard let photo, concealedPreviews[effect] == nil else { return }
        let image = await ImageExporter.concealed(photo.preview, effect: effect)
        guard self.photo?.id == photo.id else { return }
        concealedPreviews[effect] = image
    }

    @discardableResult
    func export() async throws -> ExportResult {
        guard let photo else { throw ImageDecoder.Failure.unreadable }
        let key = exportKey
        if let exported, exported.key == key { return exported.result }
        let result = try await ImageExporter.export(photo, key: key)
        guard self.photo?.id == photo.id else { throw CancellationError() }
        if let old = exported?.result.fileURL {
            try? FileManager.default.removeItem(at: old)
        }
        exported = (key, result)
        return result
    }
}
