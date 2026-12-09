import SwiftUI

/// Сервис, с которого пришла ссылка. Используется для иконки, цвета и подписи.
enum SourcePlatform: String, Codable, CaseIterable, Identifiable {
    case youtube, instagram, facebook, tiktok, twitter, vimeo, reddit, twitch, soundcloud, pinterest, other

    var id: String { rawValue }

    static func detect(_ url: URL) -> SourcePlatform {
        let host = (url.host ?? "").lowercased()
        func matches(_ domains: String...) -> Bool {
            domains.contains { host == $0 || host.hasSuffix("." + $0) }
        }
        if matches("youtube.com", "youtu.be", "youtube-nocookie.com") { return .youtube }
        if matches("instagram.com", "instagr.am", "ddinstagram.com") { return .instagram }
        if matches("facebook.com", "fb.watch", "fb.com") { return .facebook }
        if matches("tiktok.com") { return .tiktok }
        if matches("twitter.com", "x.com", "t.co") { return .twitter }
        if matches("vimeo.com") { return .vimeo }
        if matches("reddit.com", "redd.it") { return .reddit }
        if matches("twitch.tv") { return .twitch }
        if matches("soundcloud.com") { return .soundcloud }
        if matches("pinterest.com", "pin.it") { return .pinterest }
        return .other
    }

    var displayName: String {
        switch self {
        case .youtube: "YouTube"
        case .instagram: "Instagram"
        case .facebook: "Facebook"
        case .tiktok: "TikTok"
        case .twitter: "X / Twitter"
        case .vimeo: "Vimeo"
        case .reddit: "Reddit"
        case .twitch: "Twitch"
        case .soundcloud: "SoundCloud"
        case .pinterest: "Pinterest"
        case .other: "Web"
        }
    }

    /// Нейтральные SF Symbols (без логотипов брендов).
    var symbol: String {
        switch self {
        case .youtube: "play.rectangle.fill"
        case .instagram: "camera.aperture"
        case .facebook: "person.2.fill"
        case .tiktok: "music.note"
        case .twitter: "bubble.left.and.text.bubble.right.fill"
        case .vimeo: "film.stack.fill"
        case .reddit: "text.bubble.fill"
        case .twitch: "gamecontroller.fill"
        case .soundcloud: "waveform"
        case .pinterest: "pin.fill"
        case .other: "globe"
        }
    }

    var tint: Color {
        switch self {
        case .youtube: Color(red: 1.00, green: 0.25, blue: 0.30)
        case .instagram: Color(red: 0.95, green: 0.35, blue: 0.75)
        case .facebook: Color(red: 0.30, green: 0.55, blue: 1.00)
        case .tiktok: Color(red: 0.20, green: 0.95, blue: 0.90)
        case .twitter: Color(red: 0.75, green: 0.80, blue: 0.95)
        case .vimeo: Color(red: 0.25, green: 0.80, blue: 1.00)
        case .reddit: Color(red: 1.00, green: 0.50, blue: 0.20)
        case .twitch: Color(red: 0.62, green: 0.40, blue: 1.00)
        case .soundcloud: Color(red: 1.00, green: 0.60, blue: 0.20)
        case .pinterest: Color(red: 0.95, green: 0.25, blue: 0.35)
        case .other: Color(red: 0.60, green: 0.70, blue: 1.00)
        }
    }

    /// Сервисы, которые показываем на главном экране как «поддерживаемые».
    static let featured: [SourcePlatform] = [.youtube, .instagram, .facebook, .tiktok, .twitter, .vimeo, .reddit, .soundcloud]
}
