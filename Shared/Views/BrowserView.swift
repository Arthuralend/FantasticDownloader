#if os(macOS)
import SwiftUI
import WebKit

struct BrowserTarget: Identifiable {
    let id = UUID()
    let url: URL
}

/// Встроенный браузер: пользователь может войти в аккаунт и запустить видео,
/// а приложение показывает найденные потоки и скачивает выбранный.
struct BrowserView: View {
    let startURL: URL

    @Environment(DownloadManager.self) private var manager
    @Environment(\.dismiss) private var dismiss
    @State private var sniffer = WebMediaSniffer()
    @State private var address = ""
    @State private var queued: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            WebViewContainer(webView: sniffer.webView)
                .frame(minHeight: 380)
            mediaPanel
        }
        .frame(minWidth: 900, idealWidth: 1100, minHeight: 680, idealHeight: 820)
        .background(Theme.space)
        .preferredColorScheme(.dark)
        .onAppear {
            address = startURL.absoluteString
            sniffer.load(startURL)
        }
        .onChange(of: sniffer.currentURL) { _, url in
            if let url { address = url.absoluteString }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button { sniffer.webView.goBack() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(OrbButtonStyle(size: 32))
            Button { sniffer.webView.reload() } label: {
                Image(systemName: sniffer.isLoading ? "xmark" : "arrow.clockwise")
            }
            .buttonStyle(OrbButtonStyle(size: 32))

            TextField("Адрес", text: $address)
                .textFieldStyle(.plain)
                .font(Theme.mono(12))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glassPanel(cornerRadius: 10)
                .onSubmit {
                    let text = address.contains("://") ? address : "https://" + address
                    if let url = URL(string: text) { sniffer.load(url) }
                }

            Button("Готово") { dismiss() }
                .buttonStyle(NeonButtonStyle(compact: true))
        }
        .padding(12)
    }

    private var mediaPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("НАЙДЕННЫЕ ВИДЕО")
                    .font(Theme.mono(11, weight: .bold))
                    .tracking(3)
                    .foregroundStyle(Theme.textSecondary)
                if sniffer.isLoading { ProgressView().controlSize(.small) }
                Spacer()
                Text("Войдите в аккаунт, если нужно, и нажмите Play в плеере")
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
            }

            if sniffer.drmDetected {
                Label("Сайт использует DRM-защиту. Защищённые видео скачать нельзя — сработают только незащищённые потоки.",
                      systemImage: "lock.shield")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.amber)
            }

            if sniffer.media.isEmpty {
                Text("Пока ничего. Запустите воспроизведение — поток появится здесь.")
                    .font(.system(size: 13, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(sniffer.media) { media in
                            mediaRow(media)
                        }
                    }
                }
                .frame(maxHeight: 170)
            }
        }
        .padding(14)
        .glassPanel(cornerRadius: 0)
    }

    private func mediaRow(_ media: SniffedMedia) -> some View {
        HStack(spacing: 10) {
            Text(media.kind.rawValue)
                .font(Theme.mono(10, weight: .bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(media.kind == .file ? Theme.amber : Theme.cyan))
            Text(media.url.absoluteString)
                .font(Theme.mono(11))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button(queued.contains(media.id) ? "В очереди" : "Скачать") {
                Task {
                    let context = await sniffer.makeContext(pageURL: sniffer.currentURL ?? startURL)
                    manager.enqueue(media: media, context: context, title: sniffer.pageTitle, mode: AppSettings.shared.mode)
                    queued.insert(media.id)
                }
            }
            .buttonStyle(NeonButtonStyle(compact: true))
            .disabled(queued.contains(media.id))
        }
    }
}

private struct WebViewContainer: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
#endif
