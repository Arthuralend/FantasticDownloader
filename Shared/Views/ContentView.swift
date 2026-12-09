import SwiftUI
import QuickLook

struct ContentView: View {
    @Environment(DownloadManager.self) private var manager
    @State private var settings = AppSettings.shared
    @State private var link = ""
    @State private var pulse = 0
    @State private var isDropTargeted = false
    @State private var showSettings = false
    @State private var previewURL: URL?
    #if os(macOS)
    @State private var browserTarget: BrowserTarget?
    #endif

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width > 900
            ZStack {
                StarfieldView()

                if wide {
                    HStack(alignment: .top, spacing: 32) {
                        ScrollView { hero.padding(.vertical, 24) }
                            .scrollIndicators(.hidden)
                            .frame(width: min(proxy.size.width * 0.45, 520))
                        ScrollView { downloads.padding(.vertical, 24) }
                            .scrollIndicators(.hidden)
                    }
                    .padding(.horizontal, 32)
                } else {
                    ScrollView {
                        VStack(spacing: 28) {
                            hero
                            downloads
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 16)
                        .frame(maxWidth: 640)
                        .frame(maxWidth: .infinity)
                    }
                    .scrollIndicators(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                }
            }
        }
        .preferredColorScheme(.dark)
        .quickLookPreview($previewURL)
        .sheet(isPresented: $showSettings) {
            NavigationStack { SettingsView() }
                .presentationDetents([.large])
        }
        .onOpenURL(perform: handleDeepLink)
        #if os(macOS)
        .sheet(item: $browserTarget) { target in
            BrowserView(startURL: target.url)
                .environment(manager)
        }
        #endif
        .onChange(of: manager.notice) { _, notice in
            guard notice != nil else { return }
            Task {
                try? await Task.sleep(for: .seconds(4))
                manager.notice = nil
            }
        }
    }

    // MARK: - Верхний блок

    private var hero: some View {
        VStack(spacing: 22) {
            header

            Button(action: absorbClipboard) {
                SingularityView(intensity: intensity, progress: manager.overallProgress, pulse: pulse, isTargeted: isDropTargeted)
                    .contentShape(Circle())
            }
            .buttonStyle(SingularityPressStyle())
            .accessibilityLabel("Скачать ссылку из буфера обмена")
            .help("Нажмите, чтобы скачать ссылку из буфера обмена")
                .frame(maxWidth: 380)
                .padding(.horizontal, 10)
                .dropDestination(for: URL.self) { urls, _ in
                    let text = urls.map(\.absoluteString).joined(separator: "\n")
                    submit(text)
                    return true
                } isTargeted: { isDropTargeted = $0 }

            VStack(spacing: 6) {
                Text("Любое видео. Одна ссылка.")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(dropHint)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }

            LinkInputView(text: $link) { submit(link) }

            ModeSelector(mode: $settings.mode)

            PlatformStrip()

            if let notice = manager.notice {
                Label(notice, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.amber)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassPanel(cornerRadius: 14, glow: Theme.amber)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: manager.notice)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 0) {
                Text("FANTASTIC")
                    .font(Theme.display(26))
                    .foregroundStyle(Theme.neon)
                    .shadow(color: Theme.violet.opacity(0.7), radius: 12)
                Text("DOWNLOADER")
                    .font(Theme.mono(12, weight: .bold))
                    .tracking(7.5)
                    .foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
            settingsButton
        }
    }

    @ViewBuilder
    private var settingsButton: some View {
        #if os(macOS)
        SettingsLink { Image(systemName: "gearshape.fill") }
            .buttonStyle(OrbButtonStyle(size: 42))
        #else
        Button { showSettings = true } label: { Image(systemName: "gearshape.fill") }
            .buttonStyle(OrbButtonStyle(size: 42))
        #endif
    }

    private var dropHint: String {
        #if os(macOS)
        "Скопируйте ссылку и нажмите на круг — или перетащите её прямо в сингулярность"
        #else
        "Скопируйте ссылку и нажмите на круг — загрузка начнётся сама"
        #endif
    }

    // MARK: - Список

    private var downloads: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("ПОГЛОЩЕНО")
                    .font(Theme.mono(12, weight: .bold))
                    .tracking(4)
                    .foregroundStyle(Theme.textSecondary)
                if !manager.activeItems.isEmpty {
                    Text("\(manager.activeItems.count)")
                        .font(Theme.mono(11, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Theme.cyan))
                }
                Spacer()
                if manager.items.contains(where: { !$0.state.isActive }) {
                    Button("Очистить") { withAnimation { manager.clearFinished() } }
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.cyan)
                        .buttonStyle(.plain)
                }
            }

            if manager.items.isEmpty {
                emptyState
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(manager.items) { item in
                        DownloadRow(item: item, onPreview: { previewURL = $0 }, onOpenBrowser: openBrowser)
                            .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity),
                                                    removal: .opacity))
                    }
                }
                .animation(.spring(response: 0.45, dampingFraction: 0.8), value: manager.items.map(\.id))
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 26))
                .foregroundStyle(Theme.neon)
            Text("Пока пусто")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))
            Text("Скопируйте ссылку на видео в любом приложении и нажмите «Вставить».")
                .font(.system(size: 13, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .glassPanel(cornerRadius: 22)
    }

    // MARK: - Действия

    private var intensity: Double {
        if manager.overallProgress != nil { return 1 }
        if !manager.activeItems.isEmpty { return 0.75 }
        return 0.3
    }

    private func openBrowser(_ url: URL) {
        #if os(macOS)
        browserTarget = BrowserTarget(url: url)
        #endif
    }

    /// Нажатие на круг: берём ссылку из поля или из буфера обмена и сразу качаем.
    private func absorbClipboard() {
        let typed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty {
            submit(typed)
            return
        }
        guard let text = Clipboard.text(), let url = LinkDetector.urls(in: text).first else {
            manager.notice = "В буфере обмена нет ссылки. Скопируйте ссылку на видео и нажмите на круг."
            Haptics.error()
            return
        }
        if manager.items.contains(where: { $0.sourceURL == url && $0.state.isActive }) {
            manager.notice = "Эта ссылка уже скачивается."
            return
        }
        submit(text)
    }

    private func submit(_ text: String) {
        let added = manager.submit(text, mode: settings.mode)
        if added > 0 {
            link = ""
            pulse += 1
        }
    }

    /// fantastic://download?url=https://…  или  fantastic://https://…
    private func handleDeepLink(_ url: URL) {
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let target = components.queryItems?.first(where: { $0.name == "url" })?.value {
            submit(target)
        } else {
            submit(url.absoluteString.replacingOccurrences(of: "fantastic://", with: ""))
        }
    }
}

/// Нажатие на сингулярность: лёгкое «проваливание» внутрь.
private struct SingularityPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .brightness(configuration.isPressed ? 0.08 : 0)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
