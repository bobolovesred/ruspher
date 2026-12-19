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
    let bestDayWords: Int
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

    // Restrained single accent aligned with Ruspher's default orb palette.
    private let accent = Color(red: 0.49, green: 0.40, blue: 0.96)

    private static let decimalFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = " "
        return formatter
    }()

    private var stats: DictationStats {
        DictationStats.compute(from: history.aggregates)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            pageHeader

            if stats.totalCount == 0 {
                emptyState
            } else {
                overviewCard
                activityCard
                bottomGrid
            }
        }
    }

    // MARK: - Header

    private var pageHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("stats.title"))
                    .font(.system(size: 22, weight: .bold))
                Text(L10n.tr("stats.subtitle"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            if stats.streakDays > 0 {
                HStack(spacing: 5) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(pluralDays(stats.streakDays))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(accent.opacity(0.10))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(accent.opacity(0.22), lineWidth: 0.5)
                )
            }
        }
    }

    // MARK: - Overview Card (Primary Metric + 4 Even Columns)

    private var overviewCard: some View {
        SettingsSectionGroup {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.tr("stats.hero.badge"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(.secondary)

                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(formatDuration(stats.savedSeconds))
                                .font(.system(size: 34, weight: .semibold))
                                .tracking(-0.6)
                                .monospacedDigit()

                            if stats.speedMultiplier >= 1.05 {
                                Text(L10n.tr("stats.hero.faster", stats.speedMultiplier))
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(accent.opacity(0.10))
                                    )
                            }
                        }
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 16)

                Divider().opacity(0.7)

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

                    verticalDivider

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
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 18, weight: .semibold))
                    .tracking(-0.3)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let unit {
                    Text(unit)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var verticalDivider: some View {
        Divider()
            .frame(height: 46)
            .opacity(0.6)
    }

    // MARK: - 7-Day Activity Chart

    private var activityCard: some View {
        let weekMax = max(1, stats.lastSevenDays.map(\.words).max() ?? 1)
        let weekTotal = stats.lastSevenDays.reduce(0) { $0 + $1.words }
        let weekAvg = weekTotal / 7
        let hoveredDay = stats.lastSevenDays.first { $0.id == state.hoveredStatsDayID }

        return SettingsSectionGroup(title: L10n.tr("stats.week.title")) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let hoveredDay {
                        Text(L10n.tr(
                            "stats.week.hovered",
                            hoveredDay.fullLabel,
                            formatNumber(hoveredDay.words),
                            L10n.pluralDictations(hoveredDay.count)
                        ))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                    } else {
                        Text(L10n.tr("stats.week.total", formatNumber(weekTotal)))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    Spacer(minLength: 8)

                    if stats.bestDayWords > 0 {
                        Text(L10n.tr("stats.week.peak", formatNumber(stats.bestDayWords)))
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                    }
                }
                .frame(height: 16)

                HStack(alignment: .bottom, spacing: 10) {
                    // Chart canvas
                    ZStack(alignment: .bottom) {
                        // Subtle horizontal gridlines aligned with bar area
                        VStack(spacing: 0) {
                            Rectangle()
                                .fill(Color.primary.opacity(0.06))
                                .frame(height: 0.5)
                            Spacer()
                            Rectangle()
                                .fill(Color.primary.opacity(0.06))
                                .frame(height: 0.5)
                            Spacer()
                            Rectangle()
                                .fill(Color.primary.opacity(0.14))
                                .frame(height: 0.75)
                        }
                        .padding(.top, 18)
                        .padding(.bottom, 22)

                        // Average reference line when meaningful
                        if weekAvg > 0 && weekMax > weekAvg {
                            let avgRatio = CGFloat(weekAvg) / CGFloat(weekMax)
                            GeometryReader { geo in
                                let topInset: CGFloat = 18
                                let bottomInset: CGFloat = 22
                                let usableHeight = max(0, geo.size.height - topInset - bottomInset)
                                let y = topInset + usableHeight * (1 - avgRatio)
                                Path { path in
                                    path.move(to: CGPoint(x: 0, y: y))
                                    path.addLine(to: CGPoint(x: geo.size.width, y: y))
                                }
                                .stroke(
                                    accent.opacity(0.32),
                                    style: StrokeStyle(lineWidth: 0.8, dash: [3, 4])
                                )
                            }
                            .allowsHitTesting(false)
                        }

                        HStack(alignment: .bottom, spacing: 8) {
                            ForEach(stats.lastSevenDays) { day in
                                let isHovered = state.hoveredStatsDayID == day.id
                                let barHeightRatio = day.words > 0
                                    ? max(0.06, Double(day.words) / Double(weekMax))
                                    : 0.0

                                VStack(spacing: 6) {
                                    Text(day.words > 0 ? compactNumber(day.words) : "")
                                        .font(.system(size: 10.5, weight: isHovered || day.isToday ? .semibold : .regular))
                                        .foregroundStyle(isHovered || day.isToday ? accent : .secondary)
                                        .monospacedDigit()
                                        .frame(height: 12)

                                    GeometryReader { geo in
                                        VStack {
                                            Spacer(minLength: 0)
                                            if day.words > 0 {
                                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                    .fill(barColor(for: day, isHovered: isHovered))
                                                    .frame(
                                                        maxWidth: 34,
                                                        minHeight: 4,
                                                        maxHeight: max(4, geo.size.height * barHeightRatio)
                                                    )
                                                    .frame(maxWidth: .infinity)
                                            } else {
                                                Capsule()
                                                    .fill(Color.primary.opacity(0.10))
                                                    .frame(width: 14, height: 2)
                                                    .frame(maxWidth: .infinity)
                                            }
                                        }
                                    }
                                    .frame(height: 112)

                                    Text(day.label)
                                        .font(.system(size: 11, weight: day.isToday || isHovered ? .semibold : .regular))
                                        .foregroundStyle(day.isToday || isHovered ? .primary : .secondary)
                                        .frame(height: 16)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isHovered ? Color.primary.opacity(0.04) : .clear)
                                )
                                .contentShape(Rectangle())
                                .onHover { hovering in
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        state.hoveredStatsDayID = hovering
                                            ? day.id
                                            : (state.hoveredStatsDayID == day.id ? nil : state.hoveredStatsDayID)
                                    }
                                }
                            }
                        }
                    }

                    // Minimal Y-axis ticks on the right
                    VStack(alignment: .leading) {
                        Text(compactNumber(weekMax))
                        Spacer()
                        Text(compactNumber(max(1, weekMax / 2)))
                        Spacer()
                        Text("0")
                    }
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .frame(width: 28, alignment: .leading)
                    .padding(.top, 14)
                    .padding(.bottom, 22)
                }
                .frame(height: 160)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    private func barColor(for day: DictationStats.DayBucket, isHovered: Bool) -> Color {
        if isHovered {
            return accent
        }
        if day.isToday {
            return accent.opacity(0.92)
        }
        return Color.primary.opacity(0.18)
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
            VStack(spacing: 0) {
                ForEach(Array(stats.topApps.enumerated()), id: \.element.id) { index, app in
                    let pct = Int((Double(app.words) / Double(totalWords) * 100.0).rounded())

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            if let icon = AppIconResolver.icon(for: app.name) {
                                Image(nsImage: icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 16, height: 16)
                                    .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                            } else {
                                Image(systemName: "app")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16, height: 16)
                            }

                            Text(app.name)
                                .font(.system(size: 12.5, weight: index == 0 ? .medium : .regular))
                                .lineLimit(1)

                            Spacer(minLength: 6)

                            Text("\(pct)%")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                                .monospacedDigit()

                            Text(L10n.tr("stats.apps.words_short", formatNumber(app.words)))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .frame(minWidth: 50, alignment: .trailing)
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.06))
                                Capsule()
                                    .fill(index == 0 ? accent : Color.primary.opacity(0.24))
                                    .frame(width: max(4, geo.size.width * app.share))
                            }
                        }
                        .frame(height: 3)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    if index < stats.topApps.count - 1 {
                        Divider().padding(.leading, 38).opacity(0.6)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var recordsCard: some View {
        SettingsSectionGroup(title: L10n.tr("stats.records.title"), fillHeight: true) {
            VStack(spacing: 0) {
                recordRow(
                    title: L10n.tr("stats.records.longest"),
                    value: L10n.tr(
                        "stats.records.longest_value",
                        stats.longestDictationWords,
                        formatDuration(stats.longestDictationSeconds)
                    )
                )
                Divider().padding(.leading, 14).opacity(0.6)
                recordRow(
                    title: L10n.tr("stats.records.best_day"),
                    value: L10n.tr("stats.records.best_day_value", formatNumber(stats.bestDayWords))
                )
                Divider().padding(.leading, 14).opacity(0.6)
                recordRow(
                    title: L10n.tr("stats.records.total_time"),
                    value: formatDuration(stats.totalDurationSeconds)
                )
                Divider().padding(.leading, 14).opacity(0.6)
                recordRow(
                    title: L10n.tr("stats.hero.dictations"),
                    value: formatNumber(stats.totalCount)
                )
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func recordRow(title: String, value: String) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    // MARK: - Empty State

    private var emptyState: some View {
        SettingsSectionGroup {
            VStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(.tertiary)
                    .padding(.bottom, 2)
                Text(L10n.tr("stats.empty.title"))
                    .font(.system(size: 13.5, weight: .semibold))
                Text(L10n.tr("stats.empty.subtitle"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 52)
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
