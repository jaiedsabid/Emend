import AppKit
import CryptoKit
import Foundation
import SwiftUI
import Security

/// Encrypted files in Application Support, for the two things that hold the user's own words: the fix history and the
/// writing memory. Both are off until the user turns them on. The key (AES-256) lives in the login Keychain, so the
/// files are unreadable without it.
enum Vault {
    private static let service = "app.inkwell.mac.vault"

    private static let key: SymmetricKey? = {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: "data-key", kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data, data.count == 32 {
            return SymmetricKey(data: data)
        }
        let fresh = SymmetricKey(size: .bits256)
        let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                  kSecAttrAccount as String: "data-key", kSecValueData as String: fresh.withUnsafeBytes { Data($0) },
                                  kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess ? fresh : nil
    }()

    static func url(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Inkwell")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    static func save<T: Encodable>(_ value: T, to name: String) {
        guard let key, let plain = try? JSONEncoder().encode(value), let box = try? AES.GCM.seal(plain, using: key).combined else { return }
        try? box.write(to: url(name), options: .atomic)
    }

    static func load<T: Decodable>(_ type: T.Type, from name: String) -> T? {
        guard let key, let data = try? Data(contentsOf: url(name)), let box = try? AES.GCM.SealedBox(combined: data),
              let plain = try? AES.GCM.open(box, using: key) else { return nil }
        return try? JSONDecoder().decode(type, from: plain)
    }

    static func delete(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }

    /// Seals and opens with a throwaway key, for tests (the Keychain isn't touched). Nil if the sealed bytes still
    /// show the text.
    static func roundTrip(_ text: String) -> String? {
        let k = SymmetricKey(size: .bits256)
        guard let box = try? AES.GCM.seal(Data(text.utf8), using: k).combined, let sealed = try? AES.GCM.SealedBox(combined: box),
              let plain = try? AES.GCM.open(sealed, using: k) else { return nil }
        return box.range(of: Data(text.utf8)) == nil ? String(data: plain, encoding: .utf8) : nil
    }
}

/// The five topics fixes are sorted into, for the stats.
enum FixCategory: String, Codable, CaseIterable, Identifiable {
    case grammar, spelling, structure, wording, other
    var id: String { rawValue }
    var label: String {
        switch self {
        case .grammar: "Grammar"
        case .spelling: "Spelling & punctuation"
        case .structure: "Sentence structure"
        case .wording: "Wording & clarity"
        case .other: "Other"
        }
    }

    /// Decided from the fix itself, so no AI is needed to sort it.
    static func of(_ issue: Issue) -> FixCategory {
        switch issue.kind {
        case .grammar: return .grammar
        case .spelling, .punctuation, .capitalization: return .spelling
        case .clarity: return WordDiff.words(issue.original).count > 8 ? .structure : .wording
        case .tone: return .other
        }
    }
}

/// The fixes the user accepted, with the words before and after. Off by default; encrypted on this Mac; old entries
/// are dropped after the time the user chose.
@MainActor
final class FixHistory: ObservableObject {
    static let shared = FixHistory()
    struct Entry: Codable, Identifiable, Equatable {
        var id = UUID()
        var date = Date()
        var app: String
        var category: FixCategory
        var original: String
        var replacement: String
        var before = ""
        var after = ""
        /// True once the AI (not just the rules) chose the topic.
        var sorted: Bool?
    }

    @Published private(set) var sorting = false
    /// Fixes whose topic the rules can't be sure of: rewordings and rewrites.
    var unsortedCount: Int { entries.filter { $0.sorted != true && [.wording, .structure, .other].contains($0.category) }.count }

    static let sortSchema: [String: Any] = [
        "type": "object",
        "properties": ["topic": ["type": "string", "enum": FixCategory.allCases.map(\.rawValue)]],
        "required": ["topic"], "additionalProperties": false,
    ]

    /// Asks the AI for the topic of each fix the rules weren't sure about, and moves its count in the stats.
    func sortWithAI(limit: Int = 60) async {
        guard !sorting, let client = try? AI.client() else { return }
        sorting = true
        defer { sorting = false }
        let system = """
        You sort one accepted writing edit into a topic. Topics: "grammar" (agreement, tense, articles, word forms), \
        "spelling" (spelling, punctuation, capital letters), "structure" (the sentence was rebuilt or reordered), \
        "wording" (a clearer or shorter choice of words, same structure), "other". Reply as JSON: {"topic": "..."}.
        """
        for id in entries.filter({ $0.sorted != true && [.wording, .structure, .other].contains($0.category) }).suffix(limit).map(\.id) {
            guard let i = entries.firstIndex(where: { $0.id == id }) else { continue }
            let e = entries[i]
            let user = "Before: \(e.before) \(e.original) \(e.after)\nAfter: \(e.before) \(e.replacement) \(e.after)"
            struct Reply: Decodable { var topic: String }
            if let raw = try? await client.complete(system: system, messages: [.init(role: .user, text: user)], jsonSchema: Self.sortSchema, purpose: .check),
               let data = extractJSONObject(raw), let r = try? JSONDecoder().decode(Reply.self, from: data), let topic = FixCategory(rawValue: r.topic),
               let j = entries.firstIndex(where: { $0.id == id }) {
                if topic != entries[j].category { Stats.shared.moveCategory(from: entries[j].category, to: topic, on: entries[j].date) }
                entries[j].category = topic
                entries[j].sorted = true
            }
        }
        scheduleSave()
    }

    @Published private(set) var entries: [Entry] = []
    private static let file = "history.bin"
    private var saveWork: DispatchWorkItem?

    private init() {
        guard AppSettings.shared.keepHistory else { return }
        entries = Vault.load([Entry].self, from: Self.file) ?? []
        prune()
    }

