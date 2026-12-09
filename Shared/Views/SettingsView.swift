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
            serverSection
            #else
            Section {
                Picker("Движок", selection: Binding(
                    get: { settings.engine == .cobalt ? EngineKind.cobalt : EngineKind.ytdlp },
                    set: { settings.engine = $0 })) {
                    Text("Встроенный").tag(EngineKind.ytdlp)
                    Text("Свой сервер (cobalt)").tag(EngineKind.cobalt)
                }
            } header: {
                Text("Загрузка")
            } footer: {
                Text("Встроенный движок работает прямо на iPhone: yt-dlp, JavaScriptCore для YouTube и склейка дорожек через AVFoundation. Сервер нужен только если вы хотите обрабатывать ссылки на своём компьютере.")
            }
            if settings.engine == .cobalt {
                serverSection
            }
            #endif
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

            ForEach(YtDlpManager.Tool.allCases) { tool in
                LabeledContent {
                    toolStatus(tool)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tool.title)
                        Text(tool.purpose).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            HStack {
                Button("Обновить yt-dlp") { Task { await ytdlp.updateYtDlp() } }
                    .disabled(ytdlp.isBusy)
                if ytdlp.hasBundledEngine && ytdlp.hasDownloadedOverrides {
                    Button("Вернуть встроенный") { Task { await ytdlp.resetToBundled() } }
                        .disabled(ytdlp.isBusy)
                }
                if YtDlpManager.Tool.allCases.contains(where: { ytdlp.paths[$0] == nil }) {
                    Button("Установить недостающее") { Task { await ytdlp.installMissing() } }
                        .disabled(ytdlp.isBusy)
                }
                Spacer()
                Button("Проверить") { Task { await ytdlp.refresh() } }
                    .disabled(ytdlp.isBusy)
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
            Text("Движок встроен в приложение. Если какой-то сайт перестал скачиваться, нажмите «Обновить yt-dlp». yt-dlp поддерживает более 1000 сайтов, ffmpeg склеивает видео со звуком, deno нужен для YouTube. Cookies помогают с Instagram, Facebook и контентом, требующим входа.")
        }
        .task { await ytdlp.refresh() }
    }

    @ViewBuilder
    private func toolStatus(_ tool: YtDlpManager.Tool) -> some View {
        switch ytdlp.status(of: tool) {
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
        case .ready(let version, let source):
            Text("\(version) · \(source.label)")
                .font(Theme.mono(12)).foregroundStyle(Theme.cyan)
        case .failed(let message):
            Text(message).foregroundStyle(.red).font(.caption).lineLimit(2)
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
            Text("Сервер cobalt (открытый проект) разворачивается одной командой — инструкция в README (папка server/).")
            #else
            Text("Используется, если выбран движок «Сервер». Свой сервер разворачивается одной командой — см. папку server/ в репозитории.")
            #endif
        }
    }

    private var qualitySection: some View {
        Section {
            Toggle("Предлагать варианты загрузки", isOn: $settings.askForVariant)
            Picker(settings.askForVariant ? "Если выбора нет" : "Видео", selection: $settings.quality) {
                ForEach(VideoQuality.allCases) { Text($0.title).tag($0) }
            }
            Picker("Режим по умолчанию", selection: $settings.mode) {
                ForEach(DownloadMode.allCases) { Text($0.title).tag($0) }
            }
            Stepper("Одновременных загрузок: \(settings.maxConcurrent)", value: $settings.maxConcurrent, in: 1...6)
        } header: {
            Text("Качество")
        } footer: {
            Text("Если у видео несколько вариантов (разрешения, кодеки) или на странице несколько видео, приложение покажет выбор. «Оригинал» скачивает лучший поток без перекодирования.")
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
