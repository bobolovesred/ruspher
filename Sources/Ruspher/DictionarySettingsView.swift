import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension SettingsRootView {
    var dictionary: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline) {
                header(title: L10n.tr("dict.title"), subtitle: L10n.tr("dict.subtitle"))
                Spacer()
                HStack(spacing: 8) {
                    RSSecondaryButton(title: L10n.tr("dict.import"), compact: true) {
                        importDictionary()
                    }
                    RSSecondaryButton(
                        title: L10n.tr("dict.export"),
                        isEnabled: !state.settings.replacements.isEmpty,
                        compact: true
                    ) {
                        exportDictionary()
                    }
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
                    ForEach($state.settings.replacements) { $rule in
                        HStack(spacing: 10) {
                            TextField(L10n.tr("dict.from_placeholder"), text: $rule.from)
                                .textFieldStyle(.roundedBorder)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.tertiary)
                            TextField(L10n.tr("dict.to_placeholder"), text: $rule.to)
                                .textFieldStyle(.roundedBorder)
                            Button {
                                state.settings.replacements.removeAll { $0.id == rule.id }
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
                        state.settings.replacements.append(Replacement(from: "", to: ""))
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .foregroundStyle(palette.primaryBg)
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

        let cleaned = state.settings.replacements.filter { !$0.from.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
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

}
