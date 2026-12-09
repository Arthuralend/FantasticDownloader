import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct DownloadRow: View {
    let item: DownloadItem
    var onPreview: (URL) -> Void
    var onOpenBrowser: (URL) -> Void = { _ in }

    @Environment(DownloadManager.self) private var manager
    @Environment(\.openURL) private var openURL

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            thumbnail

            VStack(alignment: .leading, spacing: 7) {
                Text(item.displayTitle)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    Label(item.platform.displayName, systemImage: item.platform.symbol)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(item.platform.tint)
                        .labelStyle(CompactLabelStyle())
                    Text("·").foregroundStyle(Theme.textSecondary)
                    statusText
                }
                .font(Theme.mono(11))

                if item.state == .choosing {
                    OptionPicker(options: item.options) { manager.choose($0, for: item) }
                        .padding(.top, 4)
                } else if item.state.isActive {
                    NeonProgressBar(progress: item.progress, tint: item.platform.tint)
                        .frame(height: 5)
                        .padding(.top, 2)
                }

                if case .failed(let message) = item.state {
                    Text(message)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Color(red: 1, green: 0.55, blue: 0.6))
                        .fixedSize(horizontal: false, vertical: true)
                    #if os(macOS)
                    if item.canOpenInBrowser {
                        Button {
                            onOpenBrowser(item.sourceURL)
                        } label: {
                            Label("Открыть в браузере", systemImage: "safari")
                        }
                        .buttonStyle(NeonButtonStyle(compact: true))
                        .padding(.top, 4)
                    }
                    #endif
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            actions
        }
        .padding(14)
        .glassPanel(cornerRadius: 20, glow: item.state.isActive ? item.platform.tint : Theme.violet)
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .onTapGesture {
            if item.state == .completed, let file = item.files.first { onPreview(file) }
        }
        .contextMenu { menu }
    }

    // MARK: Части

    private var thumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [item.platform.tint.opacity(0.35), Theme.deep],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: item.mode == .audio ? "waveform" : item.platform.symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            if let url = item.thumbnailURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    }
                }
            }
            if item.state == .completed {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Color.white, Theme.cyan)
                    .shadow(color: Theme.cyan, radius: 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(4)
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stroke))
    }

    @ViewBuilder
    private var statusText: some View {
        switch item.state {
        case .downloading:
            if let total = item.totalBytes {
                Text("\(item.bytesWritten.byteString) / \(total.byteString)")
                    .foregroundStyle(Theme.textSecondary)
            } else {
                Text(item.bytesWritten > 0 ? item.bytesWritten.byteString : item.state.label)
                    .foregroundStyle(Theme.textSecondary)
            }
        case .completed:
            let size = item.files.reduce(Int64(0)) { sum, url in
                sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
            Text(item.files.count > 1 ? "\(item.files.count) файла · \(size.byteString)" : size.byteString)
                .foregroundStyle(Theme.cyan.opacity(0.9))
        case .failed:
            Text(item.state.label).foregroundStyle(Color(red: 1, green: 0.45, blue: 0.5))
        default:
            Text(item.state.label).foregroundStyle(Theme.textSecondary)
        }
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: 8) {
            switch item.state {
            case .queued, .resolving, .choosing, .downloading, .processing:
                Button { manager.cancel(item) } label: { Image(systemName: "xmark") }
                    .buttonStyle(OrbButtonStyle(size: 34))
            case .completed:
                #if os(iOS)
                if !item.files.isEmpty {
                    ShareLink(items: item.files) { Image(systemName: "square.and.arrow.up") }
                        .buttonStyle(OrbButtonStyle(size: 34))
                }
                #else
                Button { reveal() } label: { Image(systemName: "folder") }
                    .buttonStyle(OrbButtonStyle(size: 34))
                    .help("Показать в Finder")
                #endif
            case .failed, .cancelled:
                Button { manager.retry(item) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(OrbButtonStyle(size: 34))
            }
        }
    }

    @ViewBuilder
    private var menu: some View {
        if item.state == .completed, let file = item.files.first {
            Button { onPreview(file) } label: { Label("Просмотр", systemImage: "eye") }
            #if os(macOS)
            Button { reveal() } label: { Label("Показать в Finder", systemImage: "folder") }
            #endif
        }
        Button {
            #if os(iOS)
            UIPasteboard.general.url = item.sourceURL
            #else
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.sourceURL.absoluteString, forType: .string)
            #endif
        } label: { Label("Скопировать ссылку", systemImage: "doc.on.doc") }
        Button { openURL(item.sourceURL) } label: { Label("Открыть источник", systemImage: "safari") }
        Divider()
        Button(role: .destructive) { manager.remove(item, deleteFiles: false) } label: {
            Label("Убрать из списка", systemImage: "minus.circle")
        }
        if !item.files.isEmpty {
            Button(role: .destructive) { manager.remove(item, deleteFiles: true) } label: {
                Label("Удалить файл", systemImage: "trash")
            }
        }
    }

    #if os(macOS)
    private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting(item.files)
    }
    #endif
}

/// Неоновая полоса прогресса; при неизвестном размере — бегущий блик.
struct NeonProgressBar: View {
    var progress: Double?
    var tint: Color = Theme.cyan

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                if let progress {
                    Capsule()
                        .fill(LinearGradient(colors: [tint, Theme.violet, Theme.magenta], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(proxy.size.width * progress, proxy.size.height))
                        .shadow(color: tint.opacity(0.8), radius: 6)
                        .animation(.easeOut(duration: 0.25), value: progress)
                } else {
                    TimelineView(.animation) { timeline in
                        let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                        Capsule()
                            .fill(LinearGradient(colors: [.clear, tint, Theme.magenta, .clear], startPoint: .leading, endPoint: .trailing))
                            .frame(width: proxy.size.width * 0.35)
                            .offset(x: (proxy.size.width * 1.35) * phase - proxy.size.width * 0.35)
                    }
                    .clipShape(Capsule())
                }
            }
        }
    }
}

/// Список вариантов загрузки (качество, отдельные видео, только звук).
struct OptionPicker: View {
    let options: [DownloadOption]
    var onChoose: (DownloadOption) -> Void

    var body: some View {
        VStack(spacing: 8) {
            ForEach(options) { option in
                Button { onChoose(option) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: option.symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(option.isRecommended ? AnyShapeStyle(Theme.neon) : AnyShapeStyle(Theme.textSecondary))
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(option.title)
                                    .font(.system(size: 14, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                if option.isRecommended {
                                    Text("ЛУЧШЕЕ")
                                        .font(Theme.mono(9, weight: .bold))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Theme.cyan))
                                }
                            }
                            Text(option.subtitle)
                                .font(Theme.mono(11))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(option.isRecommended ? Theme.cyan : Color.white.opacity(0.4))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(option.isRecommended ? Theme.cyan.opacity(0.6) : Theme.stroke, lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}
