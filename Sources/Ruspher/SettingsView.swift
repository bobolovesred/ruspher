import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general, stats, models, translator, dictionary, history, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L10n.tr("settings.section.general")
        case .stats: return L10n.tr("settings.section.stats")
        case .models: return L10n.tr("settings.section.models")
        case .translator: return L10n.tr("settings.section.translator")
        case .dictionary: return L10n.tr("settings.section.dictionary")
        case .history: return L10n.tr("settings.section.history")
        case .about: return L10n.tr("settings.section.about")
        }
    }

    var icon: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .stats: return "chart.bar.xaxis"
        case .models: return "square.stack.3d.up"
        case .translator: return "translate"
        case .dictionary: return "text.badge.checkmark"
        case .history: return "clock.arrow.circlepath"
        case .about: return "info.circle"
        }
    }
}

struct SettingsRootView: View {
    @ObservedObject var state: AppState
    @ObservedObject var history: HistoryStore
    @State private var dictionaryStatus: String?

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.0"
    }

    var onSelectModel: (ModelPreset) -> Void
    var onDownloadModel: (ModelPreset) -> Void
    var onCancelDownload: () -> Void
    var onDeleteModel: (ModelPreset) -> Void
    var onAddCustomModel: (String, String) -> Void
    var onImportLocalModel: () -> Void
    var onReload: () -> Void
    var onCheckPermissions: () -> Void
    var onToggleLaunchAtLogin: (Bool) -> Void

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detail
        }
        .frame(minWidth: 700, idealWidth: 820, minHeight: 500, idealHeight: 600)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .shadow(color: .black.opacity(0.16), radius: 3, x: 0, y: 1)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Ruspher")
                        .font(.system(size: 14, weight: .semibold))
                    Text(state.activeModel.name)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 42)
            .padding(.bottom, 12)

            List(selection: $state.settingsSection) {
                ForEach(SettingsSection.allCases) { item in
                    Label(item.title, systemImage: item.icon)
                        .font(.system(size: 13))
                        .padding(.vertical, 2)
                        .tag(item)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            Spacer(minLength: 0)

            sidebarStatusFooter
        }
        .frame(width: 214)
        .background(.thinMaterial)
        .ignoresSafeArea(.container, edges: .top)
    }

    private var sidebarStatusFooter: some View {
        let ready = state.modelReady && state.axTrusted
        let color: Color = state.modelDownloading ? .blue : (ready ? .green : .orange)
        let label: String = {
            if state.modelDownloading {
                return L10n.tr("settings.status.downloading", Int(state.downloadProgress * 100))
            }
            if !state.modelReady {
                return L10n.tr("settings.status.model_not_ready")
            }
            if !state.axTrusted {
                return L10n.tr("settings.status.need_access")
            }
            return L10n.tr("settings.status.ready")
        }()

        return Button {
            state.settingsSection = .general
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch state.settingsSection {
                case .general: general
                case .stats: StatsDashboardView(state: state, history: history)
                case .models: modelsSection
                case .translator: TranslatorSettingsView(state: state)
                case .dictionary: dictionary
                case .history: historySection
                case .about: about
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 30)
            .padding(.bottom, 28)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 20) {
            header(title: L10n.tr("general.title"), subtitle: L10n.tr("general.subtitle"))

            SettingsSectionGroup(
                title: L10n.tr("lang.label"),
                footer: L10n.tr("lang.footer")
            ) {
                HStack {
                    Text(L10n.tr("lang.label"))
                        .font(.system(size: 13))
                    Spacer()
                    Picker("", selection: $state.appLanguage) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.title).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 210)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            SettingsSectionGroup(title: L10n.tr("general.active_model")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(state.modelReady ? Color.green : (state.modelDownloading ? Color.blue : Color.orange))
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(state.activeModel.name) · \(state.statusText)")
                                .font(.system(size: 13, weight: .medium))
                            Text("\(state.activeModel.localizedSubtitle) · Metal")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()

                        Button(L10n.tr("general.change_model")) { state.settingsSection = .models }
                            .controlSize(.small)

                        if state.modelReady {
                            Button(L10n.tr("common.reload")) { onReload() }
                                .controlSize(.small)
                        } else if !state.modelDownloading && state.activeModel.remoteURL != nil {
                            Button(L10n.tr("common.download")) { onDownloadModel(state.activeModel) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                    }

                    if state.modelDownloading && state.downloadingModelID == state.activeModelID {
                        VStack(alignment: .leading, spacing: 4) {
                            ProgressView(value: state.downloadProgress)
                            Text(L10n.tr("general.downloading_progress", Int(state.downloadProgress * 100)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .padding(.top, 2)
                    }

                    if let error = state.lastError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }

            SettingsSectionGroup(
                title: L10n.tr("general.mic.title"),
                footer: L10n.tr("general.mic.footer")
            ) {
                HStack(spacing: 10) {
                    Text(L10n.tr("general.mic.device"))
                        .font(.system(size: 13))
                    Spacer()
                    Picker("", selection: $state.inputDeviceUID) {
                        Text(L10n.tr("general.mic.system_default")).tag("")
                        if !state.availableInputDevices.isEmpty {
                            Divider()
                            ForEach(state.availableInputDevices) { device in
                                Text(device.isDefault ? L10n.tr("general.mic.device_default", device.name) : device.name)
                                    .tag(device.id)
                            }
                        }
                        if !state.inputDeviceUID.isEmpty,
                           !state.availableInputDevices.contains(where: { $0.id == state.inputDeviceUID }) {
                            Divider()
                            Text(L10n.tr("general.mic.disconnected")).tag(state.inputDeviceUID)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260)

                    Button {
                        state.refreshInputDevices()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12))
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.tr("general.mic.refresh"))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .onAppear { state.refreshInputDevices() }

            SettingsSectionGroup(title: L10n.tr("general.hotkeys.title")) {
                VStack(spacing: 0) {
                    HStack {
                        Text(L10n.tr("general.hotkeys.trigger"))
                            .font(.system(size: 13))
                        Spacer()
                        Picker("", selection: $state.triggerKey) {
                            ForEach(TriggerKey.allCases) { key in
                                Text(key.title).tag(key)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 210)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider().padding(.leading, 14)
                    shortcutRow(keys: [state.triggerKey.shortLabel], title: L10n.tr("general.hotkeys.hold"))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: [state.triggerKey.shortLabel, state.triggerKey == .rightShift ? "⌥" : "⇧"], title: L10n.tr("general.hotkeys.translate", state.translatorSettings.pairLabel))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: ["\(state.triggerKey.shortLabel) ×2"], title: L10n.tr("general.hotkeys.hands_free"))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: ["⌃", "⌥", "Space"], title: L10n.tr("general.hotkeys.toggle"))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: ["⌃", "⌥", "T"], title: L10n.tr("general.hotkeys.toggle_translate"))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: ["⌃", "⌥", "V"], title: L10n.tr("general.hotkeys.paste_last"))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: ["⌃", "⌥", "H"], title: L10n.tr("general.hotkeys.quick_history"))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: ["Esc"], title: L10n.tr("general.hotkeys.cancel"))
                }
            }

            SettingsSectionGroup(
                title: L10n.tr("general.behavior.title"),
                footer: L10n.tr("general.behavior.footer", Int(AudioRecorder.maxRecordingSeconds / 60))
            ) {
                VStack(spacing: 0) {
                    HStack {
                        Text(L10n.tr("general.behavior.launch_at_login"))
                            .font(.system(size: 13))
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { state.launchAtLogin },
                            set: { onToggleLaunchAtLogin($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider().padding(.leading, 14)

                    HStack {
                        Text(L10n.tr("general.behavior.sounds"))
                            .font(.system(size: 13))
                        Spacer()
                        Toggle("", isOn: $state.playSound)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider().padding(.leading, 14)

                    HStack {
                        Text(L10n.tr("general.behavior.auto_space"))
                            .font(.system(size: 13))
                        Spacer()
                        Toggle("", isOn: $state.autoSpace)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider().padding(.leading, 14)

                    HStack {
                        Text(L10n.tr("general.behavior.smart_case"))
                            .font(.system(size: 13))
                        Spacer()
                        Toggle("", isOn: $state.smartCase)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider().padding(.leading, 14)

                    HStack {
                        Text(L10n.tr("general.behavior.voice_commands"))
                            .font(.system(size: 13))
                        Spacer()
                        Toggle("", isOn: $state.voiceCommands)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider().padding(.leading, 14)

                    HStack {
                        Text(L10n.tr("general.behavior.duck_audio"))
                            .font(.system(size: 13))
                        Spacer()
                        Toggle("", isOn: $state.duckAudio)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }

            SettingsSectionGroup(
                title: L10n.tr("general.permissions.title"),
                footer: L10n.tr("general.permissions.footer")
            ) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(state.axTrusted ? Color.green : Color.red)
                        .frame(width: 8, height: 8)
                    Text(state.axTrusted ? L10n.tr("general.permissions.granted") : L10n.tr("general.permissions.missing"))
                        .font(.system(size: 13, weight: .medium))
                    Spacer()
                    Button(state.axTrusted ? L10n.tr("general.permissions.check") : L10n.tr("general.permissions.open")) { onCheckPermissions() }
                        .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
    }

    private func shortcutRow(keys: [String], title: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
            Spacer()
            HStack(spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    KeyCap(key)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var modelsSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            header(
                title: L10n.tr("models.title"),
                subtitle: L10n.tr("models.subtitle")
            )

            if let error = state.lastError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.red)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.red.opacity(0.08)))
            }

            SettingsSectionGroup(title: L10n.tr("models.available")) {
                VStack(spacing: 0) {
                    ForEach(Array(state.models.enumerated()), id: \.element.id) { index, preset in
                        if index > 0 {
                            Divider().padding(.leading, 42)
                        }
                        modelRow(preset)
                    }
                }
            }

            SettingsSectionGroup(
                title: L10n.tr("models.custom.title"),
                footer: L10n.tr("models.custom.footer")
            ) {
                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("https://huggingface.co/.../resolve/main/model.gguf", text: $state.customModelURL)
                            .textFieldStyle(.roundedBorder)

                        HStack(spacing: 8) {
                            TextField(L10n.tr("models.custom.name_placeholder"), text: $state.customModelName)
                                .textFieldStyle(.roundedBorder)

                            Button(L10n.tr("common.download")) {
                                onAddCustomModel(state.customModelName, state.customModelURL)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(
                                state.customModelURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || state.modelDownloading
                                || state.modelLoading
                            )
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

                    Divider().padding(.leading, 14)

                    HStack(spacing: 10) {
                        Button(L10n.tr("models.custom.import_local")) {
                            onImportLocalModel()
                        }
                        .controlSize(.small)
                        .disabled(state.modelLoading || state.modelDownloading)

                        Spacer()

                        Button(L10n.tr("models.custom.open_folder")) {
                            try? FileManager.default.createDirectory(
                                at: ModelManager.shared.modelsDirectory,
                                withIntermediateDirectories: true
                            )
                            NSWorkspace.shared.open(ModelManager.shared.modelsDirectory)
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private func modelRow(_ preset: ModelPreset) -> some View {
        let isActive = state.activeModelID == preset.id
        let isPresent = ModelManager.shared.isPresent(preset)
        let isDownloadingThis = state.modelDownloading && state.downloadingModelID == preset.id
        let isLoadingThis = isActive && state.modelLoading
        let sizeText = ModelManager.shared.downloadedFileSizeLabel(for: preset) ?? preset.localizedSizeLabel

        return HStack(spacing: 12) {
            Group {
                if isLoadingThis {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 18, height: 18)
                } else if isActive && state.modelReady {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.accentColor)
                } else if isActive {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.orange)
                } else {
                    Image(systemName: "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(.quaternary)
                }
            }
            .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(preset.name)
                        .font(.system(size: 13, weight: .semibold))
                    if isActive && state.modelReady {
                        Text(L10n.tr("models.badge.active"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                    }
                    if preset.isCustom {
                        Text(L10n.tr("models.badge.custom"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                }

                Text("\(preset.localizedSubtitle) · \(sizeText)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if isDownloadingThis {
                HStack(spacing: 8) {
                    ProgressView(value: state.downloadProgress)
                        .frame(width: 78)
                    Text("\(Int(state.downloadProgress * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                    Button {
                        onCancelDownload()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.tr("models.cancel_download"))
                }
            } else if isPresent {
                HStack(spacing: 8) {
                    if isActive {
                        Button(isLoadingThis ? L10n.tr("common.loading") : L10n.tr("common.reload")) {
                            onSelectModel(preset)
                        }
                        .controlSize(.small)
                        .disabled(state.modelLoading || state.modelDownloading)
                    } else {
                        Button(L10n.tr("models.select")) {
                            onSelectModel(preset)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(state.modelLoading || state.modelDownloading)
                    }

                    if !isActive || !state.modelReady {
                        Button {
                            onDeleteModel(preset)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(L10n.tr("models.delete_help"))
                        .disabled(state.modelLoading || state.modelDownloading)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    if preset.remoteURL != nil {
                        Button(L10n.tr("common.download")) {
                            onDownloadModel(preset)
                        }
                        .controlSize(.small)
                        .disabled(state.modelDownloading || state.modelLoading)
                    }
                    if preset.isCustom {
                        Button {
                            onDeleteModel(preset)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .disabled(state.modelLoading || state.modelDownloading)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var dictionary: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                header(title: L10n.tr("dict.title"), subtitle: L10n.tr("dict.subtitle"))
                Spacer()
                HStack(spacing: 8) {
                    Button(L10n.tr("dict.import")) {
                        importDictionary()
                    }
                    .controlSize(.small)
                    Button(L10n.tr("dict.export")) {
                        exportDictionary()
                    }
                    .controlSize(.small)
                    .disabled(state.replacements.isEmpty)
                }
            }

            if let dictionaryStatus {
                Text(dictionaryStatus)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            SettingsSectionGroup(
                title: L10n.tr("dict.rules.title"),
                footer: L10n.tr("dict.rules.footer")
            ) {
                VStack(spacing: 0) {
                    ForEach($state.replacements) { $rule in
                        HStack(spacing: 10) {
                            TextField(L10n.tr("dict.from_placeholder"), text: $rule.from)
                                .textFieldStyle(.roundedBorder)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.tertiary)
                            TextField(L10n.tr("dict.to_placeholder"), text: $rule.to)
                                .textFieldStyle(.roundedBorder)
                            Button {
                                state.replacements.removeAll { $0.id == rule.id }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(L10n.tr("dict.delete_rule"))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)

                        Divider().padding(.leading, 14)
                    }

                    Button {
                        state.replacements.append(Replacement(from: "", to: ""))
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(Color.accentColor)
                            Text(L10n.tr("dict.add_rule"))
                                .font(.system(size: 13, weight: .medium))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func exportDictionary() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ruspher-dictionary.json"
        panel.allowedContentTypes = [.json]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let cleaned = state.replacements.filter { !$0.from.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(cleaned)
            try data.write(to: url, options: .atomic)
            dictionaryStatus = L10n.tr("dict.exported", cleaned.count)
        } catch {
            dictionaryStatus = error.localizedDescription
        }
    }

    private func importDictionary() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try Data(contentsOf: url)
            let imported = try JSONDecoder().decode([Replacement].self, from: data)
            let added = state.mergeReplacements(imported)
            dictionaryStatus = L10n.tr("dict.imported", added)
        } catch {
            dictionaryStatus = L10n.tr("dict.import_error")
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                header(title: L10n.tr("history.title"), subtitle: L10n.tr("history.subtitle", L10n.pluralDictations(history.entries.count)))
                Spacer()
                if !history.entries.isEmpty {
                    Button(L10n.tr("history.clear_all")) { history.clear() }
                        .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                TextField(L10n.tr("history.search"), text: $state.settingsQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                if !state.settingsQuery.isEmpty {
                    Button {
                        state.settingsQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )

            if filteredHistory.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: history.entries.isEmpty ? "waveform" : "magnifyingglass")
                        .font(.system(size: 24))
                        .foregroundStyle(.tertiary)
                    Text(history.entries.isEmpty ? L10n.tr("history.empty") : L10n.tr("history.no_results"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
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
        let isCopied = state.copiedHistoryID == entry.id

        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.text)
                    .font(.system(size: 13))
                    .lineLimit(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                if let original = entry.originalText, !original.isEmpty {
                    Text(original)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 6) {
                    if let pair = entry.translationPair {
                        Text(pair)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color(red: 0.96, green: 0.77, blue: 0.26))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color(red: 0.96, green: 0.77, blue: 0.26).opacity(0.16)))
                    }
                    Text(entry.appName)
                        .fontWeight(.medium)
                    Text("·")
                    Text(entry.date, style: .relative)
                    Text("·")
                    Text(L10n.tr("history.duration_sec", entry.duration))
                        .monospacedDigit()
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button {
                    TextInserter.copyToClipboard(entry.text)
                    state.copiedHistoryID = entry.id
                    let copiedID = entry.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        if state.copiedHistoryID == copiedID {
                            state.copiedHistoryID = nil
                        }
                    }
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isCopied ? Color.green : Color.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("common.copy"))

                Button {
                    history.delete(entry.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help(L10n.tr("common.delete"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.62))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
        )
    }

    private var about: some View {
        let engineDetail = state.loadedArch.map { "transcribe.cpp · Metal · \($0)" }
            ?? "transcribe.cpp · ggml / Metal"

        return VStack(alignment: .leading, spacing: 20) {
            header(title: L10n.tr("about.title"), subtitle: L10n.tr("about.subtitle"))

            SettingsSectionGroup {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: .black.opacity(0.20), radius: 8, x: 0, y: 3)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            Text("Ruspher")
                                .font(.system(size: 18, weight: .bold))
                            Text("v\(appVersion)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.primary.opacity(0.07)))
                        }
                        Text(L10n.tr("about.description"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
            }

            SettingsSectionGroup(title: L10n.tr("about.components")) {
                VStack(spacing: 0) {
                    creditRow("GigaAM-v4", "Sber · MIT")
                    Divider().padding(.leading, 14)
                    creditRow("Whisper", "OpenAI · MIT / Apache 2.0")
                    Divider().padding(.leading, 14)
                    creditRow("Parakeet TDT", "NVIDIA · CC BY 4.0")
                    Divider().padding(.leading, 14)
                    creditRow("Qwen3-ASR", "Alibaba · Apache 2.0")
                    Divider().padding(.leading, 14)
                    creditRow(L10n.tr("about.inference"), engineDetail)
                    Divider().padding(.leading, 14)
                    creditRow(L10n.tr("about.overlay"), "Native Metal · CrystalizedBall")
                    Divider().padding(.leading, 14)
                    creditRow(L10n.tr("about.license"), "MIT")
                }
            }

            if let update = state.availableUpdate {
                SettingsSectionGroup {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.tr("about.update.title", update.version))
                                .font(.system(size: 13, weight: .semibold))
                            Text(L10n.tr("about.update.subtitle"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(L10n.tr("common.download")) {
                            NSWorkspace.shared.open(update.releaseURL)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }

            if let status = state.updateStatusMessage {
                HStack(spacing: 8) {
                    Text(status)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if state.updateRepoPrivate {
                        Button(L10n.tr("about.update.open_releases")) {
                            NSWorkspace.shared.open(UpdateChecker.releasesPageURL)
                        }
                        .controlSize(.small)
                    }
                }
            }

            HStack {
                Text("~/Library/Logs/Ruspher.log")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Spacer()
                Button {
                    state.checkingForUpdates = true
                    state.updateRepoPrivate = false
                    state.updateStatusMessage = L10n.tr("about.update.checking")
                    UpdateChecker.checkIfNeeded(force: true) { outcome in
                        state.checkingForUpdates = false
                        switch outcome {
                        case .available(let info):
                            state.availableUpdate = info
                            state.updateRepoPrivate = false
                            state.updateStatusMessage = L10n.tr("about.update.found", info.version)
                        case .upToDate(let current):
                            state.availableUpdate = nil
                            state.updateRepoPrivate = false
                            state.updateStatusMessage = L10n.tr("about.update.up_to_date", current)
                        case .unavailablePrivateOrNotFound:
                            state.availableUpdate = nil
                            state.updateRepoPrivate = true
                            state.updateStatusMessage = L10n.tr("about.update.private")
                        case .failed(let message):
                            state.updateRepoPrivate = false
                            state.updateStatusMessage = L10n.tr("about.update.failed", message)
                        }
                    }
                } label: {
                    if state.checkingForUpdates {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Text(L10n.tr("about.update.check_button"))
                    }
                }
                .disabled(state.checkingForUpdates)
                .controlSize(.small)
                Button(L10n.tr("about.show_log")) {
                    NSWorkspace.shared.activateFileViewerSelecting([Log.fileURL])
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: - Pieces

    private func header(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }

    private func creditRow(_ name: String, _ detail: String) -> some View {
        HStack {
            Text(name)
                .font(.system(size: 13))
            Spacer()
            Text(detail)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct SettingsSectionGroup<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    var fillHeight: Bool = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }

            content
                .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: fillHeight ? .topLeading : .leading)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.62))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )

            if let footer {
                Text(footer)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
        }
    }
}

struct KeyCap: View {
    let label: String

    init(_ label: String) {
        self.label = label
    }

    var body: some View {
        Text(label)
            .font(.system(size: 11.5, weight: .medium, design: .rounded))
            .foregroundStyle(.primary.opacity(0.88))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(nsColor: .controlBackgroundColor),
                                Color(nsColor: .controlBackgroundColor).opacity(0.75)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.10), radius: 1, x: 0, y: 1)
    }
}
