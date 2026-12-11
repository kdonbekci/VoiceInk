import CryptoKit
import Foundation
import Synchronization

/// Fork: a record the fork keeps about one enhancement, for the history page.
protocol EnhancementRecord: Codable, Sendable {
    var date: Date { get }
}

/// Fork: per-enhancement records in a fork-owned JSON file.
///
/// Upstream's `Transcription` model is off limits (its migrations would later run against the fork's
/// store), so records are found again by a hash of what every enhancement caller stores on the
/// transcription: the enhanced text and the AI request's two messages. Records only exist for
/// enhancements made after a feature was added; older entries show nothing.
final class EnhancementRecordStore<Record: EnhancementRecord>: Sendable {
    let maxRecords: Int

    private let fileURL: URL
    private let records = Mutex<[String: Record]?>(nil)
    /// The latest records not yet written; a queued write takes whatever is newest.
    private let unwritten = Mutex<[String: Record]?>(nil)
    private let writeQueue: DispatchQueue

    init(fileURL: URL, maxRecords: Int) {
        self.fileURL = fileURL
        self.maxRecords = maxRecords
        self.writeQueue = DispatchQueue(
            label: "design.wiggle.VoiceInk.\(fileURL.deletingPathExtension().lastPathComponent)", qos: .utility)
    }

    // MARK: - Recording

    func save(_ record: Record, text: String, systemMessage: String?, userMessage: String?) {
        let key = Self.key(text: text, systemMessage: systemMessage, userMessage: userMessage)
        let snapshot = records.withLock { cached -> [String: Record] in
            var all = cached ?? load()
            all[key] = record
            if all.count > maxRecords {
                let oldest = all.sorted { $0.value.date < $1.value.date }.prefix(all.count - maxRecords)
                for (key, _) in oldest { all.removeValue(forKey: key) }
            }
            cached = all
            return all
        }
        let needsWrite = unwritten.withLock { pending in
            defer { pending = snapshot }
            return pending == nil
        }
        guard needsWrite else { return }
        writeQueue.async { [self] in
            guard let latest = unwritten.withLock({ pending in defer { pending = nil }; return pending }),
                let data = try? JSONEncoder().encode(latest)
            else { return }
            try? FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    // MARK: - Lookup

    func record(text: String?, systemMessage: String?, userMessage: String?) -> Record? {
        guard let text, !text.isEmpty else { return nil }
        let key = Self.key(text: text, systemMessage: systemMessage, userMessage: userMessage)
        return records.withLock { cached in
            if cached == nil { cached = load() }
            return cached?[key]
        }
    }

    func record(for transcription: Transcription) -> Record? {
        record(
            text: transcription.enhancedText, systemMessage: transcription.aiRequestSystemMessage,
            userMessage: transcription.aiRequestUserMessage)
    }

    // MARK: - Storage

    static func key(text: String, systemMessage: String?, userMessage: String?) -> String {
        // JSON keeps the three parts apart, so no text can pass for another split of the same characters.
        let parts = (try? JSONEncoder().encode([text, systemMessage ?? "", userMessage ?? ""])) ?? Data()
        return SHA256.hash(data: parts).map { String(format: "%02x", $0) }.joined()
    }

    private func load() -> [String: Record] {
        guard let data = try? Data(contentsOf: fileURL),
            let decoded = try? JSONDecoder().decode([String: Record].self, from: data)
        else { return [:] }
        return decoded
    }
}
