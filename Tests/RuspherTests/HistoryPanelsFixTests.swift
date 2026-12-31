import Foundation
import XCTest
@testable import Ruspher

final class HistoryPanelsFixTests: XCTestCase {
    private func makeTempDir(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ruspher-\(name)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func backupFiles(in dir: URL, prefix: String) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil
        )) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix(prefix) }
    }

    // MARK: - HistoryStore persistence

    func testCorruptStatsIsBackedUpBeforeFallbackAndHistorySurvives() throws {
        let dir = makeTempDir("corrupt-stats")
        defer { try? FileManager.default.removeItem(at: dir) }
        let entries = [
            HistoryEntry(
                date: Date(timeIntervalSince1970: 1_700_000_000),
                text: "one two three",
                appName: "Slack",
                duration: 2.0
            )
        ]
        try JSONEncoder().encode(entries).write(to: dir.appendingPathComponent("history.json"))
        let corrupt = Data("{broken stats".utf8)
        try corrupt.write(to: dir.appendingPathComponent("stats.json"))

        let store = HistoryStore(directory: dir, limit: 10)
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(store.aggregates.totalCount, 1)
        XCTAssertEqual(store.aggregates.totalWords, 3)

        let backups = backupFiles(in: dir, prefix: "stats.json.corrupt")
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: backups[0]), corrupt)

        store.flush()
        let statsData = try Data(contentsOf: dir.appendingPathComponent("stats.json"))
        let saved = try JSONDecoder().decode(HistoryAggregates.self, from: statsData)
        XCTAssertEqual(saved.totalCount, 1)
        XCTAssertEqual(backupFiles(in: dir, prefix: "stats.json.corrupt").count, 1)
    }

    func testCorruptHistoryIsBackedUpAndDoesNotResetLifetimeStats() throws {
        let dir = makeTempDir("corrupt-history")
        defer { try? FileManager.default.removeItem(at: dir) }
        let corrupt = Data("not a history array".utf8)
        try corrupt.write(to: dir.appendingPathComponent("history.json"))
        var stats = HistoryAggregates()
        stats.totalCount = 42
        stats.totalWords = 420
        stats.totalDurationSeconds = 100
        stats.longestDictationWords = 12
        stats.longestDictationSeconds = 9
        try JSONEncoder().encode(stats).write(to: dir.appendingPathComponent("stats.json"))

        let store = HistoryStore(directory: dir, limit: 5)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(store.aggregates.totalCount, 42)
        XCTAssertEqual(store.aggregates.totalWords, 420)

        let backups = backupFiles(in: dir, prefix: "history.json.corrupt")
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: backups[0]), corrupt)

        store.add(text: "new entry here", appName: "Notes", duration: 1.0)
        store.flush()
        XCTAssertEqual(store.entries.map(\.text), ["new entry here"])
        XCTAssertEqual(store.aggregates.totalCount, 43)

        let reloaded = HistoryStore(directory: dir, limit: 5)
        XCTAssertEqual(reloaded.entries.map(\.text), ["new entry here"])
        XCTAssertEqual(reloaded.aggregates.totalCount, 43)
        XCTAssertEqual(backupFiles(in: dir, prefix: "history.json.corrupt").count, 1)
    }

    func testHistoryStoreAppliesLimitWhenLoading() throws {
        let dir = makeTempDir("load-limit")
        defer { try? FileManager.default.removeItem(at: dir) }
        let entries = (0..<5).map { index in
            HistoryEntry(
                date: Date(timeIntervalSince1970: Double(1_000 - index)),
                text: "entry \(index)",
                appName: "App",
                duration: 1.0
            )
        }
        try JSONEncoder().encode(entries).write(to: dir.appendingPathComponent("history.json"))

        let store = HistoryStore(directory: dir, limit: 3)
        XCTAssertEqual(store.entries.map(\.text), ["entry 0", "entry 1", "entry 2"])
        XCTAssertEqual(store.aggregates.totalCount, 3)

        store.flush()
        let storedData = try Data(contentsOf: dir.appendingPathComponent("history.json"))
        let stored = try JSONDecoder().decode([HistoryEntry].self, from: storedData)
        XCTAssertEqual(stored.map(\.text), ["entry 0", "entry 1", "entry 2"])

        store.add(text: "entry new", appName: "App", duration: 1.0)
        XCTAssertEqual(store.entries.count, 3)
        XCTAssertEqual(store.entries.first?.text, "entry new")
        XCTAssertEqual(store.entries.last?.text, "entry 1")
        XCTAssertEqual(store.aggregates.totalCount, 4)
    }

    // MARK: - HistoryStore delete aggregates

    func testDeleteSubtractsEntryFromLifetimeAggregates() {
        let dir = makeTempDir("delete-aggregates")
        defer { try? FileManager.default.removeItem(at: dir) }
        let day1 = Date(timeIntervalSince1970: 1_700_000_000)
        let day2 = day1.addingTimeInterval(86_400)
        let store = HistoryStore(directory: dir, limit: 10)
        store.add(text: "one two", appName: "Slack", duration: 2.0, date: day1)
        store.add(text: "three four five", appName: "Telegram", duration: 3.0, date: day2)

        XCTAssertEqual(store.aggregates.totalCount, 2)
        XCTAssertEqual(store.aggregates.totalWords, 5)
        XCTAssertEqual(store.aggregates.totalDurationSeconds, 5.0, accuracy: 0.001)

        let firstID = try! XCTUnwrap(store.entries.first(where: { $0.text == "one two" })?.id)
        store.delete(firstID)
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertEqual(store.aggregates.totalCount, 1)
        XCTAssertEqual(store.aggregates.totalWords, 3)
        XCTAssertEqual(store.aggregates.totalDurationSeconds, 3.0, accuracy: 0.001)
        XCTAssertEqual(store.aggregates.longestDictationWords, 3)
        XCTAssertEqual(store.aggregates.longestDictationSeconds, 3.0, accuracy: 0.001)
        XCTAssertNil(store.aggregates.days[HistoryAggregates.dayKey(for: day1)])
        XCTAssertEqual(store.aggregates.days[HistoryAggregates.dayKey(for: day2)]?.count, 1)
        XCTAssertNil(store.aggregates.apps["Slack"])
        XCTAssertEqual(store.aggregates.apps["Telegram"]?.count, 1)
        XCTAssertEqual(store.aggregates.apps["Telegram"]?.words, 3)

        store.flush()
        let reloaded = HistoryStore(directory: dir, limit: 10)
        XCTAssertEqual(reloaded.aggregates.totalCount, 1)
        XCTAssertEqual(reloaded.aggregates.totalWords, 3)
        XCTAssertEqual(reloaded.aggregates.longestDictationWords, 3)

        let lastID = try! XCTUnwrap(store.entries.first?.id)
        store.delete(lastID)
        XCTAssertEqual(store.aggregates.totalCount, 0)
        XCTAssertEqual(store.aggregates.totalWords, 0)
        XCTAssertEqual(store.aggregates.totalDurationSeconds, 0, accuracy: 0.001)
        XCTAssertEqual(store.aggregates.longestDictationWords, 0)
        XCTAssertEqual(store.aggregates.longestDictationSeconds, 0, accuracy: 0.001)
        XCTAssertTrue(store.aggregates.days.isEmpty)
        XCTAssertTrue(store.aggregates.apps.isEmpty)

        store.add(text: "keep stats", appName: "Notes", duration: 1.0)
        store.clear(resetStats: false)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(store.aggregates.totalCount, 1)
        XCTAssertEqual(store.aggregates.totalWords, 2)
    }

    // MARK: - HistoryAggregates duration record

    func testLongestDurationRecordTracksTiesAndZeroWordEntries() {
        var aggregates = HistoryAggregates()
        let date = Date(timeIntervalSince1970: 1_700_000_000)

        aggregates.record(HistoryEntry(date: date, text: "one two three", appName: "A", duration: 2.0))
        XCTAssertEqual(aggregates.longestDictationWords, 3)
        XCTAssertEqual(aggregates.longestDictationSeconds, 2.0, accuracy: 0.001)

        // Same word count, longer duration.
        aggregates.record(HistoryEntry(date: date, text: "four five six", appName: "A", duration: 5.0))
        XCTAssertEqual(aggregates.longestDictationWords, 3)
        XCTAssertEqual(aggregates.longestDictationSeconds, 5.0, accuracy: 0.001)

        // Zero-word entry can still set the duration record.
        aggregates.record(HistoryEntry(date: date, text: "", appName: "A", duration: 8.0))
        XCTAssertEqual(aggregates.longestDictationWords, 3)
        XCTAssertEqual(aggregates.longestDictationSeconds, 8.0, accuracy: 0.001)

        // More words but shorter duration keeps both records independent.
        aggregates.record(HistoryEntry(date: date, text: "a b c d", appName: "A", duration: 1.0))
        XCTAssertEqual(aggregates.longestDictationWords, 4)
        XCTAssertEqual(aggregates.longestDictationSeconds, 8.0, accuracy: 0.001)
    }

    // MARK: - ScratchpadModel

    func testScratchpadDebouncesToLatestTextWithoutFlush() throws {
        let dir = makeTempDir("scratch-debounce")
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = ScratchpadModel(directory: dir)
        model.text = "first draft"
        model.text = "second draft with more words"

        let expectation = expectation(description: "debounced save")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2.0)

        let saved = try String(
            contentsOf: dir.appendingPathComponent("scratchpad.txt"),
            encoding: .utf8
        )
        XCTAssertEqual(saved, "second draft with more words")
        let reloaded = ScratchpadModel(directory: dir)
        XCTAssertEqual(reloaded.text, "second draft with more words")
        XCTAssertEqual(reloaded.wordCount, 5)
    }

    func testScratchpadWordCountAndClearPersistEmpty() {
        let dir = makeTempDir("scratch-words")
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = ScratchpadModel(directory: dir)
        XCTAssertEqual(model.wordCount, 0)

        model.text = " \n\t "
        XCTAssertEqual(model.wordCount, 0)

        model.text = "one\ntwo\tthree"
        XCTAssertEqual(model.wordCount, 3)
        model.flush()
        XCTAssertEqual(ScratchpadModel(directory: dir).text, "one\ntwo\tthree")

        model.clear()
        XCTAssertEqual(model.text, "")
        XCTAssertEqual(model.wordCount, 0)
        model.flush()
        XCTAssertEqual(ScratchpadModel(directory: dir).text, "")
    }
}
