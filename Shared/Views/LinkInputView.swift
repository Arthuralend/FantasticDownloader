import SwiftUI

/// Поле для ссылки + кнопка «Поглотить».
struct LinkInputView: View {
    @Binding var text: String
    var onSubmit: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.neon)

                TextField("", text: $text, prompt: Text("Вставьте ссылку на видео…").foregroundStyle(Theme.textSecondary))
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
                    .focused($focused)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .submitLabel(.go)
                    .onSubmit(onSubmit)

                if text.isEmpty {
                    PasteButton(payloadType: String.self) { strings in
                        guard let first = strings.first else { return }
                        Task { @MainActor in
                            text = first
                            onSubmit()
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)
                    .tint(Theme.violet)
                    .controlSize(.small)
                } else {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .glassPanel(cornerRadius: 20, glow: focused ? Theme.cyan : Theme.violet)
            .animation(.easeOut(duration: 0.2), value: focused)

            Button(action: onSubmit) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.to.line.compact")
                    Text("ПОГЛОТИТЬ")
                        .tracking(3)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(NeonButtonStyle())
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)
        }
    }
}

/// Переключатель «Видео / Аудио».
struct ModeSelector: View {
    @Binding var mode: DownloadMode
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 4) {
            ForEach(DownloadMode.allCases) { item in
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { mode = item }
                } label: {
                    Label(item.title, systemImage: item.symbol)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(mode == item ? .white : Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background {
                            if mode == item {
                                Capsule()
                                    .fill(Theme.neon.opacity(0.85))
                                    .shadow(color: Theme.violet.opacity(0.6), radius: 10)
                                    .matchedGeometryEffect(id: "mode", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassPanel(cornerRadius: 999)
    }
}

/// Лента поддерживаемых сервисов.
struct PlatformStrip: View {
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SourcePlatform.featured) { platform in
                    HStack(spacing: 6) {
                        Image(systemName: platform.symbol)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(platform.tint)
                        Text(platform.displayName)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.05)))
                    .overlay(Capsule().strokeBorder(platform.tint.opacity(0.35), lineWidth: 1))
                }
                Text("+1000 сайтов")
                    .font(Theme.mono(11, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 6)
            }
            .padding(.horizontal, 2)
        }
    }
}
