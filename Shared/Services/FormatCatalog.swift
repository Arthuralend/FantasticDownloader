import Foundation

/// Превращает JSON от `yt-dlp -J` в понятный список вариантов загрузки.
enum FormatCatalog {
    static let allItemsID = "all-items"

    /// desktop — yt-dlp + ffmpeg (любые кодеки); mobile — только то, что понимает AVFoundation.
    enum Target { case desktop, mobile }

    struct Format {
        let id: String
        let ext: String
        let vcodec: String?
        let acodec: String?
        let height: Int?
        let width: Int?
        let fps: Double?
        let tbr: Double?
        let abr: Double?
        let size: Int64?
        let hdr: Bool
        let isHLS: Bool

        var hasVideo: Bool { vcodec.map { $0 != "none" } ?? (height != nil) }
        var hasAudio: Bool {
            if let acodec { return acodec != "none" }
            return vcodec == nil && height == nil   // прямой файл без описания кодеков
        }

        init?(_ json: [String: Any]) {
            guard let id = json["format_id"] as? String else { return nil }
            let ext = json["ext"] as? String ?? ""
            let proto = json["protocol"] as? String ?? ""
            if ext == "mhtml" || proto == "mhtml" { return nil }   // раскадровки
            self.id = id
            self.ext = ext
            vcodec = json["vcodec"] as? String
            acodec = json["acodec"] as? String
            height = (json["height"] as? NSNumber)?.intValue
            width = (json["width"] as? NSNumber)?.intValue
            fps = (json["fps"] as? NSNumber)?.doubleValue
            tbr = (json["tbr"] as? NSNumber)?.doubleValue
            abr = (json["abr"] as? NSNumber)?.doubleValue
            let exact = (json["filesize"] as? NSNumber)?.int64Value
            let approx = (json["filesize_approx"] as? NSNumber)?.int64Value
            size = exact ?? approx
            let range = (json["dynamic_range"] as? String)?.uppercased()
            hdr = range != nil && range != "SDR"
            isHLS = proto.hasPrefix("m3u8")
            if !hasVideo && !hasAudio && vcodec == "none" && acodec == "none" { return nil }
        }

        var codecName: String? {
            guard let vcodec, vcodec != "none" else { return nil }
            return FormatCatalog.codecName(vcodec)
        }

        var isH264: Bool { (vcodec ?? "").hasPrefix("avc") || (vcodec ?? "").hasPrefix("h264") }

        /// Видео, которое iPhone умеет склеить и воспроизвести (H.264 / HEVC).
        var isAppleVideo: Bool {
            let c = (vcodec ?? "").lowercased()
            return ["avc1", "avc3", "h264", "hvc1", "hev1", "h265"].contains { c.hasPrefix($0) }
        }

        var isAppleAudio: Bool { (acodec ?? "").lowercased().hasPrefix("mp4a") || ext == "m4a" }

        /// Чем больше, тем «лучше» поток при одинаковом разрешении.
        var rank: (Int, Double, Double) { (height ?? 0, fps ?? 0, tbr ?? Double(size ?? 0) / 1_000_000) }
    }

    static func codecName(_ codec: String) -> String {
        let c = codec.lowercased()
        if c.hasPrefix("avc") || c.hasPrefix("h264") { return "H.264" }
        if c.hasPrefix("hev") || c.hasPrefix("hvc") || c.hasPrefix("h265") { return "HEVC" }
        if c.hasPrefix("vp09") || c.hasPrefix("vp9") { return "VP9" }
        if c.hasPrefix("av01") || c.hasPrefix("av1") { return "AV1" }
        if c.hasPrefix("mp4a") || c == "aac" { return "AAC" }
        if c.hasPrefix("opus") { return "Opus" }
        if c.hasPrefix("mp3") { return "MP3" }
        return codec.split(separator: ".").first.map(String.init)?.uppercased() ?? codec
    }

