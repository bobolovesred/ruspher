import Foundation

protocol OnboardingPreferences: AnyObject {
    var didCompleteOnboarding: Bool { get set }
    var didShowFirstRunHint: Bool { get set }
}

final class UserDefaultsOnboardingPreferences: OnboardingPreferences {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var didCompleteOnboarding: Bool {
        get { defaults.bool(forKey: "didCompleteOnboarding") }
        set { defaults.set(newValue, forKey: "didCompleteOnboarding") }
    }

    var didShowFirstRunHint: Bool {
        get { defaults.bool(forKey: "didShowFirstRunHint") }
        set { defaults.set(newValue, forKey: "didShowFirstRunHint") }
    }
}
