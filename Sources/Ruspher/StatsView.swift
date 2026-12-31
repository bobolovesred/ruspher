import AppKit
import SwiftUI

struct DictationStats {
    struct DayBucket: Identifiable {
        let id: Date
        let label: String
        let fullLabel: String
        let isToday: Bool
        let words: Int
        let count: Int
    }

    struct AppBucket: Identifiable {
        let id: String
        let name: String
        let count: Int
        let words: Int
        let share: Double
    }

    let totalCount: Int
    let totalWords: Int
    let todayWords: Int
    let todayCount: Int
    let totalDurationSeconds: Double
    let averageWPM: Int
    let speedMultiplier: Double
    let savedSeconds: Double
    let streakDays: Int
    let averageWordsPerDictation: Int
    let longestDictationWords: Int
    let longestDictationSeconds: Double
    /// Lifetime best single-day word count (used by the records card).
    let bestDayWords: Int
    /// Best single-day word count within `lastSevenDays` (used by the weekly chart).
    let weekPeakWords: Int
    let lastSevenDays: [DayBucket]
    let topApps: [AppBucket]

    static func compute(from entries: [HistoryEntry], now: Date = Date(), calendar: Calendar = .current) -> DictationStats {
        compute(from: HistoryAggregates.seed(from: entries, calendar: calendar), now: now, calendar: calendar)
    }

    static func compute(
        from aggregates: HistoryAggregates,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> DictationStats {
        let todayStart = calendar.startOfDay(for: now)
        let todayKey = HistoryAggregates.dayKey(for: todayStart, calendar: calendar)
        let todayBucket = aggregates.days[todayKey]
        let todayWords = todayBucket?.words ?? 0
        let todayCount = todayBucket?.count ?? 0

        let totalCount = aggregates.totalCount
        let totalWords = aggregates.totalWords
        let totalDuration = aggregates.totalDurationSeconds
        let longestWords = aggregates.longestDictationWords
        let longestDuration = aggregates.longestDictationSeconds

        let averageWPM: Int
        if totalDuration >= 1, totalWords > 0 {
            averageWPM = Int((Double(totalWords) / (totalDuration / 60.0)).rounded())
        } else {
            averageWPM = 0
        }

        // Baseline average typing speed: 40 WPM (1.5s per word).
        let typingBaselineWPM = 40.0
        let typingSeconds = (Double(totalWords) / typingBaselineWPM) * 60.0
        let savedSeconds = max(0, typingSeconds - totalDuration)
        let speedMultiplier = averageWPM > 0 ? Double(averageWPM) / typingBaselineWPM : 0

        let activeDayKeys = Set(aggregates.days.compactMap { key, value in value.count > 0 ? key : nil })
        var streak = 0
        var cursor = activeDayKeys.contains(todayKey)
            ? todayStart
            : (calendar.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart)
        while activeDayKeys.contains(HistoryAggregates.dayKey(for: cursor, calendar: calendar)) {
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }

        let weekdayFormatter = DateFormatter()
        weekdayFormatter.locale = L10n.locale
        weekdayFormatter.dateFormat = "EE"

        let fullDateFormatter = DateFormatter()
        fullDateFormatter.locale = L10n.locale
        fullDateFormatter.dateFormat = "d MMM"

        var lastSevenDays: [DayBucket] = []
        for offset in stride(from: -6, through: 0, by: 1) {
            let day = calendar.date(byAdding: .day, value: offset, to: todayStart) ?? todayStart
            let key = HistoryAggregates.dayKey(for: day, calendar: calendar)
            let bucket = aggregates.days[key]
            let rawLabel = weekdayFormatter.string(from: day)
            let label = rawLabel.prefix(1).uppercased() + rawLabel.dropFirst()
            let fullLabel = offset == 0 ? L10n.tr("common.today") : fullDateFormatter.string(from: day)
            lastSevenDays.append(DayBucket(
                id: day,
                label: label,
                fullLabel: fullLabel,
                isToday: offset == 0,
                words: bucket?.words ?? 0,
                count: bucket?.count ?? 0
            ))
        }

        let otherLabel = L10n.tr("common.other")
        var mergedApps: [String: (count: Int, words: Int)] = [:]
        for (rawKey, stat) in aggregates.apps {
            let name = rawKey.isEmpty ? otherLabel : rawKey
            var existing = mergedApps[name] ?? (0, 0)
            existing.count += stat.count
            existing.words += stat.words
            mergedApps[name] = existing
        }

        let maxAppWords = max(1, mergedApps.values.map(\.words).max() ?? 1)
        let topApps = mergedApps
            .map { name, stat in
                AppBucket(
                    id: name,
                    name: name,
                    count: stat.count,
                    words: stat.words,
                    share: Double(stat.words) / Double(maxAppWords)
                )
            }
            .sorted { lhs, rhs in
                if lhs.words != rhs.words { return lhs.words > rhs.words }
                return lhs.count > rhs.count
            }
            .prefix(5)
            .map { $0 }

        let avgWords = totalCount == 0 ? 0 : Int((Double(totalWords) / Double(totalCount)).rounded())
        let bestDayWords = aggregates.days.values.map(\.words).max() ?? 0
        let weekPeakWords = lastSevenDays.map(\.words).max() ?? 0

        return DictationStats(
            totalCount: totalCount,
            totalWords: totalWords,
            todayWords: todayWords,
            todayCount: todayCount,
            totalDurationSeconds: totalDuration,
            averageWPM: averageWPM,
            speedMultiplier: speedMultiplier,
            savedSeconds: savedSeconds,
            streakDays: streak,
            averageWordsPerDictation: avgWords,
            longestDictationWords: longestWords,
            longestDictationSeconds: longestDuration,
            bestDayWords: bestDayWords,
            weekPeakWords: weekPeakWords,
            lastSevenDays: lastSevenDays,
            topApps: topApps
        )
    }
}

// MARK: - App icon cache

private enum AppIconResolver {
    private static var cache: [String: NSImage] = [:]

