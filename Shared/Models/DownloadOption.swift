import Foundation

/// Один вариант загрузки, который пользователь может выбрать
/// (качество, отдельное видео со страницы, только звук…).
struct DownloadOption: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable { case video, audio, item }

    var id: String
    var kind: Kind
    /// «Оригинал», «1080p», «Звук · MP3», «Видео 2»…
    var title: String
    /// «2160p · VP9 · 60 fps · ≈ 1.2 ГБ»
    var subtitle: String
    var isRecommended = false

    /// Значение для `yt-dlp -f` (macOS).
    var formatSelector: String?
    /// iOS: видео- и аудиопоток качаются отдельно и склеиваются AVFoundation.
    var videoFormatID: String?
    var audioFormatID: String?
    /// Перекодировать звук в MP3.
    var extractMP3 = false
    /// Номер элемента на странице (для `--playlist-items`).
    var playlistItem: Int?
    /// Прямая ссылка на поток, найденная на странице (вместо адреса страницы).
    var mediaURL: URL?

    var symbol: String {
        switch kind {
        case .video: "film"
        case .audio: "waveform"
        case .item: "square.stack"
        }
    }
}

/// Результат анализа ссылки до загрузки.
struct MediaAnalysis: Sendable {
    var title: String?
    var thumbnail: URL?
    var options: [DownloadOption] = []
    /// Ссылка, которую реально нужно отдавать загрузчику (например, найденный на странице поток).
    var effectiveURL: URL?
    var context: PageContext?
}

/// Всё, что нужно, чтобы скачать поток «как браузер»: страница-источник, cookies, user-agent.
struct PageContext: Sendable, Hashable {
    var pageURL: URL
    var userAgent: String
    var cookiesFile: URL?
}
