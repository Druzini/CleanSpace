import Foundation

/// Trial + license key gate for direct (non–App Store) sales.
///
/// The validator is pluggable: swap `OfflineFormatValidator` for a real
/// provider (Lemon Squeezy, Gumroad, Paddle, Keygen…) once one is chosen.
@MainActor
final class LicenseManager: ObservableObject {
    enum Status: Equatable {
        case trial(daysLeft: Int)
        case licensed(email: String?)
        case expired
    }

    @Published private(set) var status: Status = .expired

    static let trialDays = 14
    private let defaults = AppEnvironment.defaults
    private let validator: LicenseValidator

    init(validator: LicenseValidator = OfflineFormatValidator()) {
        self.validator = validator
        if defaults.object(forKey: Keys.firstLaunch) == nil {
            defaults.set(Date(), forKey: Keys.firstLaunch)
        }
        recompute()
    }

    var isUnlocked: Bool {
        if case .expired = status { return false }
        return true
    }

    func activate(key: String) async -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let email = await validator.validate(key: trimmed) else { return false }
        defaults.set(trimmed, forKey: Keys.key)
        defaults.set(email, forKey: Keys.email)
        recompute()
        return true
    }

    func deactivate() {
        defaults.removeObject(forKey: Keys.key)
        defaults.removeObject(forKey: Keys.email)
        recompute()
    }

    private func recompute() {
        if defaults.string(forKey: Keys.key) != nil {
            status = .licensed(email: defaults.string(forKey: Keys.email))
            return
        }
        let start = defaults.object(forKey: Keys.firstLaunch) as? Date ?? Date()
        let used = Calendar.current.dateComponents([.day], from: start, to: Date()).day ?? 0
        let left = Self.trialDays - used
        status = left > 0 ? .trial(daysLeft: left) : .expired
    }

    private enum Keys {
        static let firstLaunch = "license.firstLaunch"
        static let key = "license.key"
        static let email = "license.email"
    }
}

protocol LicenseValidator: Sendable {
    /// Returns the licensee (email or empty string) when valid, nil otherwise.
    func validate(key: String) async -> String?
}

/// Placeholder: accepts keys shaped `CS-XXXX-XXXX-XXXX-XXXX`. Not secure — replace before selling.
struct OfflineFormatValidator: LicenseValidator {
    func validate(key: String) async -> String? {
        key.wholeMatch(of: /CS(-[A-Z0-9]{4}){4}/) != nil ? "" : nil
    }
}
