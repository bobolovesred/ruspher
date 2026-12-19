import Foundation

struct AppUpdateInfo: Equatable {
    let version: String
    let releaseURL: URL
}

enum UpdateCheckOutcome: Equatable {
    case upToDate(current: String)
    case available(AppUpdateInfo)
    case unavailablePrivateOrNotFound
    case failed(String)
}

/// Quietly checks GitHub Releases at most once every 24 hours.
enum UpdateChecker {
    private static let lastCheckKey = "updateCheckerLastCheckAt"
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
        let now = Date()
        if !force,
           let last = UserDefaults.standard.object(forKey: lastCheckKey) as? Date,
           now.timeIntervalSince(last) < minInterval {
            return
        }

        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 8
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Ruspher/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                Log.write("update check error: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    completion(.failed(error.localizedDescription))
                }
                return
            }

            guard let http = response as? HTTPURLResponse else {
                Log.write("update check: invalid response")
                DispatchQueue.main.async {
                    completion(.failed(L10n.tr("about.update.invalid_response")))
                }
                return
            }

            UserDefaults.standard.set(Date(), forKey: lastCheckKey)

            if http.statusCode == 404 || http.statusCode == 401 || http.statusCode == 403 {
                Log.write("update check: HTTP \(http.statusCode) (repo private or no releases)")
                DispatchQueue.main.async {
                    completion(.unavailablePrivateOrNotFound)
                }
                return
            }

            guard http.statusCode == 200,
                  let data,
                  let release = try? JSONDecoder().decode(GitHubRelease.self, from: data),
                  let url = URL(string: release.htmlUrl) else {
                Log.write("update check: HTTP \(http.statusCode)")
                DispatchQueue.main.async {
                    completion(.failed("HTTP \(http.statusCode)"))
                }
                return
            }

            let remote = release.tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            let isNewer = isVersion(remote, newerThan: currentVersion)
            DispatchQueue.main.async {
                if isNewer {
                    Log.write("update available: \(currentVersion) -> \(remote)")
                    completion(.available(AppUpdateInfo(version: remote, releaseURL: url)))
                } else {
                    Log.write("update check: up to date (\(currentVersion))")
                    completion(.upToDate(current: currentVersion))
                }
            }
        }.resume()
    }

    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }
}
