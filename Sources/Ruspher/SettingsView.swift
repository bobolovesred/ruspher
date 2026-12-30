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
    @State var dictionaryStatus: String?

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


    // MARK: - Pieces

    func header(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
    }

    func creditRow(_ name: String, _ detail: String) -> some View {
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
