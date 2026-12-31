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
        }
        // Track the duration record independently of the word record so an entry
        // tying the word maximum with a longer duration (or a zero-word entry)
        // still updates it.
        if dur > longestDictationSeconds {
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

    /// Removes the contribution of a deleted entry from the lifetime aggregates.
    /// Records are recomputed from the remaining ring entries when the deleted
    /// entry held one of them (older entries beyond the ring aren't available).
    mutating func remove(_ entry: HistoryEntry, remainingEntries: [HistoryEntry], calendar: Calendar = .current) {
        let words = Self.wordCount(entry.text)
        let dur = max(0.5, entry.duration)
        totalCount = max(0, totalCount - 1)
        totalWords = max(0, totalWords - words)
        totalDurationSeconds = max(0, totalDurationSeconds - dur)
        if totalCount == 0 {
            totalWords = 0
            totalDurationSeconds = 0
        }
        let dayKey = Self.dayKey(for: entry.date, calendar: calendar)
        if var day = days[dayKey] {
            day.count = max(0, day.count - 1)
            day.words = max(0, day.words - words)
            day.duration = max(0, day.duration - dur)
            if day.count == 0 {
                days.removeValue(forKey: dayKey)
            } else {
                days[dayKey] = day
            }
        }
        let appKey = Self.normalizedAppKey(entry.appName)
        if var app = apps[appKey] {
            app.count = max(0, app.count - 1)
            app.words = max(0, app.words - words)
            if app.count == 0 {
                apps.removeValue(forKey: appKey)
            } else {
                apps[appKey] = app
            }
        }
        let wasWordRecord = words > 0 && words >= longestDictationWords
        let wasDurationRecord = dur > 0 && dur >= longestDictationSeconds - 0.000_001
        if wasWordRecord || wasDurationRecord {
            let remaining = Self.seed(from: remainingEntries, calendar: calendar)
            if wasWordRecord {
                longestDictationWords = remaining.longestDictationWords
            }
            if wasDurationRecord {
                longestDictationSeconds = remaining.longestDictationSeconds
            }
        }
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

    /// Deletes one recent entry and subtracts its contribution from lifetime stats.
    func delete(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let removed = entries.remove(at: index)
        aggregates.remove(removed, remainingEntries: entries)
        saveEntries()
        saveAggregates()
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
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            do {
                let data = try Data(contentsOf: fileURL)
                do {
                    let decoded = try JSONDecoder().decode([HistoryEntry].self, from: data)
                    if decoded.count > limit {
                        // Newest entries are stored first (see `add`).
                        entries = Array(decoded.prefix(limit))
                        Log.write("HistoryStore: trimmed history.json from \(decoded.count) to \(limit) entries")
                        saveEntries()
                    } else {
                        entries = decoded
                    }
                } catch {
                    Log.write("HistoryStore: failed to decode history.json: \(error.localizedDescription)")
                    quarantineCorruptFile(at: fileURL, description: "history.json")
                    entries = []
                }
            } catch {
                Log.write("HistoryStore: failed to read history.json: \(error.localizedDescription)")
            }
        }
        if fm.fileExists(atPath: statsURL.path) {
            do {
                let data = try Data(contentsOf: statsURL)
                do {
                    aggregates = try JSONDecoder().decode(HistoryAggregates.self, from: data)
                } catch {
                    Log.write("HistoryStore: failed to decode stats.json: \(error.localizedDescription)")
                    quarantineCorruptFile(at: statsURL, description: "stats.json")
                    seedAggregatesIfNeeded()
                }
            } catch {
                Log.write("HistoryStore: failed to read stats.json: \(error.localizedDescription)")
            }
        } else {
            // One-time seed from existing history.json so current users keep their stats.
            seedAggregatesIfNeeded()
        }
    }

    private func seedAggregatesIfNeeded() {
        guard !entries.isEmpty else { return }
        aggregates = HistoryAggregates.seed(from: entries)
        saveAggregates()
    }

    /// Preserves a corrupt JSON file next to the original before it can be
    /// overwritten by a fresh save, so user data stays recoverable.
    private func quarantineCorruptFile(at url: URL, description: String) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        let stamp = Int(Date().timeIntervalSince1970)
        var backup = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)")
        if fm.fileExists(atPath: backup.path) {
            backup = url.deletingLastPathComponent()
                .appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)-\(UUID().uuidString.prefix(8))")
        }
        do {
            try fm.copyItem(at: url, to: backup)
            Log.write("HistoryStore: backed up corrupt \(description) to \(backup.lastPathComponent)")
            try? fm.removeItem(at: url)
        } catch {
            Log.write("HistoryStore: failed to back up corrupt \(description): \(error.localizedDescription)")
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
            let data: Data
            do {
                data = try encoder.encode(snapshot)
            } catch {
                Log.write("HistoryStore: failed to encode history: \(error.localizedDescription)")
                return
            }
            do {
                try FileManager.default.createDirectory(
                    at: targetURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: targetURL, options: .atomic)
            } catch {
                Log.write("HistoryStore: failed to write history.json: \(error.localizedDescription)")
            }
        }
    }

    private func saveAggregates() {
        let snapshot = aggregates
        let targetURL = statsURL
        writeQueue.async {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data: Data
            do {
                data = try encoder.encode(snapshot)
            } catch {
                Log.write("HistoryStore: failed to encode aggregates: \(error.localizedDescription)")
                return
            }
            do {
                try FileManager.default.createDirectory(
                    at: targetURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: targetURL, options: .atomic)
            } catch {
                Log.write("HistoryStore: failed to write stats.json: \(error.localizedDescription)")
            }
        }
    }
}
