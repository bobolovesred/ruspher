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
            background

            VStack(spacing: 22) {
                icon
                title

                VStack(spacing: 12) {
                    stepCard(
                        number: 1,
                        title: "Говорите",
                        subtitle: "Зажмите правый ⌥ в любом приложении и отпустите, когда закончите.",
                        trailing: AnyView(KeyCap("⌥"))
                    )

                    stepCard(
                        number: 2,
                        title: "Универсальный доступ",
                        subtitle: state.axTrusted
                            ? "Выдан. Хоткей и вставка работают."
                            : "Нужен, чтобы ловить клавишу и вставлять текст.",
                        trailing: AnyView(
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(state.axTrusted ? Color.green : Color.orange)
                                    .frame(width: 8, height: 8)
                                if !state.axTrusted {
                                    Button("Разрешить") { onCheckPermissions() }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                }
                            }
                        )
                    )

                    stepCard(
                        number: 3,
                        title: "Модель GigaAM-v4",
                        subtitle: state.modelReady
                            ? "Загружена и готова. Всё работает офлайн."
                            : "255 МБ, скачивается один раз.",
                        trailing: AnyView(modelControl)
                    )
                }

                Spacer(minLength: 0)

                HStack(spacing: 12) {
                    Button("Настроить позже") { onFinish() }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Button {
                        onFinish()
                    } label: {
                        Text("Начать")
                            .frame(minWidth: 110)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!canFinish)
                }
            }
            .padding(34)
        }
        .frame(width: 640, height: 600)
    }

    private var background: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.07, green: 0.06, blue: 0.16),
                    Color(red: 0.13, green: 0.07, blue: 0.24),
                    Color(red: 0.04, green: 0.10, blue: 0.22)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(Color(red: 0.45, green: 0.22, blue: 0.85).opacity(0.35))
                .frame(width: 340, height: 340)
                .blur(radius: 90)
                .offset(x: -190, y: -190)

            Circle()
                .fill(Color(red: 0.10, green: 0.55, blue: 0.90).opacity(0.28))
                .frame(width: 320, height: 320)
                .blur(radius: 90)
                .offset(x: 210, y: 210)
        }
    }

    private var icon: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .frame(width: 92, height: 92)
            .shadow(color: .black.opacity(0.35), radius: 20, x: 0, y: 10)
    }

    private var title: some View {
        VStack(spacing: 6) {
            Text("Ruspher")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text("Локальная диктовка на GigaAM-v4. Ничего не уходит в сеть.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.65))
        }
    }

    private func stepCard(number: Int, title: String, subtitle: String, trailing: AnyView) -> some View {
        HStack(spacing: 14) {
            Text("\(number)")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Circle().fill(.white.opacity(0.12)))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)
            trailing
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var modelControl: some View {
        if state.modelDownloading {
            HStack(spacing: 8) {
                ProgressView(value: state.downloadProgress)
                    .frame(width: 90)
                Text("\(Int(state.downloadProgress * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
            }
        } else if state.modelReady {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20))
                .foregroundStyle(Color(red: 0.25, green: 0.88, blue: 0.55))
        } else {
            Button("Скачать 255 МБ") { onDownload() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
    }
}
