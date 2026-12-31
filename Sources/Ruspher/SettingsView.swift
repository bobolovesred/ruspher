import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general, stats, models, llm, translator, dictionary, history, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L10n.tr("settings.section.general")
        case .stats: return L10n.tr("settings.section.stats")
        case .models: return L10n.tr("settings.section.models")
        case .llm: return L10n.tr("settings.section.llm")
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
        case .llm: return "sparkles"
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
    @State var dictionaryStatus: String?
    @Environment(\.colorScheme) private var colorScheme

    var palette: RSPalette { RSPalette(colorScheme: colorScheme) }

    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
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
        .background(palette.canvas)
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
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.ink)
                    Text(state.activeModel.name)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 42)
            .padding(.bottom, 12)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(SettingsSection.allCases) { item in
                        let selected = state.settingsSection == item
                        Button {
                            state.settingsSection = item
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 13, weight: .medium))
                                    .frame(width: 18)
                                Text(item.title)
                                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(selected ? palette.ink : palette.muted)
                            .padding(.horizontal, 10)
                            .frame(height: 36)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(selected ? palette.sidebarActiveBg : Color.clear)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
            }

            Spacer(minLength: 0)

            sidebarStatusFooter
        }
        .frame(width: 214)
        .background(palette.sidebarBg)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(palette.border)
                .frame(width: 1)
        }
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
                    .foregroundStyle(palette.muted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(palette.surfaceMuted.opacity(palette.isDark ? 0.55 : 0.8))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(palette.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.bottom, 14)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        ZStack(alignment: .topLeading) {
            RSAmbientBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch state.settingsSection {
                    case .general: general
                    case .stats: StatsDashboardView(state: state, history: history)
                    case .models: modelsSection
                    case .llm: LLMSettingsView(state: state)
                    case .translator: TranslatorSettingsView(state: state)
                    case .dictionary: dictionary
                    case .history: historySection
                    case .about: about
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 42)
                .padding(.bottom, 28)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .tint(palette.primaryBg)
        }
    }


    // MARK: - Pieces

    func header(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(palette.ink)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(palette.muted)
        }
    }

    func creditRow(_ name: String, _ detail: String) -> some View {
        HStack {
            Text(name)
                .font(.system(size: 13))
                .foregroundStyle(palette.ink)
            Spacer()
            Text(detail)
                .font(.system(size: 12.5))
                .foregroundStyle(palette.muted)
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
    @Environment(\.colorScheme) private var colorScheme

    private var palette: RSPalette { RSPalette(colorScheme: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.muted)
                    .padding(.leading, 4)
            }

            RSCard(padding: 0) {
                content
                    .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: fillHeight ? .topLeading : .leading)
            }
            .frame(maxHeight: fillHeight ? .infinity : nil, alignment: .topLeading)

            if let footer {
                Text(footer)
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.muted)
                    .padding(.leading, 4)
            }
        }
    }
}

struct KeyCap: View {
    let label: String
    @Environment(\.colorScheme) private var colorScheme

    init(_ label: String) {
        self.label = label
    }

    var body: some View {
        let palette = RSPalette(colorScheme: colorScheme)
        Text(label)
            .font(.system(size: 11.5, weight: .medium, design: .rounded))
            .foregroundStyle(palette.ink.opacity(0.88))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [palette.surfaceElevated, palette.surfaceMuted],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(palette.borderStrong, lineWidth: 0.75)
            )
            .shadow(color: .black.opacity(0.10), radius: 1, x: 0, y: 1)
    }
}
