import Foundation
import Photos

nonisolated enum PhotoSaver {
    enum Failure: LocalizedError {
        case denied

        var errorDescription: String? {
            "写真への追加が許可されていません。設定アプリの「Pixwash > 写真」で許可してください。"
        }
    }

    static func save(_ data: Data, fileName: String) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Failure.denied }
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = fileName
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: options)
        }
    }
}
