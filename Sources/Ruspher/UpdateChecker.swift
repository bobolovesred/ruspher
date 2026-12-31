import Foundation

struct AppUpdateInfo: Equatable, Codable {
    let version: String
    let releaseURL: URL
}

enum UpdateCheckOutcome: Equatable, Codable {
    case upToDate(current: String)
    case available(AppUpdateInfo)
    case unavailablePrivateOrNotFound
    case failed(String)
}

/// Quietly checks GitHub Releases at most once every 24 hours.
enum UpdateChecker {
    static let lastCheckKey = "updateCheckerLastCheckAt"
    static let lastOutcomeKey = "updateCheckerLastOutcome"
    private static let minInterval: TimeInterval = 24 * 60 * 60
    private static let endpoint = URL(string: "https://api.github.com/repos/bobolovesred/ruspher/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/bobolovesred/ruspher/releases")!

    private struct GitHubRelease: Decodable {
        let tagName: String
        let htmlUrl: String

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlUrl = "html_url"
        }
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    static func checkIfNeeded(force: Bool = false, completion: @escaping (UpdateCheckOutcome) -> Void) {
        checkIfNeeded(
            force: force,
            defaults: .standard,
            session: .shared,
            now: Date(),
            completion: completion
        )
    }

    /// Testable variant with injectable defaults, session and clock.
    static func checkIfNeeded(
        force: Bool,
        defaults: UserDefaults,
        session: URLSession,
        now: Date = Date(),
        completion: @escaping (UpdateCheckOutcome) -> Void
    ) {
        if !force,
           let last = defaults.object(forKey: lastCheckKey) as? Date,
           now.timeIntervalSince(last) < minInterval {
            if let cached = cachedOutcome(in: defaults) {
                DispatchQueue.main.async {
                    completion(cached)
                }
                return
            }
        }

        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 8
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Ruspher/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let finish: (UpdateCheckOutcome, Bool) -> Void = { outcome, shouldCache in
            if shouldCache {
                defaults.set(now, forKey: lastCheckKey)
                saveCachedOutcome(outcome, to: defaults)
            }
            DispatchQueue.main.async {
                completion(outcome)
            }
        }

        session.dataTask(with: request) { data, response, error in
            if let error {
                Log.write("update check error: \(error.localizedDescription)")
                finish(.failed(error.localizedDescription), false)
                return
            }

            guard let http = response as? HTTPURLResponse else {
                Log.write("update check: invalid response")
                finish(.failed(L10n.tr("about.update.invalid_response")), false)
                return
            }

            let remaining = http.value(forHTTPHeaderField: "x-ratelimit-remaining")
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After")
            if Self.isRateLimited(
                statusCode: http.statusCode,
                remaining: remaining,
                retryAfter: retryAfter,
                body: data
            ) {
                Log.write("update check: HTTP \(http.statusCode) rate limited")
                finish(.failed(L10n.tr("about.update.rate_limited")), false)
                return
            }

            if http.statusCode == 404 || http.statusCode == 401 || http.statusCode == 403 {
                Log.write("update check: HTTP \(http.statusCode) (repo private or no releases)")
                finish(.unavailablePrivateOrNotFound, true)
                return
            }

            guard http.statusCode == 200 else {
                Log.write("update check: HTTP \(http.statusCode)")
                finish(.failed("HTTP \(http.statusCode)"), false)
                return
            }

            guard let data,
                  let release = try? JSONDecoder().decode(GitHubRelease.self, from: data),
                  let url = URL(string: release.htmlUrl) else {
                Log.write("update check: invalid release payload")
                finish(.failed(L10n.tr("about.update.invalid_response")), false)
                return
            }

            let remote = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            let isNewer = isVersion(remote, newerThan: currentVersion)
            if isNewer {
                Log.write("update available: \(currentVersion) -> \(remote)")
                finish(.available(AppUpdateInfo(version: remote, releaseURL: url)), true)
            } else {
                Log.write("update check: up to date (\(currentVersion))")
                finish(.upToDate(current: currentVersion), true)
            }
        }.resume()
    }

