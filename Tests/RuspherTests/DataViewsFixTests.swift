import Foundation
import XCTest
@testable import Ruspher

final class DataViewsFixTests: XCTestCase {
    // MARK: - Stats weekly peak

    func testWeeklyPeakUsesOnlyLastSevenDaysWhileLifetimeBestDayStaysLifetime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 12))!
        let today = calendar.startOfDay(for: now)

        var aggregates = HistoryAggregates()
        aggregates.totalCount = 4
        aggregates.totalWords = 900 + 40 + 120 + 10

        func addDay(offset: Int, words: Int, count: Int = 1) {
            let day = calendar.date(byAdding: .day, value: offset, to: today)!
            aggregates.days[HistoryAggregates.dayKey(for: day, calendar: calendar)] =
                HistoryAggregates.DayAggregate(count: count, words: words, duration: 1.0)
        }

        // Lifetime peak sits outside the 7-day window.
        addDay(offset: -30, words: 900)
        addDay(offset: 0, words: 40)
        addDay(offset: -1, words: 120)
        addDay(offset: -6, words: 10)

        let stats = DictationStats.compute(from: aggregates, now: now, calendar: calendar)

        XCTAssertEqual(stats.lastSevenDays.count, 7)
        XCTAssertEqual(stats.lastSevenDays.reduce(0) { $0 + $1.words }, 170)
        XCTAssertEqual(stats.weekPeakWords, 120)
        XCTAssertEqual(stats.weekPeakWords, stats.lastSevenDays.map(\.words).max())
        // Lifetime record card still reflects the true all-time best day.
        XCTAssertEqual(stats.bestDayWords, 900)
    }

    // MARK: - History filtering

    func testHistoryFilterMatchesTrimmedQueryAcrossAllFields() {
        let now = Date()
        let entries = [
            HistoryEntry(
                date: now,
                text: "Hello world",
                appName: "Slack",
                duration: 1.0,
                originalText: "Привет мир",
                translationPair: "RU → EN"
            ),
            HistoryEntry(
                date: now,
                text: "Check pull request",
                appName: "Xcode",
                duration: 2.0
            )
        ]

        // Blank / whitespace-only query returns everything.
        XCTAssertEqual(HistoryFilter.apply(entries: entries, query: "").count, 2)
        XCTAssertEqual(HistoryFilter.apply(entries: entries, query: "   \n").count, 2)

        // Trimmed, case-insensitive matches in text, originalText, appName and translationPair.
        XCTAssertEqual(HistoryFilter.apply(entries: entries, query: "  hello ").map(\.text), ["Hello world"])
        XCTAssertEqual(HistoryFilter.apply(entries: entries, query: "привет").map(\.text), ["Hello world"])
        XCTAssertEqual(HistoryFilter.apply(entries: entries, query: "XCODE").map(\.text), ["Check pull request"])
        XCTAssertEqual(HistoryFilter.apply(entries: entries, query: "ru → en").map(\.text), ["Hello world"])
        XCTAssertEqual(HistoryFilter.apply(entries: entries, query: "  pull ").map(\.text), ["Check pull request"])
        XCTAssertTrue(HistoryFilter.apply(entries: entries, query: "missing").isEmpty)
    }

    // MARK: - History date localization

    func testRelativeDateStringUsesRequestedLocale() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let earlier = now.addingTimeInterval(-2 * 3600)

        let english = HistoryDateFormatting.relativeString(
            for: earlier,
            relativeTo: now,
            locale: Locale(identifier: "en_US")
        )
        let russian = HistoryDateFormatting.relativeString(
            for: earlier,
            relativeTo: now,
            locale: Locale(identifier: "ru_RU")
        )

        XCTAssertFalse(english.isEmpty)
        XCTAssertFalse(russian.isEmpty)
        XCTAssertNotEqual(english, russian)
        XCTAssertTrue(english.lowercased().contains("ago") || english.lowercased().contains("hr"))
        XCTAssertTrue(russian.contains("назад") || russian.contains("ч"))
    }

    // MARK: - Dictionary export filtering

    func testDictionaryExportableRulesIgnoreBlankSourcePhrases() {
        let rules = [
            Replacement(from: "", to: "nothing"),
            Replacement(from: "   ", to: "spaces"),
            Replacement(from: "\n\t", to: "whitespace"),
            Replacement(from: " гитхаб ", to: "GitHub")
        ]

        let exportable = DictionaryRules.exportable(rules)
        XCTAssertEqual(exportable.count, 1)
        XCTAssertEqual(exportable.first?.from, " гитхаб ")
        XCTAssertTrue(DictionaryRules.exportable([]).isEmpty)
        XCTAssertTrue(DictionaryRules.exportable([Replacement(from: "  ", to: "x")]).isEmpty)
    }

    // MARK: - Palette contrast (WCAG AA)

    func testMutedTokenMeetsWCAGAAOnAllThemeBackgrounds() {
        XCTAssertEqual(RSContrast.ratio(0x000000, 0xFFFFFF), 21.0, accuracy: 0.01)

        for background in RSThemeTokens.lightMutedBackgrounds {
            let ratio = RSContrast.ratio(RSThemeTokens.lightMuted, background)
            XCTAssertGreaterThanOrEqual(
                ratio,
                RSContrast.wcagAA,
                String(format: "light muted vs #%06X is %.2f:1", background, ratio)
            )
        }

        for background in RSThemeTokens.darkMutedBackgrounds {
            let ratio = RSContrast.ratio(RSThemeTokens.darkMuted, background)
            XCTAssertGreaterThanOrEqual(
                ratio,
                RSContrast.wcagAA,
                String(format: "dark muted vs #%06X is %.2f:1", background, ratio)
            )
        }
    }
}
