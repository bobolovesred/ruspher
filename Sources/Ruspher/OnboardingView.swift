import SwiftUI
import AppKit

struct OnboardingView: View {
    @ObservedObject var state: AppState

    var onDownload: () -> Void
    var onCheckPermissions: () -> Void
    var onFinish: () -> Void

    private var canFinish: Bool {
        state.modelReady && state.axTrusted
    }

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)

            // Subtle atmospheric aura behind the hero orb, works in both Light and Dark mode
            RadialGradient(
                colors: [
                    Color(red: 0.58, green: 0.45, blue: 1.0).opacity(0.15),
                    Color(red: 0.30, green: 0.66, blue: 1.0).opacity(0.06),
                    .clear
                ],
                center: UnitPoint(x: 0.5, y: 0.17),
                startRadius: 10,
                endRadius: 230
            )

            VStack(spacing: 22) {
                heroHeader
                stepsCard

                if let error = state.lastError {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.orange.opacity(0.08))
                    )
                }

                Spacer(minLength: 0)

                HStack {
                    Button(L10n.tr("onboarding.later")) { onFinish() }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button {
                        onFinish()
                    } label: {
                        Text(L10n.tr("onboarding.start"))
                            .frame(minWidth: 132)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!canFinish)
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 38)
            .padding(.bottom, 28)
        }
        .frame(width: 620, height: 560)
    }

    private var heroHeader: some View {
        VStack(spacing: 12) {
            // Live Metal Crystal Orb inside its obsidian glass lens
            ZStack {
                Circle()
                    .fill(Color(red: 0.58, green: 0.45, blue: 1.0).opacity(0.16))
                    .frame(width: 96, height: 96)
                    .blur(radius: 14)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(red: 0.08, green: 0.08, blue: 0.13),
                                Color(red: 0.03, green: 0.03, blue: 0.06)
                            ],
                            center: .center,
                            startRadius: 4,
                            endRadius: 42
                        )
                    )
                    .frame(width: 82, height: 82)

                CrystalBallView(level: 0.22, mode: .recording, active: true)
                    .frame(width: 118, height: 118)
                    .clipShape(Circle().inset(by: 19))

                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                .white.opacity(0.32),
                                .white.opacity(0.06),
                                Color(red: 0.58, green: 0.45, blue: 1.0).opacity(0.32)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                    .frame(width: 82, height: 82)
            }
            .shadow(color: .black.opacity(0.24), radius: 14, x: 0, y: 6)

            VStack(spacing: 5) {
                Text("Ruspher")
                    .font(.system(size: 28, weight: .bold))
                Text(L10n.tr("onboarding.subtitle", state.activeModel.name))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var stepsCard: some View {
        VStack(spacing: 0) {
            stepRow(
                icon: "keyboard",
                iconColor: Color(red: 0.58, green: 0.45, blue: 1.0),
                title: L10n.tr("onboarding.step1.title"),
                subtitle: L10n.tr("onboarding.step1.subtitle", state.triggerKey.shortLabel),
                trailing: AnyView(
                    HStack(spacing: 4) {
                        KeyCap(state.triggerKey.shortLabel)
                    }
                )
            )

            Divider().padding(.leading, 56)

            stepRow(
                icon: "hand.raised.fill",
                iconColor: state.axTrusted ? .green : .orange,
                title: L10n.tr("onboarding.step2.title"),
                subtitle: state.axTrusted
                    ? L10n.tr("onboarding.step2.granted")
                    : L10n.tr("onboarding.step2.missing"),
                trailing: AnyView(
                    Group {
                        if state.axTrusted {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 19))
                                .foregroundStyle(.green)
                        } else {
                            Button(L10n.tr("onboarding.step2.allow")) { onCheckPermissions() }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                    }
                )
            )

            Divider().padding(.leading, 56)

            stepRow(
                icon: "cpu",
                iconColor: state.modelReady ? .green : Color(red: 0.32, green: 0.72, blue: 1.0),
                title: L10n.tr("onboarding.step3.title", state.activeModel.name),
                subtitle: state.modelReady
                    ? L10n.tr("onboarding.step3.ready")
                    : L10n.tr("onboarding.step3.missing", state.activeModel.localizedSizeLabel),
                trailing: AnyView(modelControl)
            )
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    private func stepRow(
        icon: String,
        iconColor: Color,
        title: String,
        subtitle: String,
        trailing: AnyView
    ) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(iconColor.opacity(0.14))
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(iconColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var modelControl: some View {
        if state.modelDownloading {
            HStack(spacing: 8) {
                ProgressView(value: state.downloadProgress)
                    .frame(width: 84)
                Text("\(Int(state.downloadProgress * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        } else if state.modelLoading {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(L10n.tr("common.loading"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if state.modelReady {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 19))
                .foregroundStyle(.green)
        } else {
            Button(L10n.tr("common.download")) { onDownload() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(state.modelDownloading)
        }
    }
}
