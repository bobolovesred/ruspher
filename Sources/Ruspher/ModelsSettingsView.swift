import SwiftUI
import AppKit

extension SettingsRootView {
    private var visibleModelError: String? {
        guard let error = state.lastError, error != L10n.tr("general.behavior.launch_error") else {
            return nil
        }
        return error
    }

    var modelsSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            header(
                title: L10n.tr("models.title"),
                subtitle: L10n.tr("models.subtitle")
            )

            if let error = visibleModelError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(palette.danger)
                    Text(error)
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.danger)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.dangerBg))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(palette.danger.opacity(0.22), lineWidth: 1)
                )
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

                            RSPrimaryButton(
                                title: L10n.tr("common.download"),
                                isEnabled: !(state.customModelURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    || state.modelDownloading
                                    || state.modelLoading),
                                compact: true
                            ) {
                                onAddCustomModel(state.customModelName, state.customModelURL)
                            }
                        }

                        if let error = visibleModelError {
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.danger)
                                Text(error)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(palette.danger)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

                    Divider().padding(.leading, 14)

                    HStack(spacing: 10) {
                        RSSecondaryButton(
                            title: L10n.tr("models.custom.import_local"),
                            isEnabled: !(state.modelLoading || state.modelDownloading),
                            compact: true
                        ) {
                            onImportLocalModel()
                        }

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
                    .accessibilityLabel(L10n.tr("models.cancel_download"))
                }
            } else if isPresent {
                HStack(spacing: 8) {
                    if isActive {
                        RSSecondaryButton(
                            title: isLoadingThis ? L10n.tr("common.loading") : L10n.tr("common.reload"),
                            isEnabled: !(state.modelLoading || state.modelDownloading),
                            compact: true
                        ) {
                            onSelectModel(preset)
                        }
                    } else {
                        RSPrimaryButton(
                            title: L10n.tr("models.select"),
                            isEnabled: !(state.modelLoading || state.modelDownloading),
                            compact: true
                        ) {
                            onSelectModel(preset)
                        }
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
                        .accessibilityLabel(L10n.tr("models.delete_help"))
                        .disabled(state.modelLoading || state.modelDownloading)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    if preset.remoteURL != nil {
                        RSSecondaryButton(
                            title: L10n.tr("common.download"),
                            isEnabled: !(state.modelDownloading || state.modelLoading),
                            compact: true
                        ) {
                            onDownloadModel(preset)
                        }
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
                        .help(L10n.tr("models.delete_help"))
                        .accessibilityLabel(L10n.tr("models.delete_help"))
                        .disabled(state.modelLoading || state.modelDownloading)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

}
