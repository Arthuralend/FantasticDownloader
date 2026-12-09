import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Чтение ссылки из буфера обмена (по нажатию пользователя).
@MainActor
enum Clipboard {
    /// Текст или ссылка из буфера. На iOS система может спросить разрешение на вставку.
    static func text() -> String? {
        #if os(iOS)
        let board = UIPasteboard.general
        // hasURLs / hasStrings не вызывают системный запрос — проверяем сначала их.
        guard board.hasURLs || board.hasStrings else { return nil }
        if board.hasURLs, let url = board.url { return url.absoluteString }
        return board.string
        #else
        let board = NSPasteboard.general
        if let urls = board.readObjects(forClasses: [NSURL.self]) as? [URL], let url = urls.first,
           url.scheme?.hasPrefix("http") == true {
            return url.absoluteString
        }
        return board.string(forType: .string)
        #endif
    }
}
