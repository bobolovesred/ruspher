import SwiftUI
import AppKit

extension SettingsRootView {
    var general: some View {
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
                    Picker("", selection: $state.settings.appLanguage) {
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
                            .fill(state.modelReady ? Color.green : ((state.modelDownloading || state.modelLoading) ? Color.blue : Color.orange))
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(state.activeModel.name) · \(state.statusText)")
                                .font(.system(size: 13, weight: .medium))
                            Text("\(state.activeModel.localizedSubtitle) · Metal")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()

                        RSSecondaryButton(title: L10n.tr("general.change_model"), compact: true) {
                            state.settingsSection = .models
                        }

                        if state.modelLoading {
                            ProgressView()
                                .controlSize(.small)
                        } else if state.modelReady || ModelManager.shared.isPresent(state.activeModel) {
                            RSSecondaryButton(title: L10n.tr("common.reload"), compact: true) {
                                onReload()
                            }
                            .disabled(state.modelDownloading)
                        } else if !state.modelDownloading && state.activeModel.remoteURL != nil {
                            RSPrimaryButton(title: L10n.tr("common.download"), compact: true) {
                                onDownloadModel(state.activeModel)
                            }
                            .disabled(state.modelDownloading)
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

                    if let error = state.lastError, !isLaunchAtLoginError(error) {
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
                    Picker("", selection: $state.settings.inputDeviceUID) {
                        Text(L10n.tr("general.mic.system_default")).tag("")
                        if !state.availableInputDevices.isEmpty {
                            Divider()
                            ForEach(state.availableInputDevices) { device in
                                Text(device.isDefault ? L10n.tr("general.mic.device_default", device.name) : device.name)
                                    .tag(device.id)
                            }
                        }
                        if !state.settings.inputDeviceUID.isEmpty,
                           !state.availableInputDevices.contains(where: { $0.id == state.settings.inputDeviceUID }) {
                            Divider()
                            Text(L10n.tr("general.mic.disconnected")).tag(state.settings.inputDeviceUID)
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
                    .accessibilityLabel(L10n.tr("general.mic.refresh"))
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
                        Picker("", selection: $state.settings.triggerKey) {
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
                    shortcutRow(keys: [state.settings.triggerKey.shortLabel], title: L10n.tr("general.hotkeys.hold"))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: [state.settings.triggerKey.shortLabel, state.settings.triggerKey == .rightShift ? "⌥" : "⇧"], title: L10n.tr("general.hotkeys.translate", state.translatorSettings.pairLabel))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: ["\(state.settings.triggerKey.shortLabel) ×2"], title: L10n.tr("general.hotkeys.hands_free"))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: ["⌃", "⌥", "Space"], title: L10n.tr("general.hotkeys.toggle"))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: ["⌃", "⌥", "T"], title: L10n.tr("general.hotkeys.toggle_translate"))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: ["⌥", "/"], title: L10n.tr("general.hotkeys.command_mode"))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: ["⌃", "⌥", "V"], title: L10n.tr("general.hotkeys.paste_last"))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: ["⌃", "⌥", "H"], title: L10n.tr("general.hotkeys.quick_history"))
                    Divider().padding(.leading, 14)
                    shortcutRow(keys: ["⌃", "⌥", "N"], title: L10n.tr("general.hotkeys.scratchpad"))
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

