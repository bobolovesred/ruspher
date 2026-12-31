import SwiftUI
import AppKit
import Foundation

/// Pure filtering for the Settings → History search field.
enum HistoryFilter {
    static func apply(entries: [HistoryEntry], query: String) -> [HistoryEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }
        return entries.filter { entry in
            entry.text.localizedCaseInsensitiveContains(trimmed)
                || entry.appName.localizedCaseInsensitiveContains(trimmed)
                || (entry.originalText?.localizedCaseInsensitiveContains(trimmed) ?? false)
                || (entry.translationPair?.localizedCaseInsensitiveContains(trimmed) ?? false)
        }
    }
}

/// Formats history timestamps using the in-app language rather than the system
/// locale (`Text(date, style: .relative)` ignores `L10n.locale`).
enum HistoryDateFormatting {
    private static let lock = NSLock()
    private static var formatters: [String: RelativeDateTimeFormatter] = [:]

    static func relativeString(
        for date: Date,
        relativeTo now: Date = Date(),
        locale: Locale = L10n.locale
    ) -> String {
        let formatter = cachedFormatter(for: locale)
        return formatter.localizedString(for: date, relativeTo: now)
    }

    private static func cachedFormatter(for locale: Locale) -> RelativeDateTimeFormatter {
        let key = locale.identifier
        lock.lock()
        defer { lock.unlock() }
        if let cached = formatters[key] {
            return cached
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .abbreviated
        formatter.dateTimeStyle = .numeric
        formatters[key] = formatter
        return formatter
    }
}

extension SettingsRootView {
    var historySection: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                header(title: L10n.tr("history.title"), subtitle: L10n.tr("history.subtitle", L10n.pluralDictations(history.entries.count)))
                Spacer()
                if !history.entries.isEmpty {
                    RSSecondaryButton(title: L10n.tr("history.clear_all"), isDestructive: true, compact: true) {
                        confirmClearHistory()
                    }
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.muted)
                TextField(L10n.tr("history.search"), text: $state.settingsQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.ink)
                if !state.settingsQuery.isEmpty {
                    Button {
                        state.settingsQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(palette.muted)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L10n.tr("scratchpad.clear"))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(palette.border, lineWidth: 1)
            )

            if filteredHistory.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: history.entries.isEmpty ? "waveform" : "magnifyingglass")
                        .font(.system(size: 24))
                        .foregroundStyle(palette.muted.opacity(0.75))
                    Text(history.entries.isEmpty ? L10n.tr("history.empty") : L10n.tr("history.no_results"))
                        .font(.callout)
                        .foregroundStyle(palette.muted)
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
        .onAppear {
            if !state.settingsQuery.isEmpty { state.settingsQuery = "" }
        }
        .onDisappear {
            if !state.settingsQuery.isEmpty { state.settingsQuery = "" }
        }
    }

    private var filteredHistory: [HistoryEntry] {
        HistoryFilter.apply(entries: history.entries, query: state.settingsQuery)
    }

    private func confirmClearHistory() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr("history.clear_all")
        alert.informativeText = L10n.tr(
            "history.subtitle",
            L10n.pluralDictations(history.entries.count)
        )
        alert.addButton(withTitle: L10n.tr("history.clear_all"))
        alert.addButton(withTitle: L10n.tr("common.cancel"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            history.clear()
        }
    }

    private func historyRow(_ entry: HistoryEntry) -> some View {
        let isCopied = state.copiedHistoryID == entry.id

        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.text)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.ink)
                    .lineLimit(4)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                if let original = entry.originalText, !original.isEmpty {
                    Text(original)
                        .font(.system(size: 11.5))
                        .foregroundStyle(palette.muted)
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
                    Text(HistoryDateFormatting.relativeString(for: entry.date))
                    Text("·")
                    Text(L10n.tr("history.duration_sec", entry.duration))
                        .monospacedDigit()
                }
                .font(.system(size: 11))
                .foregroundStyle(palette.muted)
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
                        .foregroundStyle(isCopied ? Color.green : palette.muted)
                        .frame(width: 26, height: 26)
                        .background(
                            Circle().fill(palette.surfaceMuted.opacity(palette.isDark ? 0.7 : 0.9))
                        )
                }
                .buttonStyle(.plain)
                .help(L10n.tr("common.copy"))
                .accessibilityLabel(L10n.tr("common.copy"))

                Button {
                    history.delete(entry.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.muted)
                        .frame(width: 26, height: 26)
                        .background(
                            Circle().fill(palette.surfaceMuted.opacity(palette.isDark ? 0.7 : 0.9))
                        )
                }
                .buttonStyle(.plain)
                .help(L10n.tr("common.delete"))
                .accessibilityLabel(L10n.tr("common.delete"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(palette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [palette.borderTop, palette.borderBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .shadow(
            color: palette.isDark ? Color.black.opacity(0.25) : Color.black.opacity(0.04),
            radius: palette.isDark ? 10 : 8,
            x: 0,
            y: palette.isDark ? 3 : 2
        )
    }

}
