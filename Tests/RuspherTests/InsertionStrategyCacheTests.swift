import XCTest
@testable import Ruspher

final class InsertionStrategyCacheTests: XCTestCase {
    private final class MutableClock {
        var now: Date

        init(_ now: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
            self.now = now
        }

        func advance(_ interval: TimeInterval) {
            now = now.addingTimeInterval(interval)
        }
    }

    func testSaveAndReadReturnsStrategy() {
        let (defaults, _) = makeTestDefaults(self)
        let clock = MutableClock()
        let cache = InsertionStrategyCache(defaults: defaults, now: { clock.now })

        cache.save(.value, for: "com.example.app")
        XCTAssertEqual(cache.strategy(for: "com.example.app"), .value)
    }

    func testClipboardStrategyExpiresAfterTTL() {
        let (defaults, _) = makeTestDefaults(self)
        let clock = MutableClock()
        let cache = InsertionStrategyCache(defaults: defaults, now: { clock.now })
        let bundleID = "com.example.clipboard"

        cache.save(.clipboard, for: bundleID)
        clock.advance(24 * 60 * 60)
        XCTAssertEqual(cache.strategy(for: bundleID), .clipboard)

        clock.advance(1)
        XCTAssertNil(cache.strategy(for: bundleID))

        let reloaded = InsertionStrategyCache(defaults: defaults, now: { clock.now })
        XCTAssertNil(reloaded.strategy(for: bundleID))
    }

    func testAccessibilityStrategiesUseLongTTL() {
        let (defaults, _) = makeTestDefaults(self)
        let clock = MutableClock()
        let cache = InsertionStrategyCache(defaults: defaults, now: { clock.now })
        let bundleID = "com.example.ax"

        cache.save(.selectedText, for: bundleID)
        clock.advance(24 * 60 * 60)
        XCTAssertEqual(cache.strategy(for: bundleID), .selectedText)

        clock.advance(30 * 24 * 60 * 60 - 24 * 60 * 60 - 1)
        XCTAssertEqual(cache.strategy(for: bundleID), .selectedText)

        clock.advance(2)
        XCTAssertNil(cache.strategy(for: bundleID))
    }

    func testValueStrategyUsesAccessibilityTTL() {
        let (defaults, _) = makeTestDefaults(self)
        let clock = MutableClock()
        let cache = InsertionStrategyCache(defaults: defaults, now: { clock.now })
        let bundleID = "com.example.value"

        cache.save(.value, for: bundleID)
        clock.advance(30 * 24 * 60 * 60)
        XCTAssertEqual(cache.strategy(for: bundleID), .value)

        clock.advance(1)
        XCTAssertNil(cache.strategy(for: bundleID))
    }

    func testMaxEntriesEvictsOldestEntries() {
        let (defaults, _) = makeTestDefaults(self)
        let clock = MutableClock()
        let cache = InsertionStrategyCache(defaults: defaults, now: { clock.now }, maxEntries: 3)

        for index in 0..<4 {
            cache.save(.value, for: "com.example.app\(index)")
            clock.advance(10)
        }

        XCTAssertNil(cache.strategy(for: "com.example.app0"))
        XCTAssertEqual(cache.strategy(for: "com.example.app1"), .value)
        XCTAssertEqual(cache.strategy(for: "com.example.app2"), .value)
        XCTAssertEqual(cache.strategy(for: "com.example.app3"), .value)
    }

    func testPersistedCacheIsVisibleToNewInstance() {
        let (defaults, _) = makeTestDefaults(self)
        let clock = MutableClock()
        let writer = InsertionStrategyCache(defaults: defaults, now: { clock.now })
        writer.save(.selectedText, for: "com.example.persist")

        XCTAssertNotNil(defaults.data(forKey: "insertStrategyCache"))

        let reader = InsertionStrategyCache(defaults: defaults, now: { clock.now })
        XCTAssertEqual(reader.strategy(for: "com.example.persist"), .selectedText)
    }

    func testNilBundleIDIsIgnored() {
        let (defaults, _) = makeTestDefaults(self)
        let cache = InsertionStrategyCache(defaults: defaults)

        cache.save(.clipboard, for: nil)
        XCTAssertNil(cache.strategy(for: nil))
        XCTAssertNil(defaults.data(forKey: "insertStrategyCache"))
    }

    func testThrottlesRepeatedSaveOfSameStrategyForOneHour() {
        let (defaults, _) = makeTestDefaults(self)
        let clock = MutableClock()
        let cache = InsertionStrategyCache(defaults: defaults, now: { clock.now })
        let bundleID = "com.example.throttle"

        cache.save(.value, for: bundleID)
        let firstData = defaults.data(forKey: "insertStrategyCache")

        clock.advance(30 * 60)
        cache.save(.value, for: bundleID)
        XCTAssertEqual(defaults.data(forKey: "insertStrategyCache"), firstData)

        clock.advance(31 * 60)
        cache.save(.value, for: bundleID)
        XCTAssertNotEqual(defaults.data(forKey: "insertStrategyCache"), firstData)
    }

    func testRemoveAllClearsMemoryAndPersistence() {
        let (defaults, _) = makeTestDefaults(self)
        let clock = MutableClock()
        let cache = InsertionStrategyCache(defaults: defaults, now: { clock.now })

        cache.save(.clipboard, for: "com.example.remove")
        cache.removeAll()

        XCTAssertNil(cache.strategy(for: "com.example.remove"))
        let reloaded = InsertionStrategyCache(defaults: defaults, now: { clock.now })
        XCTAssertNil(reloaded.strategy(for: "com.example.remove"))
    }
}
