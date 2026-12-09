#if os(iOS)
import Photos
import UIKit

/// Сохранение скачанных видео и фото в медиатеку iOS.
enum PhotoSaver {
    /// Возвращает true, если хотя бы один файл сохранён.
    static func save(_ files: [URL]) async throws -> Bool {
        let media = files.filter { file in
            if Storage.isImage(file) { return true }
            return Storage.isVideo(file) && UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(file.path)
        }
        guard !media.isEmpty else { return false }

        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw EngineError("Нет доступа к медиатеке. Разрешите добавление фото в Настройках iOS.")
        }

        try await PHPhotoLibrary.shared().performChanges {
            for file in media {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.shouldMoveFile = false
                request.addResource(with: Storage.isVideo(file) ? .video : .photo, fileURL: file, options: options)
            }
        }
        return true
    }
}
#endif