                    if let error = state.lastError, isLaunchAtLoginError(error) {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 10)
                    }

                    Divider().padding(.leading, 14)

                    HStack {
                        Text(L10n.tr("general.behavior.sounds"))
                            .font(.system(size: 13))
                        Spacer()
                        Toggle("", isOn: $state.settings.playSound)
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
                        Toggle("", isOn: $state.settings.autoSpace)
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
                        Toggle("", isOn: $state.settings.smartCase)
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
                        Toggle("", isOn: $state.settings.voiceCommands)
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
                        Toggle("", isOn: $state.settings.duckAudio)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }

            SettingsSectionGroup(
                title: L10n.tr("polish.title"),
                footer: L10n.tr("polish.footer")
            ) {
                VStack(spacing: 0) {
                    HStack {
                        Text(L10n.tr("polish.level.label"))
                            .font(.system(size: 13))
                        Spacer()
                        Picker("", selection: $state.settings.polishLevel) {
                            ForEach(PolishLevel.allCases) { level in
                                Text(level.title).tag(level)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 260)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider().padding(.leading, 14)

                    HStack {
                        Text(L10n.tr("polish.style.label"))
                            .font(.system(size: 13))
                        Spacer()
                        Picker("", selection: $state.settings.polishStyle) {
                            ForEach(PolishStyle.allCases) { style in
                                Text(style.title).tag(style)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }

            SettingsSectionGroup(
                title: L10n.tr("profiles.title"),
                footer: L10n.tr("profiles.footer")
            ) {
                VStack(spacing: 0) {
                    if state.settings.appProfiles.isEmpty {
                        HStack {
                            Text(L10n.tr("profiles.empty"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    } else {
                        ForEach($state.settings.appProfiles) { $profile in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Text(profile.appName)
                                        .font(.system(size: 13, weight: .semibold))
                                    Text(profile.bundleID)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                    Spacer()
                                    Button {
                                        state.settings.appProfiles.removeAll { $0.id == profile.id }
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                    .help(L10n.tr("profiles.delete"))
                                    .accessibilityLabel(L10n.tr("profiles.delete"))
                                }

                                HStack(spacing: 12) {
                                    Picker(L10n.tr("polish.level.label"), selection: $profile.polishLevel) {
                                        ForEach(PolishLevel.allCases) { level in
                                            Text(level.title).tag(level)
                                        }
                                    }
                                    .labelsHidden()
                                    .controlSize(.small)
                                    .frame(width: 120)

                                    Picker(L10n.tr("polish.style.label"), selection: $profile.polishStyle) {
                                        ForEach(PolishStyle.allCases) { style in
                                            Text(style.title).tag(style)
                                        }
                                    }
                                    .labelsHidden()
                                    .controlSize(.small)
                                    .frame(width: 115)

                                    Toggle(L10n.tr("profiles.auto_space"), isOn: $profile.autoSpace)
                                        .toggleStyle(.checkbox)
                                        .controlSize(.small)
                                    Toggle(L10n.tr("profiles.strip_period"), isOn: $profile.stripTrailingPeriod)
                                        .toggleStyle(.checkbox)
                                        .controlSize(.small)
                                    Spacer(minLength: 0)
                                }
                                .font(.system(size: 11))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)

                            Divider().padding(.leading, 14)
                        }
                    }

                    HStack(spacing: 10) {
                        RSSecondaryButton(title: L10n.tr("profiles.add_starters"), compact: true) {
                            state.addStarterAppProfiles()
                        }

                        Menu(L10n.tr("profiles.add_running")) {
                            let existing = Set(state.settings.appProfiles.map(\.bundleID))
                            let running = NSWorkspace.shared.runningApplications
                                .filter { $0.activationPolicy == .regular }
                                .compactMap { app -> (String, String)? in
                                    guard let id = app.bundleIdentifier,
                                          id != Bundle.main.bundleIdentifier,
                                          !existing.contains(id) else { return nil }
                                    return (id, app.localizedName ?? id)
                                }
                                .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
                            ForEach(running, id: \.0) { bundleID, name in
                                Button(name) {
                                    state.settings.appProfiles.append(
                                        AppProfile(
                                            bundleID: bundleID,
                                            appName: name,
                                            polishLevel: state.settings.polishLevel,
                                            polishStyle: state.settings.polishStyle,
                                            autoSpace: state.settings.autoSpace,
                                            smartCase: state.settings.smartCase,
                                            stripTrailingPeriod: false
                                        )
                                    )
                                }
                            }
                        }
                        .controlSize(.small)
                        .fixedSize()

                        Spacer()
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
                    RSSecondaryButton(
                        title: state.axTrusted ? L10n.tr("general.permissions.check") : L10n.tr("general.permissions.open"),
                        compact: true
                    ) { onCheckPermissions() }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
        .onChange(of: state.launchAtLogin) { _, _ in
            clearLaunchAtLoginErrorIfNeeded()
        }
    }

    private func isLaunchAtLoginError(_ message: String) -> Bool {
        message == L10n.tr("general.behavior.launch_error")
    }

    private func clearLaunchAtLoginErrorIfNeeded() {
        if let error = state.lastError, isLaunchAtLoginError(error) {
            state.lastError = nil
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

}
