import AppKit
import ApplicationServices
import NaturalLanguage
import SwiftUI

/// Synonyms for the word the user selected, grouped by meaning. The meaning used in the sentence comes first.
struct SynonymSense: Codable, Equatable, Identifiable {
    var meaning: String
    var synonyms: [String]
    var id: String { meaning + synonyms.joined() }
}

enum Synonyms {
    static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "senses": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": ["meaning": ["type": "string"], "synonyms": ["type": "array", "items": ["type": "string"]]],
                    "required": ["meaning", "synonyms"],
                    "additionalProperties": false,
                ],
            ],
        ],
        "required": ["senses"],
        "additionalProperties": false,
    ]

    /// The prompt. With `after` nil it asks for the one meaning used in the sentence (quick, shown first); with a
    /// meaning given it asks for the word's other meanings, which fill in below.
    static func system(languageName: String, after first: String? = nil) -> String {
        let task = first == nil
            ? "Give ONE group: the meaning the word has in this sentence."
            : "The user already has synonyms for the meaning “\(first!)”. Give the word's TWO other most common meanings, different from that one. If the word has no other meaning, return {\"senses\": []}."
        let example = first == nil
            ? #"{"senses": [{"meaning": "Quick to learn and understand", "synonyms": ["clever", "smart", "intelligent", "sharp", "gifted"]}]}"#
            : #"{"senses": [{"meaning": "Giving out or reflecting a lot of light", "synonyms": ["shining", "brilliant", "radiant", "luminous", "dazzling"]}, {"meaning": "Cheerful and lively", "synonyms": ["sunny", "cheery", "merry", "upbeat", "lively"]}]}"#
        return """
        You are a thesaurus inside a writing app. The user selected one word in a sentence written in \(languageName). \
        List synonyms grouped by meaning, as JSON: {"senses": [{"meaning": "...", "synonyms": ["...", "..."]}]}

        \(task)

        Rules:
        - "meaning" is a short definition (at most 10 words), in \(languageName).
        - Give FOUR or FIVE synonyms for every meaning, most common first.
        - Every synonym must be able to replace the word: same part of speech and the same form (tense, number, \
        comparative). One word each, or a short phrase when no single word fits.
        - Never include the word itself or a word that means the opposite. Don't repeat a synonym.
        - A name, a number or a grammar word like "the" has no synonyms: return {"senses": []}.

        Example
        Sentence: She is a bright student.
        Word: bright\(first == nil ? "" : "\nAlready given: Quick to learn and understand")
        \(example)
        """
    }

    /// Looks a word up in two steps and reports after each: the meaning in the sentence, then the other meanings.
    static func lookup(word: String, sentence: String, languageName: String, client: LLMClient, step: @MainActor ([SynonymSense]) -> Bool) async {
        let user = Self.user(word: word, sentence: sentence)
        guard let raw = try? await client.complete(system: system(languageName: languageName), messages: [.init(role: .user, text: user)],
                                                   jsonSchema: schema, purpose: .check),
              let first = parse(raw, word: word), let main = first.first else { _ = await step([]); return }
        guard await step([main]) else { return }
        let more = user + "\nAlready given: \(main.meaning) (\(main.synonyms.joined(separator: ", ")))"
        if let raw2 = try? await client.complete(system: system(languageName: languageName, after: main.meaning), messages: [.init(role: .user, text: more)],
                                                 jsonSchema: schema, purpose: .check),
           let rest = parse(raw2, word: word, alreadyGiven: main.synonyms) {
            _ = await step([main] + rest.filter { $0.meaning.lowercased() != main.meaning.lowercased() }.prefix(2))
        }
    }

    static func user(word: String, sentence: String) -> String { "Sentence: \(sentence)\nWord: \(word)" }

    /// Parses the reply, drops the word itself and repeats, and gives the synonyms the capital the word had.
    static func parse(_ raw: String, word: String, alreadyGiven: [String] = []) -> [SynonymSense]? {
        struct Reply: Decodable { var senses: [SynonymSense] }
        guard let data = extractJSONObject(raw), let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return nil }
        var seen = Set([word.lowercased()] + alreadyGiven.map { $0.lowercased() })
        return reply.senses.prefix(3).compactMap { sense in
            let list = sense.synonyms.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " .\"“”")) }
                .filter { !$0.isEmpty && $0.count <= 30 && seen.insert($0.lowercased()).inserted }
                .prefix(5).map { LocalRules.matchCase($0, like: word) }
            let meaning = sense.meaning.trimmingCharacters(in: .whitespacesAndNewlines)
            return list.isEmpty ? nil : SynonymSense(meaning: meaning, synonyms: Array(list))
        }
    }

    /// The selection when it is exactly one word worth looking up: letters only (hyphen and apostrophe allowed
    /// inside), three or more of them, and not part of a longer word.
    static func singleWord(in value: String, selection: NSRange) -> String? {
        let ns = value as NSString
        guard selection.length >= 3, selection.length <= 30, NSMaxRange(selection) <= ns.length else { return nil }
        let word = ns.substring(with: selection)
        guard let first = word.first, let last = word.last, first.isLetter, last.isLetter,
              word.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" || $0 == "’" }) else { return nil }
        func isLetter(at i: Int) -> Bool { i >= 0 && i < ns.length && (UnicodeScalar(ns.character(at: i)).map { CharacterSet.letters.contains($0) } ?? false) }
        return isLetter(at: selection.location - 1) || isLetter(at: NSMaxRange(selection)) ? nil : word
    }

    /// Without an AI: words that appear in the same places, from the system's word embedding. Not grouped by meaning.
    static func offline(_ word: String, languageCode: String) -> [SynonymSense] {
        let lang = NLLanguage(rawValue: String(languageCode.prefix(2)))
        guard let embedding = NLEmbedding.wordEmbedding(for: lang) else { return [] }
        let near = embedding.neighbors(for: word.lowercased(), maximumCount: 8).map(\.0)
            .filter { !$0.contains(word.lowercased()) && !word.lowercased().contains($0) }.prefix(6)
        return near.isEmpty ? [] : [SynonymSense(meaning: "Related words", synonyms: near.map { LocalRules.matchCase($0, like: word) })]
    }
}

