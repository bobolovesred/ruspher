import SwiftUI
import AppKit

enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general, dictionary, history, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "Основное"
        case .dictionary: return "Словарь"
        case .history: return "История"
        case .about: return "О приложении"
        }
    }

    var icon: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .dictionary: return "text.badge.checkmark"
        case .history: return "clock.arrow.circlepath"
        case .about: return "info.circle"
        }
    }
}

struct SettingsRootView: View {
    @ObservedObject var state: AppState
    @ObservedObject var history: HistoryStore

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2"
    }

    var onDownload: () -> Void
    var onReload: () -> Void
    var onCheckPermissions: () -> Void
    var onToggleLaunchAtLogin: (Bool) -> Void

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detail
        }
        .frame(width: 800, height: 600)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ruspher").font(.system(size: 15, weight: .semibold))
                    Text("GigaAM-v4").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 10)

            List(selection: $state.settingsSection) {
                ForEach(SettingsSection.allCases) { item in
                    Label(item.title, systemImage: item.icon)
                        .tag(item)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
        .frame(width: 210)
        .background(.thinMaterial)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch state.settingsSection {
                case .general: general
                case .dictionary: dictionary
                case .history: historySection
                case .about: about
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(title: "Основное", subtitle: "Модель, клавиши и поведение")

            SettingsCard(title: "Модель", icon: "brain") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(state.modelReady ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        Text(state.statusText).font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text("GigaAM-v4 · Q8_0 · 255 МБ")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if state.modelDownloading {
                        ProgressView(value: state.downloadProgress)
                        Text("Скачиваю… \(Int(state.downloadProgress * 100))%")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if state.modelReady {
                        HStack(spacing: 10) {
                            Button("Перезагрузить") { onReload() }
                            Text("GigaAM-v4 · MIT · работает офлайн")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Button("Скачать модель (255 МБ)") { onDownload() }
                            .buttonStyle(.borderedProminent)
                        Text("Один раз. Дальше всё работает без сети.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let error = state.lastError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
            }

            SettingsCard(title: "Клавиши", icon: "keyboard") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        KeyCap("⌥")
                        Text("правый Option — удерживайте и говорите")
                            .font(.callout)
                        Spacer()
                    }
                    HStack(spacing: 10) {
                        KeyCap("⌃⌥Space")
                        Text("старт / стоп")
                            .font(.callout)
                        Spacer()
                    }
                    HStack(spacing: 10) {
                        KeyCap("Esc")
                        Text("отменить запись")
                            .font(.callout)
                        Spacer()
                    }
                }
            }

            SettingsCard(title: "Поведение", icon: "switch.2") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Запускать при входе", isOn: Binding(
                        get: { state.launchAtLogin },
                        set: { onToggleLaunchAtLogin($0) }
                    ))
                    Toggle("Звуки старта и остановки", isOn: $state.playSound)
                    Text("Одна диктовка — до \(Int(AudioRecorder.maxRecordingSeconds / 60)) минут.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.switch)
            }

            SettingsCard(title: "Разрешения", icon: "lock.shield") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(state.axTrusted ? Color.green : Color.red)
                            .frame(width: 8, height: 8)
                        Text(state.axTrusted ? "Универсальный доступ выдан" : "Универсальный доступ не выдан")
                            .font(.callout.weight(.medium))
                        Spacer()
                        Button(state.axTrusted ? "Проверить" : "Открыть настройки") { onCheckPermissions() }
                    }
                    Text("Нужен, чтобы ловить хоткей и вставлять текст в другие приложения. Микрофон запрашивается автоматически.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var dictionary: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(title: "Словарь замен", subtitle: "Как слышится → как писать")

            SettingsCard(title: "Правила", icon: "text.badge.checkmark") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach($state.replacements) { $rule in
                        HStack(spacing: 8) {
                            TextField("как слышится", text: $rule.from)
                                .textFieldStyle(.roundedBorder)
                            Image(systemName: "arrow.right")
                                .foregroundStyle(.secondary)
                            TextField("как писать", text: $rule.to)
                                .textFieldStyle(.roundedBorder)
                            Button {
                                state.replacements.removeAll { $0.id == rule.id }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }

                    Button {
                        state.replacements.append(Replacement(from: "", to: ""))
                    } label: {
                        Label("Добавить правило", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                    .padding(.top, 4)
                }
            }

            Text("Например: «гитхаб» → GitHub, «гигаем» → GigaAM. Применяется после распознавания.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                header(title: "История", subtitle: "\(history.entries.count) диктовок")
                Spacer()
                if !history.entries.isEmpty {
                    Button("Очистить") { history.clear() }
                        .buttonStyle(.borderless)
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Поиск по тексту", text: $state.settingsQuery)
                    .textFieldStyle(.plain)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))

            if filteredHistory.isEmpty {
                Text(history.entries.isEmpty ? "Пока пусто. Надиктуйте что-нибудь." : "Ничего не найдено.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.top, 20)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(filteredHistory) { entry in
                        historyRow(entry)
                    }
                }
            }
        }
    }

    private var filteredHistory: [HistoryEntry] {
        guard !state.settingsQuery.isEmpty else { return history.entries }
        return history.entries.filter { $0.text.localizedCaseInsensitiveContains(state.settingsQuery) }
    }

    private func historyRow(_ entry: HistoryEntry) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.text)
                    .font(.callout)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text(entry.appName)
                    Text("·")
                    Text(entry.date, style: .relative)
                    Text("·")
                    Text(String(format: "%.1f с", entry.duration))
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                TextInserter.copyToClipboard(entry.text)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Скопировать")
            Button {
                history.delete(entry.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Удалить")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.05), lineWidth: 1)
        )
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(title: "О приложении", subtitle: "Ruspher \(appVersion)")

            SettingsCard(title: "Ruspher", icon: "waveform") {
                HStack(alignment: .top, spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Локальная диктовка для macOS")
                            .font(.system(size: 14, weight: .semibold))
                        Text("GigaAM-v4 от Сбера, transcribe.cpp, Metal. Аудио не покидает Mac.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            SettingsCard(title: "Технологии", icon: "cpu") {
                VStack(alignment: .leading, spacing: 6) {
                    credit("GigaAM-v4", "Sber · MIT")
                    credit("transcribe.cpp", "GGUF / ggml · Metal")
                    credit("Ruspher", "исходники открыты · MIT")
                }
            }

            Text("Лог: ~/Library/Logs/Ruspher.log")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: - Pieces

    private func header(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 22, weight: .bold))
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func credit(_ name: String, _ detail: String) -> some View {
        HStack {
            Text(name).font(.callout.weight(.medium))
            Spacer()
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct SettingsCard<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }
}

struct KeyCap: View {
    let label: String

    init(_ label: String) {
        self.label = label
    }

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}
