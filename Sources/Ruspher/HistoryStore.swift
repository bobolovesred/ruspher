import Foundation
import Combine

struct HistoryEntry: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var date: Date
    var text: String
    var appName: String
    var duration: Double
    var originalText: String? = nil
    var translationPair: String? = nil
}

final class HistoryStore: ObservableObject {
    @Published var entries: [HistoryEntry] = []

    private let limit = 300

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Ruspher/history.json")
    }

    init() {
        load()
    }

    func add(
        text: String,
        appName: String,
        duration: Double,
        originalText: String? = nil,
        translationPair: String? = nil
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        entries.insert(
            HistoryEntry(
                date: Date(),
                text: trimmed,
                appName: appName,
                duration: duration,
                originalText: originalText,
                translationPair: translationPair
            ),
            at: 0
        )
        if entries.count > limit {
            entries.removeLast(entries.count - limit)
        }
        save()
    }

    func delete(_ id: UUID) {
        entries.removeAll { $0.id == id }
        save()
    }

    func clear() {
        entries.removeAll()
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data) else {
            return
        }
        entries = decoded
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(entries) else { return }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
    }
}