@MainActor
final class SynonymModel: ObservableObject {
    @Published var word = ""
    @Published var senses: [SynonymSense] = []
    @Published var loading = false
    @Published var empty = false
}

struct SynonymCardView: View {
    @ObservedObject var model: SynonymModel
    var pick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Synonyms").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.cardText)
                Text(model.word).font(.system(size: 12)).foregroundStyle(Theme.cardTextSoft)
                Spacer()
                if model.loading { ProgressView().controlSize(.small) }
            }
            if model.empty {
                Text("No synonyms for this word.").font(.callout).foregroundStyle(Theme.cardTextSoft)
            }
            ForEach(Array(model.senses.enumerated()), id: \.element.id) { i, sense in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        // Small text: dimmed primary keeps these above 4.5:1 in both light and dark.
                        if model.senses.count > 1 { Text("\(i + 1).").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.cardTextFaint).frame(width: 14, alignment: .leading) }
                        Text(sense.meaning).font(.system(size: 12.5)).foregroundStyle(Theme.cardTextSoft).fixedSize(horizontal: false, vertical: true)
                    }
                    FlowChips(items: sense.synonyms, pick: pick).padding(.leading, model.senses.count > 1 ? 20 : 0)
                }
            }
        }
        .padding(14)
        .frame(width: 320, alignment: .leading)
        .cardSurface()
    }
}

/// Shows the synonym card when one word is selected in the field being typed in, and swaps the word on a click.
@MainActor
final class SynonymController {
    static let shared = SynonymController()
    private let panel = FloatingPanel()
    private let model = SynonymModel()
    private var element: AXUIElement?
    private var shown: (range: NSRange, word: String)?
    private var pending: (range: NSRange, word: String, since: Date)?
    private var cache: [String: [SynonymSense]] = [:]
    private var generation = 0
    /// A word the user closed the card for: not shown again until the selection changes.
    private var dismissed: NSRange?

    var isVisible: Bool { panel.isVisible }