    static func cachedOutcome(in defaults: UserDefaults) -> UpdateCheckOutcome? {
        guard let data = defaults.data(forKey: lastOutcomeKey) else { return nil }
        return try? JSONDecoder().decode(UpdateCheckOutcome.self, from: data)
    }

    static func saveCachedOutcome(_ outcome: UpdateCheckOutcome, to defaults: UserDefaults) {
        if case .failed = outcome { return }
        guard let data = try? JSONEncoder().encode(outcome) else { return }
        defaults.set(data, forKey: lastOutcomeKey)
    }

    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        compareParsedVersions(parseVersion(candidate), parseVersion(current)) == .orderedDescending
    }

    /// GitHub returns 403 for both private/not-found repos and for exhausted
    /// unauthenticated API rate limits (60 req/h per IP). Treat rate limits as
    /// a transient failure instead of claiming the repository is private.
    static func isRateLimited(
        statusCode: Int,
        remaining: String?,
        retryAfter: String?,
        body: Data?
    ) -> Bool {
        guard statusCode == 403 || statusCode == 429 else { return false }
        if statusCode == 429 { return true }
        if remaining?.trimmingCharacters(in: .whitespacesAndNewlines) == "0" { return true }
        if retryAfter != nil { return true }
        if let body,
           let text = String(data: body, encoding: .utf8)?.lowercased(),
           text.contains("rate limit") {
            return true
        }
        return false
    }

    private struct ParsedVersion {
        var core: [Int]
        var prerelease: [String]?
    }

    private static func parseVersion(_ raw: String) -> ParsedVersion {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasPrefix("v") || value.hasPrefix("V") {
            value.removeFirst()
        }
        if let plus = value.firstIndex(of: "+") {
            value = String(value[..<plus])
        }

        var prerelease: String?
        if let dash = value.firstIndex(of: "-") {
            let suffix = String(value[value.index(after: dash)...])
            prerelease = suffix.isEmpty ? nil : suffix
            value = String(value[..<dash])
        }

        let tokens = value.split(separator: ".", omittingEmptySubsequences: false)
        var core: [Int] = []
        for (index, token) in tokens.enumerated() {
            let digits = token.prefix { $0.isNumber }
            core.append(digits.isEmpty ? 0 : (Int(digits) ?? 0))
            if index == tokens.count - 1, prerelease == nil {
                let suffix = token.dropFirst(digits.count)
                if !suffix.isEmpty {
                    prerelease = String(suffix)
                }
            }
        }
        if core.isEmpty {
            core = [0]
        }
        return ParsedVersion(
            core: core,
            prerelease: prerelease?.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        )
    }

    private static func compareParsedVersions(_ lhs: ParsedVersion, _ rhs: ParsedVersion) -> ComparisonResult {
        let count = max(lhs.core.count, rhs.core.count)
        for index in 0..<count {
            let left = index < lhs.core.count ? lhs.core[index] : 0
            let right = index < rhs.core.count ? rhs.core[index] : 0
            if left != right {
                return left < right ? .orderedAscending : .orderedDescending
            }
        }

        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return .orderedSame
        case (nil, _):
            // Release has higher precedence than any prerelease.
            return .orderedDescending
        case (_, nil):
            return .orderedAscending
        case let (left?, right?):
            let identifiers = max(left.count, right.count)
            for index in 0..<identifiers {
                guard index < left.count else { return .orderedAscending }
                guard index < right.count else { return .orderedDescending }
                let a = left[index]
                let b = right[index]
                if a == b { continue }
                let aNumber = Int(a)
                let bNumber = Int(b)
                switch (aNumber, bNumber) {
                case let (x?, y?):
                    return x < y ? .orderedAscending : .orderedDescending
                case (_?, nil):
                    // Numeric identifiers always have lower precedence than alphanumeric ones.
                    return .orderedAscending
                case (nil, _?):
                    return .orderedDescending
                case (nil, nil):
                    return a < b ? .orderedAscending : .orderedDescending
                }
            }
            return .orderedSame
        }
    }
}
