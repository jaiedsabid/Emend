import Foundation

/// Sentences with known answers, for `--evaltest MODEL_ID`. It scores the whole grammar pipeline (model reply, diff,
/// safety checks), so a change to the prompt or the checks can be measured instead of guessed.
enum EvalSet {
    /// A sentence with mistakes and every acceptable corrected form.
    static let mistakes: [(wrong: String, right: [String])] = [
        ("I has a apple and it are red.", ["I have an apple and it is red."]),
        ("She don't like coffee.", ["She doesn't like coffee."]),
        ("They was late for the meeting.", ["They were late for the meeting."]),
        ("He go to school every day.", ["He goes to school every day."]),
        ("The list of items are on the table.", ["The list of items is on the table."]),
        ("I seen that movie last week.", ["I saw that movie last week."]),
        ("She has went to the store.", ["She has gone to the store.", "She went to the store."]),
        ("We was happy with the results.", ["We were happy with the results."]),
        ("Me and him went to the park.", ["He and I went to the park.", "Him and I went to the park."]),
        ("There is many reasons for this.", ["There are many reasons for this."]),
        ("Their going to the store tomorrow.", ["They're going to the store tomorrow."]),
        ("Its a beautiful day outside.", ["It's a beautiful day outside."]),
        ("The dog wagged it's tail.", ["The dog wagged its tail."]),
        ("Your welcome to join us.", ["You're welcome to join us."]),
        ("I like this more then that.", ["I like this more than that."]),
        ("He did good on the test.", ["He did well on the test."]),
        ("Who's book is this?", ["Whose book is this?"]),
        ("The weather will effect our plans.", ["The weather will affect our plans."]),
        ("I could of done it better.", ["I could have done it better."]),
        ("Be careful not to loose your keys.", ["Be careful not to lose your keys."]),
        ("I recieve many emails every day.", ["I receive many emails every day."]),
        ("We will definately be there.", ["We will definitely be there."]),
        ("That was a seperate issue.", ["That was a separate issue."]),
        ("The goverment announced new rules.", ["The government announced new rules."]),
        ("It occured to me yesterday.", ["It occurred to me yesterday."]),
        ("She is very beautifull.", ["She is very beautiful."]),
        ("I will see you tommorow.", ["I will see you tomorrow."]),
        ("This is neccessary for the project.", ["This is necessary for the project."]),
        ("He is a proffesional writer.", ["He is a professional writer."]),
        ("Thank you for your assistence.", ["Thank you for your assistance."]),
        ("I went to store to buy milk.", ["I went to the store to buy milk."]),
        ("She is best player on the team.", ["She is the best player on the team."]),
        ("He gave me an advice.", ["He gave me advice.", "He gave me some advice.", "He gave me a piece of advice."]),
        ("I have a umbrella in my bag.", ["I have an umbrella in my bag."]),
        ("It took a hour to finish.", ["It took an hour to finish."]),
        ("i think we should leave now.", ["I think we should leave now."]),
        ("we met on monday in paris.", ["We met on Monday in Paris."]),
        ("Dont forget to call me.", ["Don't forget to call me."]),
        ("I cant believe it worked.", ["I can't believe it worked."]),
        ("The teams results were good.", ["The team's results were good.", "The teams' results were good."]),
        ("However we decided to stay.", ["However, we decided to stay."]),
        ("After lunch we went home.", ["After lunch, we went home."]),
        ("I am agree with you.", ["I agree with you."]),
        ("She is married with a doctor.", ["She is married to a doctor."]),
        ("I am living here since 2019.", ["I have been living here since 2019.", "I have lived here since 2019."]),
        ("He explained me the problem.", ["He explained the problem to me."]),
        ("I look forward to hear from you.", ["I look forward to hearing from you."]),
        ("Everyone have their own opinion.", ["Everyone has their own opinion."]),
        ("The informations are useful.", ["The information is useful."]),
        ("I didn't went to the party.", ["I didn't go to the party."]),
        ("She can sings very well.", ["She can sing very well."]),
        ("This is the the best option.", ["This is the best option."]),
        ("They're waiting for to get into the better place.", ["They're waiting to get into the better place.", "They're waiting to get into a better place."]),
        ("Love to see how they improveing.", ["Love to see how they're improving.", "Love to see how they are improving.", "Love to see how they improving."]),
        ("John has been passed away.", ["John has passed away.", "John passed away."]),
        ("How many money do you have?", ["How much money do you have?"]),
        ("I have less friends than you.", ["I have fewer friends than you."]),
        ("She speak three languages.", ["She speaks three languages."]),
        ("We discussed about the plan.", ["We discussed the plan."]),
        ("If I would have known, I would have come.", ["If I had known, I would have come."]),
    ]

