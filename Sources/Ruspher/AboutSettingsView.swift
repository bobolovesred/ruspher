import SwiftUI
import AppKit

extension SettingsRootView {
    var about: some View {
        let engineDetail: String
        if let arch = state.loadedArch {
            engineDetail = arch == "tinyasr" ? "TinyASR · C API · \(arch)" : "transcribe.cpp · Metal · \(arch)"
        } else {
            engineDetail = "transcribe.cpp · ggml / Metal · TinyASR"
        }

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
                                .foregroundStyle(palette.muted)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(palette.surfaceMuted))
                        }
                        Text(L10n.tr("about.description"))
                            .font(.system(size: 12.5))
                            .foregroundStyle(palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
            }

            SettingsSectionGroup(title: L10n.tr("about.components")) {
                VStack(spacing: 0) {
                    creditRow("GigaAM-v4", "Sber · MIT")
                    Divider().padding(.leading, 14)
                    creditRow("TinyASR", "Telegram Messenger · GPL-3.0")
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
                    creditRow(L10n.tr("about.license"), "MIT + GPL-3.0 (TinyASR)")
                }
            }

            if let update = state.availableUpdate {
                SettingsSectionGroup {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(palette.primaryBg)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L10n.tr("about.update.title", update.version))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.ink)
                            Text(L10n.tr("about.update.subtitle"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(palette.muted)
                        }
                        Spacer()
                        RSPrimaryButton(title: L10n.tr("common.download"), compact: true) {
                            NSWorkspace.shared.open(update.releaseURL)
                        }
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
                            state.availableUpdate = nil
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

}
