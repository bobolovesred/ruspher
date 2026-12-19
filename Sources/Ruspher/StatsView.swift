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

    static func compute(from entries: [HistoryEntry], now: Date = Date()) -> DictationStats {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: now)

        var totalWords = 0
        var todayWords = 0
        var todayCount = 0
        var totalDuration = 0.0
        var longestWords = 0
        var longestDuration = 0.0

        var wordsByDay: [Date: Int] = [:]
        var countByDay: [Date: Int] = [:]
        var activeDays: Set<Date> = []
        var appStats: [String: (count: Int, words: Int)] = [:]

        for entry in entries {
            let words = wordCount(entry.text)
            let dur = max(0.5, entry.duration)
            totalWords += words
            totalDuration += dur

            if words > longestWords {
                longestWords = words
                longestDuration = dur
            }

            let day = calendar.startOfDay(for: entry.date)
            activeDays.insert(day)
            wordsByDay[day, default: 0] += words
            countByDay[day, default: 0] += 1

            if day == todayStart {
                todayWords += words
                todayCount += 1
            }

            let app = entry.appName.trimmingCharacters(in: .whitespacesAndNewlines)
            let appKey = app.isEmpty || app == "—" ? "Другое" : app
            var stat = appStats[appKey] ?? (0, 0)
            stat.count += 1
            stat.words += words
            appStats[appKey] = stat
        }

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

        var streak = 0
        var cursor = activeDays.contains(todayStart)
            ? todayStart
            : (calendar.date(byAdding: .day, value: -1, to: todayStart) ?? todayStart)
        while activeDays.contains(cursor) {
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }

        let weekdayFormatter = DateFormatter()
        weekdayFormatter.locale = Locale(identifier: "ru_RU")
        weekdayFormatter.dateFormat = "EE"

        let fullDateFormatter = DateFormatter()
        fullDateFormatter.locale = Locale(identifier: "ru_RU")
        fullDateFormatter.dateFormat = "d MMM"

        var lastSevenDays: [DayBucket] = []
        for offset in stride(from: -6, through: 0, by: 1) {
            let day = calendar.date(byAdding: .day, value: offset, to: todayStart) ?? todayStart
            let rawLabel = weekdayFormatter.string(from: day)
            let label = rawLabel.prefix(1).uppercased() + rawLabel.dropFirst()
            let fullLabel = offset == 0 ? "Сегодня" : fullDateFormatter.string(from: day)
            lastSevenDays.append(DayBucket(
                id: day,
                label: label,
                fullLabel: fullLabel,
                isToday: offset == 0,
                words: wordsByDay[day] ?? 0,
                count: countByDay[day] ?? 0
            ))
        }

        let maxAppWords = max(1, appStats.values.map(\.words).max() ?? 1)
        let topApps = appStats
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

        let avgWords = entries.isEmpty ? 0 : Int((Double(totalWords) / Double(entries.count)).rounded())
        let bestDayWords = wordsByDay.values.max() ?? 0

        return DictationStats(
            totalCount: entries.count,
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

    private static func wordCount(_ text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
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

    private let violet = Color(red: 0.59, green: 0.46, blue: 1.0)
    private let cyan = Color(red: 0.32, green: 0.72, blue: 1.0)
    private let emerald = Color(red: 0.16, green: 0.80, blue: 0.60)
    private let amber = Color(red: 1.0, green: 0.63, blue: 0.28)
    private let coral = Color(red: 1.0, green: 0.44, blue: 0.56)

    private var stats: DictationStats {
        DictationStats.compute(from: history.entries)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Статистика")
                    .font(.system(size: 20, weight: .semibold))
                Text("Твой ритм, скорость и сэкономленное время")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            if stats.totalCount == 0 {
                emptyState
            } else {
                heroBanner
                kpiRow
                weeklyChartCard
                bottomGrid
            }
        }
    }

    // MARK: - Hero Banner

    private var heroBanner: some View {
        ZStack(alignment: .topTrailing) {
            // Ambient Ruspher orb-inspired gradient mesh
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.10, green: 0.09, blue: 0.16),
                        Color(red: 0.07, green: 0.08, blue: 0.13)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                RadialGradient(
                    colors: [violet.opacity(0.42), .clear],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: 240
                )

                RadialGradient(
                    colors: [cyan.opacity(0.30), .clear],
                    center: .bottomTrailing,
                    startRadius: 10,
                    endRadius: 220
                )
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(cyan)
                        Text("СЭКОНОМЛЕНО ГОЛОСОМ")
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.8)
                            .foregroundStyle(.white.opacity(0.65))
                    }

                    Spacer()

                    HStack(spacing: 5) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(amber)
                        Text(pluralDays(stats.streakDays))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(.white.opacity(0.10))
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(.white.opacity(0.16), lineWidth: 0.6)
                            )
                    )
                }

                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(formatDuration(stats.savedSeconds))
                        .font(.system(size: 36, weight: .bold, design: .rounded))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [.white, Color(red: 0.84, green: 0.91, blue: 1.0)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .monospacedDigit()

                    if stats.speedMultiplier >= 1.05 {
                        Text(String(format: "в %.1f× быстрее печати", stats.speedMultiplier))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(emerald)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(emerald.opacity(0.16))
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(emerald.opacity(0.32), lineWidth: 0.6)
                                    )
                            )
                    }
                }

                HStack(spacing: 18) {
                    heroSubStat(
                        label: "Слов всего",
                        value: formatNumber(stats.totalWords)
                    )
                    Rectangle()
                        .fill(.white.opacity(0.12))
                        .frame(width: 1, height: 22)
                    heroSubStat(
                        label: "Наговорено",
                        value: formatDuration(stats.totalDurationSeconds)
                    )
                    Rectangle()
                        .fill(.white.opacity(0.12))
                        .frame(width: 1, height: 22)
                    heroSubStat(
                        label: "Диктовок",
                        value: formatNumber(stats.totalCount)
                    )
                }
            }
            .padding(20)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.28), violet.opacity(0.24), cyan.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: violet.opacity(0.14), radius: 16, x: 0, y: 8)
        .shadow(color: .black.opacity(0.14), radius: 6, x: 0, y: 2)
    }

    private func heroSubStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.95))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.55))
        }
    }

    // MARK: - 3 KPI Tiles

    private var kpiRow: some View {
        HStack(spacing: 12) {
            glassTile(
                icon: "sun.max.fill",
                tint: violet,
                title: "Сегодня",
                value: stats.todayWords > 0 ? "+\(formatNumber(stats.todayWords))" : "0",
                unit: "слов",
                footer: stats.todayCount > 0 ? "\(stats.todayCount) диктовок" : "Пока тихо"
            )

            glassTile(
                icon: "bolt.fill",
                tint: amber,
                title: "Скорость",
                value: "\(stats.averageWPM)",
                unit: "сл/мин",
                footer: "Печать ~40 сл/мин"
            )

            glassTile(
                icon: "waveform.path.ecg",
                tint: cyan,
                title: "Средняя фраза",
                value: "\(stats.averageWordsPerDictation)",
                unit: "слов",
                footer: "Рекорд: \(stats.longestDictationWords) сл"
            )
        }
    }

    private func glassTile(
        icon: String,
        tint: Color,
        title: String,
        value: String,
        unit: String,
        footer: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(tint.opacity(0.15))
                    )
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(unit)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            Text(footer)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.regularMaterial)
                RadialGradient(
                    colors: [tint.opacity(0.10), .clear],
                    center: .topLeading,
                    startRadius: 2,
                    endRadius: 110
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.22), Color.primary.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
        )
        .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 3)
    }

    // MARK: - Weekly Chart

    private var weeklyChartCard: some View {
        let maxWords = max(1, stats.lastSevenDays.map(\.words).max() ?? 1)
        let weekTotal = stats.lastSevenDays.reduce(0) { $0 + $1.words }
        let hoveredDay = stats.lastSevenDays.first { $0.id == state.hoveredStatsDayID }

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Активность за 7 дней")
                        .font(.system(size: 13.5, weight: .semibold))
                    if let hoveredDay {
                        Text("\(hoveredDay.fullLabel): \(formatNumber(hoveredDay.words)) слов · \(hoveredDay.count) диктовок")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(violet)
                    } else {
                        Text("За неделю: \(formatNumber(weekTotal)) слов")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if stats.bestDayWords > 0 {
                    Text("Пик: \(formatNumber(stats.bestDayWords)) сл")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.05)))
                }
            }

            ZStack(alignment: .bottom) {
                // Subtle horizontal guide lines
                VStack {
                    dashedGuide
                    Spacer()
                    dashedGuide
                    Spacer()
                    dashedGuide
                }
                .padding(.top, 18)
                .padding(.bottom, 22)

                HStack(alignment: .bottom, spacing: 12) {
                    ForEach(stats.lastSevenDays) { day in
                        let isHovered = state.hoveredStatsDayID == day.id
                        let ratio = day.words > 0 ? max(0.10, Double(day.words) / Double(maxWords)) : 0.04

                        VStack(spacing: 6) {
                            Text(day.words > 0 ? compactNumber(day.words) : "")
                                .font(.system(size: 10.5, weight: isHovered || day.isToday ? .semibold : .medium))
                                .foregroundStyle(isHovered || day.isToday ? violet : .secondary)
                                .monospacedDigit()
                                .frame(height: 14)

                            GeometryReader { geo in
                                VStack {
                                    Spacer(minLength: 0)
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(barFill(for: day, isHovered: isHovered))
                                        .frame(height: max(5, geo.size.height * ratio))
                                        .shadow(
                                            color: (day.isToday || isHovered) && day.words > 0
                                                ? violet.opacity(0.35)
                                                : .clear,
                                            radius: 8,
                                            x: 0,
                                            y: 3
                                        )
                                }
                            }
                            .frame(height: 100)

                            Text(day.label)
                                .font(.system(size: 11, weight: day.isToday || isHovered ? .semibold : .regular))
                                .foregroundStyle(day.isToday || isHovered ? .primary : .secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .scaleEffect(isHovered ? 1.03 : 1.0)
                        .animation(.spring(response: 0.25, dampingFraction: 0.78), value: isHovered)
                        .onHover { hovering in
                            state.hoveredStatsDayID = hovering ? day.id : (state.hoveredStatsDayID == day.id ? nil : state.hoveredStatsDayID)
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.22), Color.primary.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
        )
        .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 3)
    }

    private var dashedGuide: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.05))
            .frame(height: 0.5)
    }

    private func barFill(for day: DictationStats.DayBucket, isHovered: Bool) -> AnyShapeStyle {
        if day.words == 0 {
            return AnyShapeStyle(Color.primary.opacity(0.07))
        }
        if day.isToday || isHovered {
            return AnyShapeStyle(LinearGradient(
                colors: [violet, cyan],
                startPoint: .top,
                endPoint: .bottom
            ))
        }
        return AnyShapeStyle(LinearGradient(
            colors: [violet.opacity(0.68), cyan.opacity(0.45)],
            startPoint: .top,
            endPoint: .bottom
        ))
    }

    // MARK: - Bottom Grid (Top Apps + Records)

    private var bottomGrid: some View {
        HStack(alignment: .top, spacing: 12) {
            if !stats.topApps.isEmpty {
                topAppsCard
            }
            recordsCard
        }
    }

    private var topAppsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Где диктуешь чаще всего")
                .font(.system(size: 13.5, weight: .semibold))

            VStack(spacing: 11) {
                ForEach(stats.topApps) { app in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 8) {
                            if let icon = AppIconResolver.icon(for: app.name) {
                                Image(nsImage: icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 18, height: 18)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            } else {
                                Image(systemName: "app.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(violet.opacity(0.8))
                                    .frame(width: 18, height: 18)
                            }

                            Text(app.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1)

                            Spacer(minLength: 6)

                            Text("\(formatNumber(app.words)) сл")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.07))
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [violet, cyan],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: max(8, geo.size.width * app.share))
                            }
                        }
                        .frame(height: 5)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.22), Color.primary.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
        )
        .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 3)
    }

    private var recordsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Рекорды и факты")
                .font(.system(size: 13.5, weight: .semibold))

            VStack(spacing: 10) {
                recordRow(
                    icon: "trophy.fill",
                    tint: amber,
                    title: "Самая длинная фраза",
                    value: "\(stats.longestDictationWords) сл · \(formatDuration(stats.longestDictationSeconds))"
                )
                Divider().opacity(0.5)
                recordRow(
                    icon: "star.fill",
                    tint: coral,
                    title: "Рекорд за день",
                    value: "\(formatNumber(stats.bestDayWords)) слов"
                )
                Divider().opacity(0.5)
                recordRow(
                    icon: "mic.fill",
                    tint: emerald,
                    title: "Всего времени речи",
                    value: formatDuration(stats.totalDurationSeconds)
                )
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.22), Color.primary.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
        )
        .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 3)
    }

    private func recordRow(icon: String, tint: Color, title: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tint.opacity(0.14))
                )

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 30))
                .foregroundStyle(
                    LinearGradient(colors: [violet, cyan], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
            Text("Пока нет данных")
                .font(.system(size: 14, weight: .semibold))
            Text("Продиктуй пару фраз — здесь появятся твоя скорость, сэкономленное время и графики.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 52)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.regularMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
        )
    }

    // MARK: - Formatting

    private func formatNumber(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = " "
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    private func compactNumber(_ value: Int) -> String {
        if value >= 1000 {
            return String(format: "%.1fk", Double(value) / 1000.0)
        }
        return "\(value)"
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        if total < 60 {
            return "\(total) сек"
        }
        let minutes = total / 60
        let secs = total % 60
        if minutes < 60 {
            return secs > 0 ? "\(minutes) мин \(secs) с" : "\(minutes) мин"
        }
        let hours = minutes / 60
        let remMin = minutes % 60
        return remMin > 0 ? "\(hours) ч \(remMin) м" : "\(hours) ч"
    }

    private func pluralDays(_ count: Int) -> String {
        let mod100 = count % 100
        let mod10 = count % 10
        let word: String
        if mod100 >= 11 && mod100 <= 14 {
            word = "дней"
        } else if mod10 == 1 {
            word = "день"
        } else if mod10 >= 2 && mod10 <= 4 {
            word = "дня"
        } else {
            word = "дней"
        }
        return "\(count) \(word)"
    }
}