    /// Correct sentences. The checker must leave every one of these alone.
    static let correct: [String] = [
        "John died.", "John is dead.", "John is deceased.", "Thanks for your help.", "I'll send it over this afternoon.",
        "The meeting starts at ten.", "She has lived in Paris since 2019.", "We were happy with the results.",
        "Could you send me the report by Friday?", "Let me know if you have any questions.", "It's a beautiful day outside.",
        "The dog wagged its tail.", "They're going to the store tomorrow.", "I look forward to hearing from you.",
        "He gave me some good advice.", "After lunch, we went home.", "However, we decided to stay.",
        "The data shows a clear trend.", "I don't think that's a good idea.", "We need to finish this before the deadline.",
        "Sorry for the late reply.", "The team's results were better than expected.", "Who is coming to dinner tonight?",
        "I had had enough by then.", "lol that sounds great", "ok see you at 5", "Running a bit late, be there soon.",
        "Please find the invoice attached.", "The quick brown fox jumps over the lazy dog.", "She said that that was fine.",
    ]

    /// `original` with every fix applied, last to first.
    static func apply(_ issues: [LocalIssue], to original: String) -> String {
        var ns = original as NSString
        for i in issues.sorted(by: { $0.location > $1.location }) where i.location + i.length <= ns.length {
            ns = ns.replacingCharacters(in: NSRange(location: i.location, length: i.length), with: i.replacement) as NSString
        }
        return ns as String
    }

    static func normal(_ s: String) -> String {
        s.replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Runs the set through `client` in batches and prints the score. Returns (mistakes fixed, correct kept) as fractions.
    @MainActor
    static func run(_ client: LLMClient, verbose: Bool = true) async -> (fixed: Double, kept: Double) {
        let system = CorrectPrompt.system(languageName: "English (US)")
        var fixed = 0, partly = 0, kept = 0
        var misses: [String] = []
        let start = Date()

        var modelSaid: [String: String] = [:]   // what the model returned, to tell its misses from the safety checks
        func check(_ batch: [String]) async -> [[LocalIssue]] {
            var byID: [Int: String] = [:]
            for (i, s) in batch.enumerated() { byID[i + 1] = s }
            let user = CheckPrompt.user(byID.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
            guard let raw = try? await client.complete(system: system, messages: [.init(role: .user, text: user)], jsonSchema: CorrectPrompt.schema, purpose: .check),
                  let parsed = CorrectPrompt.parse(raw, sentences: byID) else { return batch.map { _ in [] } }
            if let d = extractJSONObject(raw), let r = try? JSONDecoder().decode(CorrectPrompt.Reply.self, from: d) {
                for item in r.sentences { if let o = byID[item.id] { modelSaid[o] = item.text } }
            }
            // As in the app: the offline rules add what the model left alone.
            return batch.indices.map { i in
                var list = parsed[i + 1] ?? []
                for r in LocalRules.find(batch[i], languageCode: "en", includeConciseness: false)
                where !list.contains(where: { NSIntersectionRange(NSRange(location: $0.location, length: $0.length), r.range).length > 0 }) {
                    list.append(LocalIssue(location: r.range.location, length: r.range.length, kind: r.kind, original: r.original, replacement: r.replacement, explanation: r.explanation))
                }
                return list
            }
        }

        for chunk in stride(from: 0, to: mistakes.count, by: 4).map({ Array(mistakes[$0..<min($0 + 4, mistakes.count)]) }) {
            let results = await check(chunk.map(\.wrong))
            for (c, issues) in zip(chunk, results) {
                let out = normal(apply(issues, to: c.wrong))
                if c.right.map(normal).contains(out) { fixed += 1 }
                else {
                    if !issues.isEmpty { partly += 1 }
                    misses.append("  miss  \(c.wrong)\n        model: \(modelSaid[c.wrong] ?? "-")\n        got:   \(out)\n        want:  \(c.right[0])")
                }
            }
        }
        for chunk in stride(from: 0, to: correct.count, by: 4).map({ Array(correct[$0..<min($0 + 4, correct.count)]) }) {
            let results = await check(chunk)
            for (c, issues) in zip(chunk, results) {
                if issues.isEmpty { kept += 1 }
                else { misses.append("  WRONG FLAG  \(c)\n        model: \(modelSaid[c] ?? "-")\n        →  \(apply(issues, to: c))") }
            }
        }
        let f = Double(fixed) / Double(mistakes.count), k = Double(kept) / Double(correct.count)
        if verbose { misses.forEach { print($0) } }
        print(String(format: "Mistakes fully fixed: %d/%d (%.0f%%), changed but not exact: %d", fixed, mistakes.count, f * 100, partly))
        print(String(format: "Correct sentences left alone: %d/%d (%.0f%%)", kept, correct.count, k * 100))
        print(String(format: "Time: %.0fs for %d sentences", Date().timeIntervalSince(start), mistakes.count + correct.count))
        return (f, k)
    }
}
