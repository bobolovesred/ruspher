import Foundation
import XCTest
@testable import Ruspher

final class TestSecretStore: SecretStoring {
    var storage: [String: String] = [:]
    var shouldFailSet = false

    func get(account: String) -> String? {
        storage[account]
    }

    func set(_ value: String, account: String) -> Bool {
        if shouldFailSet { return false }
        if value.isEmpty {
            storage.removeValue(forKey: account)
        } else {
            storage[account] = value
        }
        return true
    }

    func delete(account: String) -> Bool {
        storage.removeValue(forKey: account)
        return true
    }
}

func makeTestDefaults(_ testCase: XCTestCase) -> (UserDefaults, String) {
    let suiteName = "dev.ruspher.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    testCase.addTeardownBlock {
        defaults.removePersistentDomain(forName: suiteName)
    }
    return (defaults, suiteName)
}
