import SwiftUI
#if os(macOS)
import AppKit
#endif

struct SettingsView: View {
    @State private var settings = AppSettings.shared
    @State private var serverCheck: ServerCheck = .idle
    @Environment(\.dismiss) private var dismiss
    #if os(macOS)
    @State private var ytdlp = YtDlpManager.shared
    #endif

    enum ServerCheck: Equatable {
        case idle, checking, ok(String), failed(String)
    }

    var body: some View {
        Form {
            #if os(macOS)
            engineSection
            #endif
            serverSection
            qualitySection
            #if os(iOS)
            Section("Сохранение") {
                Toggle("Сохранять в Фото", isOn: $settings.saveToPhotos)
                Toggle("Тактильный отклик", isOn: $settings.hapticsEnabled)
            }
            #endif
            aboutSection
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(StarfieldView())
        .tint(Theme.cyan)
        .preferredColorScheme(.dark)
        .navigationTitle("Настройки")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово") { dismiss() }.fontWeight(.semibold)
            }
        }
        #else
        .frame(minWidth: 520, idealWidth: 560, minHeight: 560)
        #endif
    }

    // MARK: - Движок (macOS)

    #if os(macOS)
    private var engineSection: some View {
        Section {
            Picker("Движок", selection: $settings.engine) {
                ForEach(EngineKind.allCases) { Text($0.title).tag($0) }
            }

            LabeledContent("yt-dlp") {
                HStack(spacing: 10) {
                    ytdlpStatus
                    switch ytdlp.status {
                    case .missing, .failed:
                        Button("Установить") { Task { await ytdlp.install() } }
                    case .ready(_, let managed):
                        if managed {
                            Button("Обновить") { Task { await ytdlp.install() } }
                        }
                    default:
                        EmptyView()
                    }
                }
            }

            LabeledContent("ffmpeg") {
                if let ffmpeg = ytdlp.ffmpegURL {
                    Text(ffmpeg.path).font(Theme.mono(11)).foregroundStyle(.secondary)
                } else {
                    Text("не найден — `brew install ffmpeg`")
                        .font(Theme.mono(11)).foregroundStyle(Theme.amber)
                }
            }

            Picker("Cookies из браузера", selection: $settings.cookiesBrowser) {
                Text("Не использовать").tag("")
                ForEach(["safari", "chrome", "firefox", "brave", "edge", "opera", "vivaldi", "chromium"], id: \.self) {
                    Text($0.capitalized).tag($0)
                }
            }

            LabeledContent("Папка загрузок") {
                Button(Storage.downloadsDirectory.lastPathComponent) {
                    NSWorkspace.shared.open(Storage.downloadsDirectory)
                }
            }
        } header: {
            Text("Локальная загрузка")
        } footer: {
            Text("yt-dlp поддерживает более 1000 сайтов. ffmpeg нужен для видео в высоком качестве (склейка дорожек) и для MP3. Cookies помогают с Instagram, Facebook и контентом, требующим входа.")
        }
        .task { await ytdlp.refresh() }
    }

    @ViewBuilder
    private var ytdlpStatus: some View {
        switch ytdlp.status {
        case .checking:
            ProgressView().controlSize(.small)
        case .missing:
            Text("не установлен").foregroundStyle(Theme.amber)
        case .installing(let fraction):
            if let fraction {
                ProgressView(value: fraction).frame(width: 100)
            } else {
                ProgressView().controlSize(.small)
            }
        case .ready(let version, _):
            Text(version).font(Theme.mono(12)).foregroundStyle(Theme.cyan)
        case .failed(let message):
            Text(message).foregroundStyle(.red).lineLimit(2)
        }
    }
    #endif

    // MARK: - Сервер cobalt

    private var serverSection: some View {
        Section {
            TextField("Адрес API", text: $settings.cobaltURL, prompt: Text("https://cobalt.example.com"))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif
            SecureField("API-ключ (необязательно)", text: $settings.cobaltAPIKey)

            HStack {
                Button("Проверить соединение") { Task { await checkServer() } }
                    .disabled(settings.cobaltEndpoint == nil || serverCheck == .checking)
                Spacer()
                switch serverCheck {
                case .idle: EmptyView()
                case .checking: ProgressView().controlSize(.small)
                case .ok(let info):
                    Label(info, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.cyan).font(.footnote)
                case .failed(let info):
                    Label(info, systemImage: "xmark.octagon.fill").foregroundStyle(.red).font(.footnote)
                }
            }
        } header: {
            Text("Сервер (cobalt API)")
        } footer: {
            #if os(iOS)
            Text("iOS не позволяет запускать загрузчики внутри приложения, поэтому ссылка обрабатывается сервером cobalt (открытый проект). Разверните свой сервер одной командой — инструкция в README (папка server/).")
            #else
            Text("Используется, если выбран движок «Сервер». Свой сервер разворачивается одной командой — см. папку server/ в репозитории.")
            #endif
        }
    }

    private var qualitySection: some View {
        Section("Качество") {
            Picker("Видео", selection: $settings.quality) {
                ForEach(VideoQuality.allCases) { Text($0.title).tag($0) }
            }
            Picker("Режим по умолчанию", selection: $settings.mode) {
                ForEach(DownloadMode.allCases) { Text($0.title).tag($0) }
            }
            Stepper("Одновременных загрузок: \(settings.maxConcurrent)", value: $settings.maxConcurrent, in: 1...6)
        }
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("Версия", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")
        } header: {
            Text("Fantastic Downloader")
        } footer: {
            Text("Скачивайте только контент, на который у вас есть права, и соблюдайте правила площадок.")
        }
    }

    // MARK: - Проверка сервера

    private func checkServer() async {
        guard let endpoint = settings.cobaltEndpoint else { return }
        serverCheck = .checking
        struct Info: Decodable {
            struct Cobalt: Decodable { let version: String?; let services: [String]? }
            let cobalt: Cobalt?
        }
        do {
            var request = URLRequest(url: endpoint)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.timeoutInterval = 15
            let (data, _) = try await URLSession.shared.data(for: request)
            let info = try JSONDecoder().decode(Info.self, from: data)
            if let cobalt = info.cobalt {
                let services = cobalt.services?.count ?? 0
                serverCheck = .ok("cobalt \(cobalt.version ?? "?") · \(services) сервисов")
            } else {
                serverCheck = .failed("Это не сервер cobalt")
            }
        } catch {
            serverCheck = .failed("Нет ответа")
        }
    }
}