    /// True while the pointer is on the synonym card (with a little margin), so what lies under it isn't hovered.
    func contains(_ p: CGPoint) -> Bool { panel.isVisible && panel.frame.insetBy(dx: -6, dy: -6).contains(p) }

    private init() {
        panel.host(SynonymCardView(model: model) { [weak self] choice in self?.replace(with: choice) })
    }

    /// Called on every focus tick with the field's text and selection.
    func update(element el: AXUIElement, value: String, selection: NSRange?) {
        guard AppSettings.shared.synonyms, let sel = selection, let word = Synonyms.singleWord(in: value, selection: sel) else {
            if let sel = selection, sel.length > 0 { Log.write("synonyms: selection of \(sel.length) is not one word", key: "syn") }
            pending = nil; dismissed = nil
            return hide()
        }
        Log.write("synonyms: one word selected (\(sel.length) letters), shown \(shown != nil), dismissed \(dismissed == sel)", key: "syn")
        if let s = shown, s.range == sel, s.word == word { return }          // already showing for it
        if dismissed == sel { return }
        // The selection has to hold still for a moment: dragging across words shouldn't flash cards.
        if let p = pending, p.range == sel, p.word == word {
            if Date().timeIntervalSince(p.since) >= 0.35 { pending = nil; show(word, range: sel, in: el, value: value) }
        } else {
            pending = (sel, word, Date())
            hide()
        }
    }

    private func show(_ word: String, range: NSRange, in el: AXUIElement, value: String) {
        element = el
        shown = (range, word)
        generation += 1
        let gen = generation
        let sentence = TextTools.sentences(value).first { NSIntersectionRange($0.range, range).length > 0 }?.text ?? word
        let language = Coordinator.shared.checker.language
        let key = language.code + "|" + word.lowercased() + "|" + sentence
        model.word = word
        model.empty = false
        if let hit = cache[key] {
            model.senses = hit; model.loading = false; model.empty = hit.isEmpty
        } else {
            model.senses = []; model.loading = true
            Task {
                var latest: [SynonymSense] = []
                var answered = false       // the AI replied, even if with "no synonyms"
                if let client = try? AI.client() {
                    // The meaning in the sentence shows first; the other meanings fill in under it.
                    await Synonyms.lookup(word: word, sentence: sentence, languageName: language.name, client: client) { senses in
                        latest = senses
                        answered = true
                        guard gen == self.generation else { return false }      // the selection moved on: stop
                        if !senses.isEmpty { self.model.senses = senses; self.refit() }
                        return true
                    }
                }
                // Only without an AI: its "none" (a name, a grammar word) is an answer, not a failure.
                if latest.isEmpty, !answered { latest = Synonyms.offline(word, languageCode: language.code) }
                self.cache[key] = latest
                if self.cache.count > 200 { self.cache.removeAll() }
                guard gen == self.generation else { return }
                self.model.senses = latest
                self.model.loading = false
                self.model.empty = latest.isEmpty
                self.refit()
            }
        }
        // One card at a time: the newest wins.
        Coordinator.shared.hideSuggestionCard()
        // Under the selected word; apps that don't say where it is get the card at the pointer.
        let anchor = AX.bounds(el, range)?.flippedToCocoa ?? CGRect(origin: NSEvent.mouseLocation, size: CGSize(width: 1, height: 18))
        panel.fit(keepTop: false)
        panel.place(near: anchor)
        if !panel.isVisible { panel.orderFrontRegardless() }
        refit(anchor: anchor)
    }

    private func refit(anchor: CGRect? = nil) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.panel.fit()
            if let anchor { self.panel.place(near: anchor) }
        }
    }

    private func replace(with choice: String) {
        guard let el = element, let s = shown else { return }
        hide()
        Task {
            if await Replacer.replace(in: el, range: s.range, expected: s.word, with: choice) == .failed {
                Toast.shared.show("Couldn't change this field.", duration: 3)
            }
            Coordinator.shared.refreshNow()
        }
    }

    /// Hides the card; `byUser` also keeps it away until the selection changes (Esc, typing).
    func hide(byUser: Bool = false) {
        if byUser, let s = shown { dismissed = s.range }
        generation += 1
        shown = nil
        if panel.isVisible { panel.orderOut(nil) }
    }
}
