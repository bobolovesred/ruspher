import Foundation

enum InsertStrategy: String, Codable {
    case selectedText
    case value
    case clipboard
}

final class InsertionStrategyCache {
    private struct CachedStrategy: Codable {
        var strategy: InsertStrategy
        var updatedAt: Date
    }

    private let defaults: UserDefaults
    private let key: String
    private let now: () -> Date
    private let clipboardTTL: TimeInterval
    private let axTTL: TimeInterval
    private let maxEntries: Int
    private let cacheLock = NSLock()
    private var strategyCache: [String: CachedStrategy]

    init(
        defaults: UserDefaults,
        key: String = "insertStrategyCache",
        now: @escaping () -> Date = Date.init,
        clipboardTTL: TimeInterval = 24 * 60 * 60,
        axTTL: TimeInterval = 30 * 24 * 60 * 60,
        maxEntries: Int = 200
    ) {
        self.defaults = defaults
        self.key = key
        self.now = now
        self.clipboardTTL = clipboardTTL
        self.axTTL = axTTL
        // A negative limit would trap in `sorted.prefix(maxEntries)` on save.
        self.maxEntries = max(0, maxEntries)
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: CachedStrategy].self, from: data) {
            self.strategyCache = decoded
        } else {
            self.strategyCache = [:]
        }
    }

    func strategy(for bundleID: String?) -> InsertStrategy? {
        guard let bundleID else { return nil }
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let entry = strategyCache[bundleID] else { return nil }
        let ttl = entry.strategy == .clipboard ? clipboardTTL : axTTL
        let current = now()
        let age = current.timeIntervalSince(entry.updatedAt)
        // A timestamp in the future (clock rollback / manually edited defaults)
        // must not make the entry eternal or permanently throttle saves.
        if age < 0 || age > ttl {
            strategyCache.removeValue(forKey: bundleID)
            persistStrategyCacheLocked()
            return nil
        }
        return entry.strategy
    }

    func save(_ strategy: InsertStrategy, for bundleID: String?) {
        guard let bundleID else { return }
        cacheLock.lock()
        defer { cacheLock.unlock() }
        let current = now()
        let existing = strategyCache[bundleID]
        if existing?.strategy == strategy,
           let updatedAt = existing?.updatedAt {
            let age = current.timeIntervalSince(updatedAt)
            if age >= 0, age < 3600 {
                return
            }
        }
        strategyCache[bundleID] = CachedStrategy(strategy: strategy, updatedAt: current)
        if strategyCache.count > maxEntries {
            let sorted = strategyCache.sorted { $0.value.updatedAt > $1.value.updatedAt }
            strategyCache = Dictionary(uniqueKeysWithValues: sorted.prefix(maxEntries).map { ($0.key, $0.value) })
        }
        persistStrategyCacheLocked()
    }

    func removeAll() {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        strategyCache.removeAll()
        defaults.removeObject(forKey: key)
    }

    private func persistStrategyCacheLocked() {
        if let data = try? JSONEncoder().encode(strategyCache) {
            defaults.set(data, forKey: key)
        }
    }
}