    static func icon(for appName: String) -> NSImage? {
        if let cached = cache[appName] { return cached }

        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == appName }),
           let icon = running.icon {
            cache[appName] = icon
            return icon
        }

        let searchDirs = [
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            NSHomeDirectory() + "/Applications"
        ]
        for dir in searchDirs {
            let path = "\(dir)/\(appName).app"
            if FileManager.default.fileExists(atPath: path) {
                let icon = NSWorkspace.shared.icon(forFile: path)
                cache[appName] = icon
                return icon
            }
        }
        return nil
    }
}

// MARK: - Dashboard View

struct StatsDashboardView: View {
    @ObservedObject var state: AppState
    @ObservedObject var history: HistoryStore
    @State private var stats: DictationStats
    @State private var hoveredDayID: Date? = nil
    @Environment(\.colorScheme) private var colorScheme

    private var palette: RSPalette { RSPalette(colorScheme: colorScheme) }
    private var accent: Color { palette.progressFill }

    private static let decimalFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = " "
        return formatter
    }()

    init(state: AppState, history: HistoryStore) {
        _state = ObservedObject(wrappedValue: state)
        _history = ObservedObject(wrappedValue: history)
        _stats = State(initialValue: DictationStats.compute(from: history.aggregates))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            pageHeader

            if stats.totalCount == 0 {
                emptyState
            } else {
                overviewCard
                activityCard
                bottomGrid
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: history.aggregates) { _, aggregates in
            stats = DictationStats.compute(from: aggregates)
        }
        .onChange(of: history.entries) { _, _ in
            stats = DictationStats.compute(from: history.aggregates)
        }
        .onChange(of: state.settings.appLanguage) { _, _ in
            stats = DictationStats.compute(from: history.aggregates)
        }
    }

    // MARK: - Header

    private var pageHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("stats.title"))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(palette.ink)
                Text(L10n.tr("stats.subtitle"))
                    .font(.system(size: 13))
                    .foregroundStyle(palette.muted)
            }

            Spacer(minLength: 12)

            if stats.streakDays > 0 {
                HStack(spacing: 5) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(pluralDays(stats.streakDays))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.lavenderInk)
                        .monospacedDigit()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule(style: .continuous).fill(palette.lavenderBg))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(palette.lavenderInk.opacity(0.16), lineWidth: 1)
                )
            }
        }
    }

    // MARK: - Overview Card

    private var overviewCard: some View {
        RSCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.tr("stats.hero.badge"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.7)
                            .foregroundStyle(palette.muted)

                        Text(formatDuration(stats.savedSeconds))
                            .font(.system(size: 30, weight: .semibold))
                            .tracking(-0.4)
                            .foregroundStyle(palette.ink)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }

                    Spacer(minLength: 12)

                    if stats.speedMultiplier >= 1.05 {
                        Text(L10n.tr("stats.hero.faster", stats.speedMultiplier))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.lavenderInk)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule(style: .continuous).fill(palette.lavenderBg))
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(palette.lavenderInk.opacity(0.16), lineWidth: 1)
                            )
                            .fixedSize()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 16)

                Rectangle()
                    .fill(palette.border)
                    .frame(height: 1)

                HStack(spacing: 0) {
                    metricCell(
                        label: L10n.tr("stats.kpi.today"),
                        value: stats.todayWords > 0 ? "+\(formatNumber(stats.todayWords))" : "0",
                        unit: L10n.tr("stats.kpi.words_unit"),
                        detail: stats.todayCount > 0
                            ? L10n.pluralDictations(stats.todayCount)
                            : L10n.tr("stats.kpi.quiet")
                    )

                    verticalDivider

                    metricCell(
                        label: L10n.tr("stats.hero.total_words"),
                        value: formatNumber(stats.totalWords),
                        unit: nil,
                        detail: L10n.pluralDictations(stats.totalCount)
                    )
                }

                Rectangle()
                    .fill(palette.borderSubtle)
                    .frame(height: 1)

                HStack(spacing: 0) {
                    metricCell(
                        label: L10n.tr("stats.kpi.speed"),
                        value: "\(stats.averageWPM)",
                        unit: L10n.tr("stats.kpi.wpm_unit"),
                        detail: L10n.tr("stats.kpi.typing_baseline")
                    )

                    verticalDivider

                    metricCell(
                        label: L10n.tr("stats.kpi.avg_phrase"),
                        value: "\(stats.averageWordsPerDictation)",
                        unit: L10n.tr("stats.kpi.words_unit"),
                        detail: L10n.tr("stats.kpi.record", stats.longestDictationWords)
                    )
                }
            }
        }
    }

    private func metricCell(
        label: String,
        value: String,
        unit: String?,
        detail: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.muted)
                .lineLimit(1)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 19, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(palette.ink)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let unit {
                    Text(unit)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                }
            }

            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(palette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var verticalDivider: some View {
        Rectangle()
            .fill(palette.borderSubtle)
            .frame(width: 1, height: 44)
    }

    // MARK: - 7-Day Activity Chart

    private var activityCard: some View {
        let weekMax = max(1, stats.lastSevenDays.map(\.words).max() ?? 1)
        let weekTotal = stats.lastSevenDays.reduce(0) { $0 + $1.words }
        let hoveredDay = stats.lastSevenDays.first { $0.id == hoveredDayID }

        return SettingsSectionGroup(title: L10n.tr("stats.week.title")) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let hoveredDay {
                        Text(L10n.tr(
                            "stats.week.hovered",
                            hoveredDay.fullLabel,
                            formatNumber(hoveredDay.words),
                            L10n.pluralDictations(hoveredDay.count)
                        ))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.ink)
                        .monospacedDigit()
                    } else {
                        Text(L10n.tr("stats.week.total", formatNumber(weekTotal)))
                            .font(.system(size: 12))
                            .foregroundStyle(palette.muted)
                            .monospacedDigit()
                    }

                    Spacer(minLength: 8)

                    if stats.weekPeakWords > 0 {
                        Text(L10n.tr("stats.week.peak", formatNumber(stats.weekPeakWords)))
                            .font(.system(size: 11))
                            .foregroundStyle(palette.muted)
                            .monospacedDigit()
                    }
                }
                .frame(height: 16)
                .padding(.horizontal, 6)

                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(stats.lastSevenDays) { day in
                        let isHovered = hoveredDayID == day.id
                        let barHeightRatio = day.words > 0
                            ? max(0.06, Double(day.words) / Double(weekMax))
                            : 0.0

                        VStack(spacing: 7) {
                            Text(day.words > 0 && (isHovered || day.isToday) ? compactNumber(day.words) : "")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(accent)
                                .monospacedDigit()
                                .frame(height: 12)

                            GeometryReader { geo in
                                VStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    if day.words > 0 {
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(barColor(for: day, isHovered: isHovered))
                                            .frame(
                                                maxWidth: 28,
                                                minHeight: 4,
                                                maxHeight: max(4, geo.size.height * barHeightRatio)
                                            )
                                            .frame(maxWidth: .infinity)
                                    } else {
                                        Capsule()
                                            .fill(palette.borderStrong.opacity(0.55))
                                            .frame(width: 16, height: 3)
                                            .frame(maxWidth: .infinity)
                                    }
                                }
                            }
                            .frame(height: 110)

                            Text(day.label)
                                .font(.system(size: 11, weight: day.isToday || isHovered ? .semibold : .regular))
                                .foregroundStyle(day.isToday || isHovered ? palette.ink : palette.muted)
                                .frame(height: 16)
                        }
                        .padding(.top, 8)
                        .padding(.bottom, 6)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isHovered ? palette.surfaceMuted.opacity(palette.isDark ? 0.55 : 0.85) : Color.clear)
                        )
                        .contentShape(Rectangle())
                        .onHover { hovering in
                            withAnimation(.easeOut(duration: 0.14)) {
                                if hovering {
                                    hoveredDayID = day.id
                                } else if hoveredDayID == day.id {
                                    hoveredDayID = nil
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 10)
        }
    }

    private func barColor(for day: DictationStats.DayBucket, isHovered: Bool) -> Color {
        if isHovered || day.isToday {
            return accent
        }
        return palette.isDark ? Color.white.opacity(0.16) : Color(hex: 0xD8DAE3)
    }

    // MARK: - Bottom Grid (Equal-Height Cards)

    private var bottomGrid: some View {
        HStack(alignment: .top, spacing: 14) {
            if !stats.topApps.isEmpty {
                topAppsCard
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            recordsCard
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var topAppsCard: some View {
        let totalWords = max(1, stats.totalWords)

        return SettingsSectionGroup(title: L10n.tr("stats.apps.title"), fillHeight: true) {
            VStack(spacing: 2) {
                ForEach(Array(stats.topApps.enumerated()), id: \.element.id) { index, app in
                    let pct = Int((Double(app.words) / Double(totalWords) * 100.0).rounded())

                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 9) {
                            if let icon = AppIconResolver.icon(for: app.name) {
                                Image(nsImage: icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 18, height: 18)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            } else {
                                Image(systemName: "app")
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.muted)
                                    .frame(width: 18, height: 18)
                            }

                            Text(app.name)
                                .font(.system(size: 12.5, weight: index == 0 ? .semibold : .regular))
                                .foregroundStyle(palette.ink)
                                .lineLimit(1)

                            Spacer(minLength: 6)

                            Text("\(pct)%")
                                .font(.system(size: 11))
                                .foregroundStyle(palette.muted)
                                .monospacedDigit()
                                .frame(minWidth: 34, alignment: .trailing)

                            Text(L10n.tr("stats.apps.words_short", formatNumber(app.words)))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(palette.ink.opacity(0.86))
                                .monospacedDigit()
                                .frame(minWidth: 54, alignment: .trailing)
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(palette.surfaceMuted.opacity(palette.isDark ? 0.75 : 1))
                                Capsule()
                                    .fill(index == 0 ? accent : accent.opacity(0.42))
                                    .frame(width: max(4, geo.size.width * app.share))
                            }
                        }
                        .frame(height: 4)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
            .padding(.vertical, 4)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var recordsCard: some View {
        SettingsSectionGroup(title: L10n.tr("stats.records.title"), fillHeight: true) {
            VStack(spacing: 0) {
                recordRow(
                    icon: "text.alignleft",
                    title: L10n.tr("stats.records.longest"),
                    value: L10n.tr(
                        "stats.records.longest_value",
                        stats.longestDictationWords,
                        formatDuration(stats.longestDictationSeconds)
                    )
                )
                subtleDivider
                recordRow(
                    icon: "calendar",
                    title: L10n.tr("stats.records.best_day"),
                    value: L10n.tr("stats.records.best_day_value", formatNumber(stats.bestDayWords))
                )
                subtleDivider
                recordRow(
                    icon: "clock",
                    title: L10n.tr("stats.records.total_time"),
                    value: formatDuration(stats.totalDurationSeconds)
                )
                subtleDivider
                recordRow(
                    icon: "waveform",
                    title: L10n.tr("stats.hero.dictations"),
                    value: formatNumber(stats.totalCount)
                )
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var subtleDivider: some View {
        Rectangle()
            .fill(palette.borderSubtle)
            .frame(height: 1)
            .padding(.leading, 50)
    }

    private func recordRow(icon: String, title: String, value: String) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(palette.surfaceMuted.opacity(palette.isDark ? 0.7 : 1))
                    .frame(width: 26, height: 26)
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.muted)
            }
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(palette.muted)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(palette.ink)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    // MARK: - Empty State

    private var emptyState: some View {
        SettingsSectionGroup {
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(palette.lavenderBg)
                        .frame(width: 46, height: 46)
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(accent)
                }
                .padding(.bottom, 2)
                Text(L10n.tr("stats.empty.title"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.ink)
                Text(L10n.tr("stats.empty.subtitle"))
                    .font(.system(size: 12.5))
                    .foregroundStyle(palette.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 46)
            .padding(.horizontal, 20)
        }
    }

    // MARK: - Formatting

    private func formatNumber(_ value: Int) -> String {
        Self.decimalFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private func compactNumber(_ value: Int) -> String {
        if value >= 1000 {
            return String(format: "%.1fk", Double(value) / 1000.0)
        }
        return "\(value)"
    }

    private func formatDuration(_ seconds: Double) -> String {
        L10n.formatDuration(seconds)
    }

    private func pluralDays(_ count: Int) -> String {
        L10n.pluralDays(count)
    }
}
