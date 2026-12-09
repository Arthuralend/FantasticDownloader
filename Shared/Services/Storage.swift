import Foundation

enum Storage {
    /// Папка, куда складываются загрузки.
    static var downloadsDirectory: URL {
        let fm = FileManager.default
        #if os(macOS)
        let base = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Fantastic Downloader", isDirectory: true)
        #else
        // Documents видна в приложении «Файлы» (UIFileSharingEnabled).
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #endif
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    static var supportDirectory: URL {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FantasticDownloader", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var historyFile: URL { supportDirectory.appendingPathComponent("history.json") }

    /// Убирает из имени файла недопустимые символы и ограничивает длину.
    static func sanitize(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t").union(.controlCharacters)
        var cleaned = name.components(separatedBy: forbidden).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        while cleaned.contains("  ") { cleaned = cleaned.replacingOccurrences(of: "  ", with: " ") }
        if cleaned.isEmpty { cleaned = "video" }
        let ext = (cleaned as NSString).pathExtension
        var stem = (cleaned as NSString).deletingPathExtension
        if stem.count > 150 { stem = String(stem.prefix(150)) }
        return ext.isEmpty ? stem : "\(stem).\(ext)"
    }

    /// Возвращает свободное имя в папке: «name.mp4», «name (2).mp4», …
    static func uniqueURL(in directory: URL, fileName: String) -> URL {
        let fm = FileManager.default
        let name = sanitize(fileName)
        var candidate = directory.appendingPathComponent(name)
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var index = 2
        while fm.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            candidate = directory.appendingPathComponent(next)
            index += 1
        }
        return candidate
    }

    /// Переносит скачанный временный файл в папку загрузок.
    static func place(_ temp: URL, in directory: URL, preferredName: String) throws -> URL {
        let target = uniqueURL(in: directory, fileName: preferredName)
        try FileManager.default.moveItem(at: temp, to: target)
        return target
    }

    static func isVideo(_ url: URL) -> Bool {
        ["mp4", "mov", "m4v", "webm", "mkv"].contains(url.pathExtension.lowercased())
    }

    static func isImage(_ url: URL) -> Bool {
        ["jpg", "jpeg", "png", "heic", "webp", "gif"].contains(url.pathExtension.lowercased())
    }

    static func isAudio(_ url: URL) -> Bool {
        ["mp3", "m4a", "aac", "opus", "ogg", "wav", "flac"].contains(url.pathExtension.lowercased())
    }
}

enum LinkDetector {
    /// Находит все http(s)-ссылки в произвольном тексте (например, «посмотри это https://…»).
    static func urls(in text: String) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var seen = Set<String>()
        return detector.matches(in: text, range: range).compactMap { match -> URL? in
            guard let url = match.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
            return seen.insert(url.absoluteString).inserted ? url : nil
        }
    }
}

extension Int64 {
    var byteString: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}