    func add(_ issue: Issue, app: String?) {
        guard AppSettings.shared.keepHistory, issue.original.count <= 400 else { return }
        entries.append(Entry(app: app ?? "Unknown", category: .of(issue), original: issue.original, replacement: issue.replacement,
                             before: String(issue.before.suffix(80)), after: String(issue.after.prefix(80))))
        if entries.count > 5000 { entries.removeFirst(entries.count - 5000) }
        scheduleSave()
    }

    /// Drops entries older than the user's limit (0 = keep forever).
    func prune() {
        let days = AppSettings.shared.historyDays
        guard days > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        let kept = entries.filter { $0.date >= cutoff }
        if kept.count != entries.count { entries = kept; scheduleSave() }
    }

    func clear() {
        entries = []
        saveWork?.cancel()
        Vault.delete(Self.file)
    }

    /// Mistakes made at least twice, most frequent first.
    var recurring: [(key: String, count: Int)] {
        Dictionary(grouping: entries.filter { $0.original.count <= 40 }, by: { "\($0.original) → \($0.replacement)" })
            .map { ($0.key, $0.value.count) }.filter { $0.1 >= 2 }.sorted { $0.1 > $1.1 }.prefix(10).map { (key: $0.0, count: $0.1) }
    }

    /// Entries that make a fair "which is right?" question: a short change with words around it.
    var practice: [Entry] {
        entries.filter { $0.category != .structure && $0.original.count <= 30 && $0.replacement.count <= 30 && !$0.replacement.isEmpty
            && ($0.before.count + $0.after.count) >= 8 && $0.original.lowercased() != $0.replacement.lowercased() }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Vault.save(self.entries, to: Self.file)
        }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }

    func saveNow() { saveWork?.cancel(); if AppSettings.shared.keepHistory { Vault.save(entries, to: Self.file) } }
}

/// Sentences the user wrote, kept so next-word suggestions can sound like them. Off by default; encrypted on this Mac;
/// never sent anywhere unless the user picked a cloud AI, in which case a few matching sentences go with the request.
@MainActor
final class WritingMemory {
    static let shared = WritingMemory()
    private(set) var sentences: [String] = []
    private var known = Set<String>()
    private static let file = "memory.bin"
    private var saveWork: DispatchWorkItem?

    private init() {
        guard AppSettings.shared.writingMemory else { return }
        sentences = Vault.load([String].self, from: Self.file) ?? []
        known = Set(sentences)
    }

    var count: Int { sentences.count }

    /// Remembers the finished sentences of a text the user was writing.
    func learn(_ text: String, bundleID: String?, host: String? = nil) {
        let s = AppSettings.shared
        guard s.writingMemory, !s.isMemoryExcluded(bundleID: bundleID, host: host) else { return }
        let quote = TextTools.quoteStart(text) ?? Int.max
        var added = false
        for sentence in TextTools.sentences(text) where sentence.range.location < quote {
            let t = sentence.text
            guard t.count >= 20, t.count <= 240, let end = t.last, ".!?".contains(end), WordDiff.words(t).count >= 5,
                  !t.contains("://"), !t.contains("@"), !t.contains(where: \.isNumber), known.insert(t).inserted else { continue }
            sentences.append(t)
            added = true
        }
        guard added else { return }
        if sentences.count > 1500 {
            sentences.removeFirst(sentences.count - 1500)
            known = Set(sentences)
        }
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Vault.save(self.sentences, to: Self.file)
        }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    /// Past sentences that share the most words with what's being written now.
    func similar(to text: String, limit: Int = 3, force: Bool = false) -> [String] {
        guard force || AppSettings.shared.writingMemory, !sentences.isEmpty else { return [] }
        let words = Self.keywords(String(text.suffix(160)))
        guard words.count >= 2 else { return [] }
        return sentences.suffix(800).map { ($0, words.intersection(Self.keywords($0)).count) }
            .filter { $0.1 >= 2 }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    static func keywords(_ text: String) -> Set<String> {
        Set(text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init).filter { $0.count >= 4 })
    }

    func clear() {
        sentences = []; known = []
        saveWork?.cancel()
        Vault.delete(Self.file)
    }

    /// For tests: memory without the setting or the disk.
    func seedForTest(_ list: [String]) { sentences = list; known = Set(list) }
}

/// Reads text aloud with the system voice.
@MainActor
final class Speaker: NSObject, ObservableObject, NSSpeechSynthesizerDelegate {
    static let shared = Speaker()
    private let synth = NSSpeechSynthesizer()
    @Published private(set) var speaking = false

    private override init() {
        super.init()
        synth.delegate = self
    }

    /// Starts reading, or stops if it is already reading.
    func toggle(_ text: String) {
        if speaking { synth.stopSpeaking(); speaking = false; return }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        speaking = synth.startSpeaking(text)
    }

    func stop() { if speaking { synth.stopSpeaking(); speaking = false } }

    nonisolated func speechSynthesizer(_ sender: NSSpeechSynthesizer, didFinishSpeaking finishedSpeaking: Bool) {
        Task { @MainActor in self.speaking = false }
    }
}

/// A small speaker button: read this text aloud.
struct ReadAloudButton: View {
    var text: String
    @ObservedObject private var speaker = Speaker.shared
    var body: some View {
        Button { speaker.toggle(text) } label: { Image(systemName: speaker.speaking ? "stop.circle" : "speaker.wave.2") }
            .buttonStyle(SecondaryButtonStyle())
            .help(speaker.speaking ? "Stop reading" : "Read aloud")
            .accessibilityLabel(speaker.speaking ? "Stop reading" : "Read aloud")
    }
}