    static func analysis(from json: [String: Any], mode: DownloadMode, canMerge: Bool,
                         target: Target = .desktop) -> MediaAnalysis {
        var result = MediaAnalysis()
        result.title = json["title"] as? String
        result.thumbnail = (json["thumbnail"] as? String).flatMap(URL.init(string:))
            ?? ((json["thumbnails"] as? [[String: Any]])?.last?["url"] as? String).flatMap(URL.init(string:))

        // Несколько видео на странице
        if (json["_type"] as? String) == "playlist", let entries = json["entries"] as? [[String: Any]], entries.count > 1 {
            var options: [DownloadOption] = [
                DownloadOption(id: allItemsID, kind: .item, title: "Все видео (\(entries.count))",
                               subtitle: "в оригинальном качестве", isRecommended: true),
            ]
            for (index, entry) in entries.enumerated() {
                let title = entry["title"] as? String ?? "Видео \(index + 1)"
                var details: [String] = []
                if let duration = (entry["duration"] as? NSNumber)?.doubleValue { details.append(formatDuration(duration)) }
                details.append("оригинал")
                options.append(DownloadOption(id: "item-\(index + 1)", kind: .item, title: "\(index + 1). \(title)",
                                              subtitle: details.joined(separator: " · "), playlistItem: index + 1))
            }
            result.options = options
            return result
        }

        let formats = (json["formats"] as? [[String: Any]] ?? []).compactMap(Format.init)
        var videos = formats.filter(\.hasVideo)
        var audioOnly = formats.filter { $0.hasAudio && !$0.hasVideo }
        if target == .mobile {
            videos = videos.filter(\.isAppleVideo)
            if videos.contains(where: { !$0.isHLS }) { videos = videos.filter { !$0.isHLS } }
            let aac = audioOnly.filter(\.isAppleAudio)
            if !aac.isEmpty { audioOnly = aac }
        }
        let bestAudio = audioOnly.max { ($0.abr ?? $0.tbr ?? 0) < ($1.abr ?? $1.tbr ?? 0) }

        var options: [DownloadOption] = []

        if mode == .video {
            // Без ffmpeg можно взять только потоки, где уже есть звук.
            let usable = canMerge ? videos : videos.filter(\.hasAudio)
            // Лучший поток для каждого разрешения
            var bestByHeight: [Int: Format] = [:]
            for format in usable {
                let key = format.height ?? 0
                if let current = bestByHeight[key], current.rank >= format.rank { continue }
                bestByHeight[key] = format
            }
            let ordered = bestByHeight.values.sorted { $0.rank > $1.rank }
            for (index, format) in ordered.enumerated() {
                options.append(videoOption(format, bestAudio: bestAudio, original: index == 0))
            }
            // Совместимый вариант для QuickTime/iPhone, если оригинал не H.264.
            if target == .desktop, let top = ordered.first, !top.isH264,
               let h264 = usable.filter(\.isH264).max(by: { $0.rank < $1.rank }) {
                var option = videoOption(h264, bestAudio: bestAudio.flatMap { Self.preferAAC(audioOnly) ?? $0 }, original: false)
                option.id = "compat-\(h264.id)"
                option.title = "Совместимый"
                option.subtitle = "\(h264.height.map { "\($0)p · " } ?? "")H.264 · открывается везде" + sizeSuffix(h264, bestAudio)
                options.append(option)
            }
        }

        if bestAudio != nil || formats.contains(where: \.hasAudio) {
            let audioCodec = bestAudio?.acodec.map(codecName)
            let bitrate = (bestAudio?.abr).map { " · \(Int($0)) кбит/с" } ?? ""
            options.append(DownloadOption(id: "audio-original", kind: .audio, title: "Звук · оригинал",
                                          subtitle: "\(audioCodec ?? "аудио")\(bitrate) · без перекодирования",
                                          isRecommended: mode == .audio, formatSelector: "ba/b",
                                          videoFormatID: bestAudio?.id))
            if canMerge && target == .desktop {
                options.append(DownloadOption(id: "audio-mp3", kind: .audio, title: "Звук · MP3",
                                              subtitle: "320 кбит/с · для любых плееров",
                                              formatSelector: "ba/b", extractMP3: true))
            }
        }

        result.options = options
        return result
    }

    private static func preferAAC(_ audio: [Format]) -> Format? {
        audio.filter { ($0.acodec ?? "").hasPrefix("mp4a") }.max { ($0.abr ?? 0) < ($1.abr ?? 0) }
    }

    private static func videoOption(_ format: Format, bestAudio: Format?, original: Bool) -> DownloadOption {
        var parts: [String] = []
        if let height = format.height { parts.append("\(height)p") }
        if let codec = format.codecName { parts.append(codec) }
        if let fps = format.fps, fps > 30 { parts.append("\(Int(fps.rounded())) fps") }
        if format.hdr { parts.append("HDR") }
        let selector: String
        if format.hasAudio || bestAudio == nil {
            selector = format.id
        } else {
            selector = "\(format.id)+\(bestAudio!.id)/\(format.id)+ba/\(format.id)"
        }
        let title: String
        if original {
            title = "Оригинал"
        } else if let height = format.height {
            title = "\(height)p"
        } else {
            title = "Вариант \(format.id)"
        }
        return DownloadOption(id: "v-\(format.id)", kind: .video, title: title,
                              subtitle: parts.joined(separator: " · ") + sizeSuffix(format, format.hasAudio ? nil : bestAudio),
                              isRecommended: original, formatSelector: selector,
                              videoFormatID: format.id,
                              audioFormatID: format.hasAudio ? nil : bestAudio?.id)
    }

    private static func sizeSuffix(_ video: Format, _ audio: Format?) -> String {
        guard let v = video.size else { return "" }
        let total = v + (audio?.size ?? 0)
        return " · ≈ " + ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    private static func formatDuration(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Стоит ли спрашивать пользователя: есть ли реальный выбор между видео.
    static func needsChoice(_ options: [DownloadOption]) -> Bool {
        options.filter { $0.kind != .audio }.count > 1
    }
}
