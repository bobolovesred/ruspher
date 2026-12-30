import Combine
import Foundation

struct HistoryEntry: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var date: Date
    var text: String
    var appName: String
    var duration: Double
    var originalText: String? = nil
    var translationPair: String? = nil
}

/// Lifetime aggregate counters stored separately from the capped `history.json`
/// ring buffer so statistics, streaks, and records never shrink past 300 entries.
struct HistoryAggregates: Codable, Equatable {
    struct DayAggregate: Codable, Equatable {
        var count: Int = 0
        var words: Int = 0
        var duration: Double = 0
    }

    struct AppAggregate: Codable, Equatable {
        var count: Int = 0
        var words: Int = 0
    }

    var totalCount: Int = 0
    var totalWords: Int = 0
    var totalDurationSeconds: Double = 0
    var longestDictationWords: Int = 0
    var longestDictationSeconds: Double = 0
    var days: [String: DayAggregate] = [:]
    var apps: [String: AppAggregate] = [:]

    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let y = components.year ?? 0
        let m = components.month ?? 0
        let d = components.day ?? 0
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    static func wordCount(_ text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
    }

    static func normalizedAppKey(_ appName: String) -> String {
        let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty || trimmed == "—") ? "" : trimmed
    }

    mutating func record(_ entry: HistoryEntry, calendar: Calendar = .current) {
        let words = Self.wordCount(entry.text)
        let dur = max(0.5, entry.duration)

        totalCount += 1
        totalWords += words
        totalDurationSeconds += dur

        if words > longestDictationWords {
            longestDictationWords = words
            longestDictationSeconds = dur
        }

        let dayKey = Self.dayKey(for: entry.date, calendar: calendar)
        var day = days[dayKey] ?? DayAggregate()
        day.count += 1
        day.words += words
        day.duration += dur
        days[dayKey] = day

        let appKey = Self.normalizedAppKey(entry.appName)
        var app = apps[appKey] ?? AppAggregate()
        app.count += 1
        app.words += words
        apps[appKey] = app
    }

    static func seed(from entries: [HistoryEntry], calendar: Calendar = .current) -> HistoryAggregates {
        var result = HistoryAggregates()
        for entry in entries {
            result.record(entry, calendar: calendar)
        }
        return result
    }
}

final class HistoryStore: ObservableObject {
    @Published var entries: [HistoryEntry] = []
    @Published private(set) var aggregates: HistoryAggregates = HistoryAggregates()

    private let limit: Int
    private let fileURL: URL
    private let statsURL: URL
    private let writeQueue = DispatchQueue(label: "dev.ruspher.history", qos: .utility)

    init(directory: URL? = nil, limit: Int = 300) {
        let baseDirectory: URL
        if let directory {
            baseDirectory = directory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            baseDirectory = appSupport.appendingPathComponent("Ruspher", isDirectory: true)
        }
        self.limit = max(1, limit)
        self.fileURL = baseDirectory.appendingPathComponent("history.json")
        self.statsURL = baseDirectory.appendingPathComponent("stats.json")
        load()
    }

    func add(
        text: String,
        appName: String,
        duration: Double,
        date: Date = Date(),
        originalText: String? = nil,
        translationPair: String? = nil
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let entry = HistoryEntry(
            date: date,
            text: trimmed,
            appName: appName,
            duration: duration,
            originalText: originalText,
            translationPair: translationPair
        )
        entries.insert(entry, at: 0)
        if entries.count > limit {
            entries.removeLast(entries.count - limit)
        }
        aggregates.record(entry)
        saveEntries()
        saveAggregates()
    }

    func delete(_ id: UUID) {
        let countBefore = entries.count
        entries.removeAll { $0.id == id }
        guard entries.count != countBefore else { return }
        saveEntries()
    }

    /// Clears recent history items. Lifetime stats are preserved by default so
    /// clearing old snippets doesn't wipe cumulative dictation statistics.
    func clear(resetStats: Bool = false) {
        entries.removeAll()
        saveEntries()
        if resetStats {
            aggregates = HistoryAggregates()
            saveAggregates()
        }
    }

    private func load() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            entries = decoded
        }

        if let data = try? Data(contentsOf: statsURL),
           let decoded = try? JSONDecoder().decode(HistoryAggregates.self, from: data) {
            aggregates = decoded
        } else if !entries.isEmpty {
            // One-time seed from existing history.json so current users keep their stats.
            aggregates = HistoryAggregates.seed(from: entries)
            saveAggregates()
        }
    }

    func flush() {
        writeQueue.sync {}
    }

    private func saveEntries() {
        let snapshot = entries
        let targetURL = fileURL
        writeQueue.async {
            let encoder = JSONEncoder()
            guard let data = try? encoder.encode(snapshot) else { return }
            try? FileManager.default.createDirectory(
                at: targetURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? data.write(to: targetURL, options: .atomic)
        }
    }

    private func saveAggregates() {
        let snapshot = aggregates
        let targetURL = statsURL
        writeQueue.async {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(snapshot) else { return }
            try? FileManager.default.createDirectory(
                at: targetURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? data.write(to: targetURL, options: .atomic)
        }
    }
}
