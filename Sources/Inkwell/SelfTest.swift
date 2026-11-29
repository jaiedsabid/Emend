import AppKit

/// `Inkwell --selftest`: checks the parts that don't need a UI or a network (text splitting, reply parsing, spelling).
@MainActor
enum SelfTest {
    private static var failures = 0

    private static func check(_ ok: Bool, _ name: String) {
        print(ok ? "  ok   \(name)" : "  FAIL \(name)")
        if !ok { failures += 1 }
    }

    static func run() -> Bool {
        print("Inkwell self-test")
        failures = 0

        // Sentences
        let text = "I has a apple.  This are good! Visit https://example.com today?\nNew line here."
        let s = TextTools.sentences(text)
        check(s.count == 4, "splits into 4 sentences (got \(s.count))")
        check(s.first?.text == "I has a apple.", "first sentence trimmed")
        if s.count > 1 {
            check((text as NSString).substring(with: s[1].range) == "This are good!", "sentence range maps back into text")
        }

        // Locate
        check(TextTools.locate("has", in: "I has a apple.") == NSRange(location: 2, length: 3), "locates exact span")
        check(TextTools.locate("I HAS", in: "I has a apple.") != nil, "locates ignoring case")
        check(TextTools.locate("nope", in: "I has a apple.") == nil, "missing span is nil")

        // Reply parsing
        let reply = """
        {"issues":[
          {"sentence":1,"kind":"grammar","original":"has","replacement":"have","explanation":"Use 'have' with 'I'."},
          {"sentence":1,"kind":"grammar","original":"a apple","replacement":"an apple","explanation":"Use 'an' before a vowel sound."},
          {"sentence":2,"kind":"clarity","original":"This are good!","replacement":"This is good!","explanation":"Clearer."},
          {"sentence":2,"kind":"grammar","original":"not in sentence","replacement":"x","explanation":""},
          {"sentence":9,"kind":"grammar","original":"a","replacement":"b","explanation":""},
          {"sentence":1,"kind":"grammar","original":"I","replacement":"I","explanation":"no-op"}
        ]}
        """
        let parsed = CheckPrompt.parse("Here you go: " + reply, sentences: [1: "I has a apple.", 2: "This are good!", 3: "Fine."])
        check(parsed != nil, "parses reply with extra text around JSON")
        check(parsed?[1]?.count == 2, "keeps 2 issues for sentence 1")
        check(parsed?[1]?.first?.location == 2, "issue located at right offset")
        check(parsed?[2]?.count == 1 && parsed?[2]?.first?.kind == .grammar, "drops unlocatable issue; one-word form fix becomes grammar")
        check(parsed?[3]?.isEmpty == true, "clean sentence cached as empty")
        check(parsed?[9] == nil, "ignores unknown sentence id")
        check(CheckPrompt.parse("not json", sentences: [1: "x"]) == nil, "bad reply is nil")

        // Prompt content
        let sys = CheckPrompt.system(.init(languageName: "English (US)", tone: .professional, strictness: .picky, toneCheck: false))
        check(sys.contains("Professional") && sys.contains("Never use the kind \"tone\""), "system prompt includes tone and kinds")
        check(CheckPrompt.user([(1, "Hi \"there\"")]).contains("\\\"there\\\""), "user payload is escaped JSON")

        // Chat prompt
        let turns = [ChatModel.Turn(prompt: "shorter", result: "Short."), ChatModel.Turn(prompt: "friendlier")]
        let msgs = ChatPrompt.messages(source: "A long sentence.", turns: turns)
        check(msgs.count == 3 && msgs[1].role == .assistant && msgs[2].text == "friendlier", "chat history replays refinements")
        check(ChatPrompt.clean("\"Hello there.\"") == "Hello there.", "strips wrapping quotes")
        check(ChatPrompt.clean("She said \"hi\" to me.") == "She said \"hi\" to me.", "keeps inner quotes")
        check(ChatPrompt.clean("Here is the revised text:\n\n\"Please send it.\"") == "Please send it.", "drops intro line and quotes")
        check(ChatPrompt.clean("Note: send it today.\nThanks") == "Note: send it today.\nThanks", "keeps a real first line")
        let g = GBNF.from(CheckPrompt.schema)
        if CommandLine.arguments.contains("--print-grammar") { print(g) }
        check(g.contains("root ::= \"{\" ws \"\\\"issues\\\"\"") && g.contains("\"\\\"spelling\\\"\" | ") && g.contains("string ::="), "JSON grammar built from schema")
        let g4 = LlamaEngine.format(template: "{{ '<|turn>user' }}", turns: [("system", "S"), ("user", "U")]) { _, _ in nil }
        check(g4 == "<|turn>system\nS<turn|>\n<|turn>user\nU<turn|>\n<|turn>model\n", "Gemma 4 prompt format")
        check(MacInfo.recommendedID(memoryGB: 8) == "qwen35-4b" && MacInfo.recommendedID(memoryGB: 16) == "gemma4-e2b" && MacInfo.recommendedID(memoryGB: 36) == "gemma4-e4b", "model recommendation by memory")

        // Phase 2: dictionary, strictness, quick actions, site matching
        let sys2 = CheckPrompt.system(.init(languageName: "English (US)", tone: .casual, strictness: .relaxed, toneCheck: false, dictionary: ["Inkwell", "Jaied"]))
        check(sys2.contains("Inkwell, Jaied") && sys2.contains("Only flag definite"), "prompt carries dictionary and strictness")
        let qa = ChatPrompt.messages(source: "Hi.", turns: [ChatModel.Turn(prompt: "Shorter", instruction: "Make it shorter.")])
        check(qa.first?.text.hasSuffix("Instruction: Make it shorter.") == true, "quick action sends its instruction")
        let s0 = AppSettings.shared
        let savedSites = s0.disabledSites
        s0.disabledSites = ["google.com"]
        check(s0.isDisabled(app: nil, host: "docs.google.com") && !s0.isDisabled(app: nil, host: "notgoogle.com"), "site rule covers subdomains only")
        s0.disabledSites = savedSites
        check(s0.isDisabled(app: "com.apple.Terminal", host: nil) || !s0.disabledApps.contains("com.apple.Terminal"), "disabled app rule")

        // Spelling
        let sp = TextTools.spelling("This is teh best exmaple of it.", language: "en", ignored: [])
        check(sp.contains { $0.original == "teh" }, "spell checker flags 'teh'")
        let sp2 = TextTools.spelling("This is teh best exmaple of it.", language: "en", ignored: ["teh"])
        check(!sp2.contains { $0.original == "teh" }, "dictionary words are not flagged")
        check(TextTools.isSkippable("API") && TextTools.isSkippable("user@x.com") && !TextTools.isSkippable("hello"), "skips acronyms and addresses")

        // Local punctuation rules
        let pt = "can you send me the report by tomorrow\nThanks for the help today. we should meet again soon"
        let pis = TextTools.punctuation(TextTools.sentences(pt), skip: { _ in false })
        check(pis.contains { $0.original == "tomorrow" && $0.replacement == "tomorrow?" }, "question gets a question mark")
        check(pis.contains { $0.original == "soon" && $0.replacement == "soon." }, "missing full stop is flagged")
        check(pis.contains { $0.original == "can" && $0.replacement == "Can" } && pis.contains { $0.original == "we" && $0.replacement == "We" }, "lowercase sentence start is flagged")
        check(!pis.contains { $0.original == "today." }, "finished sentence is left alone")
        let listItems = TextTools.punctuation(TextTools.sentences("- buy milk and eggs today\n1. call the bank about it"), skip: { _ in false })
        check(!listItems.contains { $0.replacement.hasSuffix(".") }, "list items don't need a full stop")
        check(TextTools.punctuation(TextTools.sentences("I bought a new iPhone"), skip: { _ in false }).allSatisfy { $0.original != "iPhone" || $0.replacement == "iPhone." }, "brand casing untouched")

        check(pis.first { $0.original == "soon" }?.kind == .punctuation && pis.first { $0.original == "we" }?.kind == .capitalization, "punctuation and capitalization have their own type")
        check(CheckPrompt.system(.init(languageName: "English", tone: .natural, strictness: .standard, toneCheck: false)).contains("\"punctuation\":"), "prompt explains punctuation type")

        // Next-word suggestions
        check(Autocomplete.clean("\"quick brown fox\"\nmore", after: "The ", length: .phrase) == "quick brown fox", "suggestion: strips quotes and extra lines")
        check(Autocomplete.clean(" for your help", after: "Thanks ", length: .phrase) == "for your help", "suggestion: no double space")
        check(Autocomplete.groundedPrefix(" is scheduled for Tuesday.", in: "the meeting") == " is scheduled", "suggestion: keeps the grounded part")
        check(Autocomplete.groundedPrefix(" with Sarah", in: "I met") == "", "suggestion: too little left")
        func rule(_ t: String) -> [String] { LocalRules.find(t, languageCode: "en_US", includeConciseness: true).map { "\($0.original)→\($0.replacement)" } }
        check(rule("I saw the the cat.") == ["the the→the"], "rules: doubled word")
        check(rule("She had had enough.").isEmpty, "rules: real double word kept")
        check(rule("It was a apple and an book.") == ["a apple→an apple", "an book→a book"], "rules: a/an")
        check(rule("We waited an hour for a user at a university.").isEmpty, "rules: a/an by sound")
        check(rule("It was an unimportant detail.").isEmpty, "rules: an unimportant")
        check(rule("I could of gone.") == ["could of→could have"], "rules: could of")
        check(rule("It is better then that.") == ["better then→better than"], "rules: then/than")
        check(rule("We'll talk later then.").isEmpty, "rules: later then kept")
        check(rule("Yesterday i went home and i'm tired.") == ["i→I", "i'm→I'm"], "rules: lowercase i")
        check(rule("See i.e. this.").isEmpty, "rules: i.e. kept")
        check(rule("Thanks , see you.") == ["Thanks ,→Thanks,"], "rules: space before comma")
        check(rule("Thanks,see you.") == ["Thanks,see→Thanks, see"], "rules: space after comma")
        check(rule("Costs 1,000 dollars.").isEmpty, "rules: numbers untouched")
        check(rule("However we left early.") == ["However→However,"], "rules: intro comma")
        check(rule("As a result of the storm we left.").isEmpty, "rules: intro phrase with of kept")
        check(rule("In order to win, train.") == ["In order to→To"], "rules: wordy, keeps case")
        check(rule("Its a good day.") == ["Its a→It's a"], "rules: its/it's")
        check(rule("Their is a cat.") == ["Their is→There is"], "rules: their is")
        check(rule("Visit https://a.com/the the page").isEmpty, "rules: links skipped")
        check(rule("Ok.  Next one.") == [".  →. "], "rules: double space")
        check(Autocomplete.clean(" ask them", after: "How they did it. Let's ask", length: .phrase) == " them", "suggestion: drops a repeated last word")
        check(Autocomplete.clean("ask them.", after: "How they did it. Let's ask ", length: .phrase) == "them.", "suggestion: drops a repeated word after a space")
        check(Autocomplete.clean("Let's ask them", after: "How they did it. Let's ask", length: .phrase) == " them", "suggestion: drops repeated words")
        check(Autocomplete.clean(" had been", after: "She had", length: .phrase) == " had been", "suggestion: keeps a real double word")
        check(Autocomplete.clean(" ask", after: "Let's ask", length: .phrase) == "", "suggestion: pure echo is dropped")
        check(Autocomplete.clean("See you soon", after: "Thanks.", length: .phrase) == " See you soon", "suggestion: space after punctuation")
        check(Autocomplete.clean("s for the help", after: "Thank", length: .phrase) == "s for the help", "suggestion: finishes a word")
        check(Autocomplete.clean("file organization", after: "help with the", length: .phrase) == " file organization", "suggestion: adds missing space")
        check(Autocomplete.clean("model.", after: "AI m", length: .phrase) == "odel.", "suggestion: whole word sent for a half-typed word")
        check(Autocomplete.clean(" model", after: "AI m", length: .phrase) == "odel", "suggestion: whole word with a space")
        check(Autocomplete.clean("Update", after: "Thanks for the upd", length: .phrase) == "ate", "suggestion: whole word, other case")
        check(Autocomplete.clean(" amazing", after: "I am", length: .phrase) == " amazing", "suggestion: next word that starts like the last one")
        check(Autocomplete.clean("odel for text", after: "AI m", length: .phrase) == "odel for text", "suggestion: correct rest of word untouched")
        check(Autocomplete.clean("I wanted to say thanks", after: "I wanted to say", length: .phrase) == " thanks", "suggestion: drops repeated text")
        check(Autocomplete.clean("   ", after: "Hello there", length: .phrase).isEmpty, "suggestion: blank reply is nothing")
        check(Autocomplete.clean("email.", after: "with limited access to", length: .phrase) == " email.", "suggestion: space between two whole words")
        check(Autocomplete.clean("ly.", after: "Sorry for the late rep", length: .phrase) == "ly.", "suggestion: finishes a word that's also a word")
        check(Autocomplete.pick(#"{"completion":" file","confidence":5}"#, after: "Please find the attached invo", length: .phrase).isEmpty, "suggestion: half word must finish as a real word")
        check(Autocomplete.partialWord("the attached invo") == "invo" && Autocomplete.partialWord("Let's ") == "" && Autocomplete.partialWord("don't") == "don't", "suggestion: partial word")
        check(Autocomplete.localWordSuggestion(before: "attached invo", completions: ["invoice", "invoices"]) == "ice"
              && Autocomplete.localWordSuggestion(before: "Let's ask", completions: ["asking"]) == nil, "suggestion: instant word finish only for non-words")
        check(WritingKind.detect(bundleID: "com.tinyspeck.slackmacgap", app: "Slack", window: nil) == .chat
              && WritingKind.detect(bundleID: "com.apple.Safari", app: "Safari", window: "Inbox (3) - Gmail") == .email
              && WritingKind.detect(bundleID: "com.apple.mail", app: "Mail", window: nil) == .email, "suggestion: writing kind")
        check(Autocomplete.healPart("the attached invo") == " invo" && Autocomplete.healPart("Looking forward to ") == " " && Autocomplete.healPart("questions,") == "", "suggestion: heal part")
        check(Autocomplete.pickLocal([.init(text: " invoice", p: 0.9), .init(text: " for", p: 0.8), .init(text: " the", p: 0.7)], heal: " invo", before: "attached invo", length: .phrase) == "ice"
              && Autocomplete.pickLocal([.init(text: " long", p: 0.9), .init(text: ".", p: 0.8)], heal: "", before: "taking too", length: .phrase) == " long."
              && Autocomplete.pickLocal([.init(text: " the", p: 0.2)], heal: "", before: "go over", length: .phrase) == "", "suggestion: local pick cuts at sure whole words")
        check(Autocomplete.shouldStop("ice.", length: .phrase) && Autocomplete.shouldStop("hearing ", length: .word) && !Autocomplete.shouldStop("hear", length: .word), "suggestion: stop rules")
        check(Autocomplete.looksLikeList("Groceries: eggs, milk, bread,") && !Autocomplete.looksLikeList("If you have any questions, please let me know, and")
              && !Autocomplete.worthSuggesting("We need eggs, milk, bread, and"), "suggestion: lists skipped")
        check(CheckPrompt.verifiedKind(.spelling, original: "waiting for", replacement: "looking forward to") == .clarity
              && CheckPrompt.verifiedKind(.spelling, original: "recieve", replacement: "receive") == .spelling
              && CheckPrompt.verifiedKind(.spelling, original: "then", replacement: "than") == .grammar
              && CheckPrompt.verifiedKind(.grammar, original: "a", replacement: "an") == .grammar
              && CheckPrompt.verifiedKind(.spelling, original: "alot", replacement: "a lot") == .spelling
              && CheckPrompt.verifiedKind(.grammar, original: "could of", replacement: "could have") == .grammar
              && CheckPrompt.verifiedKind(.grammar, original: "help", replacement: "assistance") == .clarity, "check: kind matches the change")
        do {
            let txt = "They're waiting for to get into the better place. Love to see how they improveing."
            let reply = #"{"issues":[{"sentence":1,"kind":"grammar","original":"They're waiting for to get into the better place","replacement":"They're waiting to get into a better place.","explanation":""},{"sentence":2,"kind":"grammar","original":"Love to see how they improveing","replacement":"Love to see how they're improving.","explanation":""}]}"#
            let ss = TextTools.sentences(txt)
            let parsed = CheckPrompt.parse(reply, sentences: [1: ss[0].text, 2: ss[1].text]) ?? [:]
            let all = parsed.values.flatMap { $0 }
            check(!all.isEmpty && all.allSatisfy { !$0.replacement.hasSuffix(".") || $0.original.hasSuffix(".") }, "check: no second full stop from a sentence copied without one")
            let ns = txt as NSString
            let doubled = Issue(range: ns.range(of: "improveing"), kind: .spelling, original: "improveing", replacement: "improving.", explanation: "")
            check(TextTools.withoutDoubledPunctuation(doubled, in: ns)?.replacement == "improving", "check: fix doesn't add punctuation that's there")
            let onlyDot = Issue(range: ns.range(of: "place"), kind: .punctuation, original: "place", replacement: "place.", explanation: "")
            check(TextTools.withoutDoubledPunctuation(onlyDot, in: ns) == nil, "check: full stop already there is no issue")
            let needed = Issue(range: NSRange(location: 0, length: 4), kind: .punctuation, original: "soon", replacement: "soon.", explanation: "")
            check(TextTools.withoutDoubledPunctuation(needed, in: "soon" as NSString) != nil, "check: missing full stop still flagged")
        }
        do {
            func fix(_ a: String, _ b: String) -> String { EvalSet.apply(CorrectPrompt.issues(from: a, to: b), to: a) }
            check(fix("I has a apple and it are red.", "I have an apple and it is red.") == "I have an apple and it is red."
                  && CorrectPrompt.issues(from: "I has a apple and it are red.", to: "I have an apple and it is red.").count == 3, "engine: each changed word is its own fix")
            check(CorrectPrompt.issues(from: "John is dead.", to: "John is deceased.").isEmpty
                  && CorrectPrompt.issues(from: "John died.", to: "The person died.").isEmpty, "engine: a correct word is never swapped for another")
            check(CorrectPrompt.issues(from: "The meeting went well and we agreed on next steps.", to: "Our discussion was productive, with a clear plan for what follows.").isEmpty, "engine: a rewrite is not a correction")
            check(fix("I seen that movie last week.", "I saw that movie last week.") == "I saw that movie last week."
                  && fix("She is married with a doctor.", "She is married to a doctor.") == "She is married to a doctor."
                  && fix("If I would have known, I would have come.", "If I had known, I would have come.") == "If I had known, I would have come.", "engine: verb forms and small grammar words")
            check(fix("He explained me the problem.", "He explained the problem to me.") == "He explained the problem to me."
                  && fix("John has been passed away.", "John has passed away.") == "John has passed away.", "engine: moved and removed words")
            check(CorrectPrompt.issues(from: "ok see you at 5", to: "OK see you at 5.").isEmpty
                  && CorrectPrompt.issues(from: "Be there soon.", to: "Be there soon").isEmpty
                  && CorrectPrompt.issues(from: "Hi Sam,", to: "Hi Sam").isEmpty
                  && CorrectPrompt.issues(from: "She said that that was fine.", to: "She said that was fine.").isEmpty, "engine: style choices and real doubles left alone")
            check(CorrectPrompt.kind(of: "recieve", to: "receive") == .spelling && CorrectPrompt.kind(of: "monday", to: "Monday") == .capitalization
                  && CorrectPrompt.kind(of: "However", to: "However,") == .punctuation && CorrectPrompt.kind(of: "has", to: "have") == .grammar
                  && CorrectPrompt.kind(of: "dead", to: "deceased") == nil, "engine: kind comes from the change itself")
            let reply = #"{"sentences":[{"id":1,"text":"She doesn't like coffee."},{"id":2,"text":"John died."}]}"#
            let parsed = CorrectPrompt.parse(reply, sentences: [1: "She don't like coffee.", 2: "John died.", 3: "Left out."]) ?? [:]
            check(parsed[1]?.count == 1 && parsed[2]?.isEmpty == true && parsed[3]?.isEmpty == true, "engine: reply parsed, untouched sentences are clean")
            check(LocalModel.catalog.first { $0.id == "llama32-1b" }?.checksGrammar == false
                  && LocalModel.catalog.first { $0.id == "gemma4-e2b" }?.checksGrammar == true, "engine: 1B models don't check grammar")
        }
        do {
            let c = Checker()
            let before = "She don't like coffee and I seen it yesterday."
            c.textChanged(before, cursor: nil)
            c.seed(sentence: before, corrected: "She doesn't like coffee and I saw it yesterday.")
            let ai = c.issues.filter { $0.replacement == "doesn't" || $0.replacement == "saw" }
            check(ai.count == 2, "memory: two fixes found")
            if let first = ai.first(where: { $0.replacement == "doesn't" }) {
                check(c.sentenceFixes(for: first).issues.count >= 2, "memory: the card gets every fix in the sentence")
                c.didAccept([first])
                let after = "She doesn't like coffee and I saw it yesterday."
                let mid = "She doesn't like coffee and I seen it yesterday."
                c.textChanged(mid, cursor: nil)
                let left = c.issues.filter { $0.replacement == "saw" }
                check(c.isChecked(mid) && left.count == 1 && (mid as NSString).substring(with: left[0].range) == "seen", "memory: after one accept the other fix moves with the text, no new request")
                c.didAccept(left)
                c.textChanged(after, cursor: nil)
                check(c.isChecked(after) && !c.issues.contains { $0.kind == .grammar }, "memory: a fully fixed sentence stays quiet")
            }
        }
        check(Autocomplete.cap(" hearing from you soon.", words: 2) == " hearing from" && Autocomplete.cap("ate on the plan", words: 1) == "ate"
              && Autocomplete.cap(" questions.", words: 4) == " questions.", "suggestion: longest suggestion in words")
        if let fix = Autocomplete.spellingFix("I will recieve ") {
            check(fix.fix == "receive" && ("I will recieve " as NSString).substring(with: fix.range) == "recieve", "suggestion: offers the spelling of the word before the cursor")
        } else { check(false, "suggestion: offers the spelling of the word before the cursor") }
        check(Autocomplete.spellingFix("I will recieve") == nil && Autocomplete.spellingFix("I will receive ") == nil && Autocomplete.spellingFix("Hi Priya ") == nil, "suggestion: no spelling offer while typing, for right words or names")
        do {
            var ctx = Autocomplete.Context(app: "Slack", window: "launch", field: nil, after: "")
            ctx.screen = "Priya 6:47 PM\nIs the release build ready for QA yet?"
            ctx.instructions = "Keep it short."
            let req = Autocomplete.request(before: "Not yet. I'll let you know", context: ctx, length: .phrase, tone: .natural, language: "English (US)")
            check(req.contains("Is the release build ready") && req.contains("Keep it short.") && req.contains("⟦CURSOR⟧"), "suggestion: request carries screen context and app instructions")
        }
        do {
            let mail = "Thanks, I will recieve it tomorrow.\n\nOn Mon, 3 Nov 2026 at 10:12, Sam Lee <sam@example.com> wrote:\n> Their is a problem with the the invoice.\n> Can you check?"
            let q = TextTools.quoteStart(mail)
            check(q != nil && (mail as NSString).substring(from: q!).hasPrefix("On Mon"), "quoted: finds where the quoted email starts")
            check(TextTools.quoteStart("On Monday we wrote: nothing.\nSecond line here.") == nil && TextTools.quoteStart("Just a normal note.\nWith two lines.") == nil, "quoted: ordinary text has no quote")
            check(TextTools.quoteStart("My reply.\n\nFrom: Sam Lee\nSent: Monday\nTo: Me\nSubject: Hi\n\nOld text") != nil
                  && TextTools.quoteStart("Reply here\n> quoted one\n> quoted two") != nil, "quoted: Outlook header and > lines")
            let fixes = GrammarService.merge(ai: [], in: mail, language: WritingLanguage.all[0], quote: q ?? .max)
            check(fixes.contains { $0.original == "recieve" } && !fixes.contains { $0.original.lowercased().hasPrefix("their") || $0.original == "the the" }, "quoted: the reply is checked, the quoted part is not")
            let txt = "I has a apple."
            let two = [Issue(range: NSRange(location: 2, length: 3), kind: .grammar, original: "has", replacement: "have", explanation: ""),
                       Issue(range: NSRange(location: 6, length: 1), kind: .grammar, original: "a", replacement: "an", explanation: "")]
            check(GrammarService.applyAll(two, to: txt) == "I have an apple." && GrammarService.apply(two[0], to: txt) == "I have a apple.", "editor: fixes apply to its text")
            check(ChatModel.alternatives(from: "1. glad\n- happy\n• pleased\n\"delighted\"\nglad") == ["glad", "happy", "pleased", "delighted"], "alternatives: list cleaned up")
        }
        do {
            check(Vault.roundTrip("I recieve → receive, private words") == "I recieve → receive, private words", "vault: text is sealed and opens again")
            let g = Issue(range: NSRange(location: 0, length: 3), kind: .grammar, original: "has", replacement: "have", explanation: "")
            let long = Issue(range: NSRange(location: 0, length: 60), kind: .clarity, original: "The meeting that we had yesterday was a meeting where many things were discussed.", replacement: "x", explanation: "")
            let short = Issue(range: NSRange(location: 0, length: 11), kind: .clarity, original: "in order to", replacement: "to", explanation: "")
            check(FixCategory.of(g) == .grammar && FixCategory.of(long) == .structure && FixCategory.of(short) == .wording
                  && FixCategory.of(Issue(range: NSRange(location: 0, length: 1), kind: .punctuation, original: "a", replacement: "a.", explanation: "")) == .spelling, "stats: fixes sort into topics")
            let old = Data(#"{"words":12,"found":{"grammar":2},"fixed":{"grammar":1},"dismissed":0,"rewrites":1,"mistakes":{},"apps":{"Mail":12}}"#.utf8)
            let day = try? JSONDecoder().decode(DayStats.self, from: old)
            check(day?.words == 12 && day?.categories.isEmpty == true && day?.apps["Mail"] == 12, "stats: older files still load")
            let sn = [Snippet(code: ";sig", text: "Best regards,\nJaied")]
            check(Autocomplete.snippetMatch("Thanks. ;sig", sn)?.text == "Best regards,\nJaied" && Autocomplete.snippetMatch("ba;sig", sn) == nil
                  && Autocomplete.snippetMatch(";sig", sn)?.range == NSRange(location: 0, length: 4), "snippets: code at a word start is matched")
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("inkwell-paths-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: tmp.appendingPathComponent("Documents"), withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: tmp.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
            try? Data().write(to: tmp.appendingPathComponent("notes.txt"))
            let base = tmp.path + "/"
            check(Autocomplete.pathCompletion("open " + base + "Docu") == "ments/" && Autocomplete.pathCompletion("open " + base + "no") == "tes.txt"
                  && Autocomplete.pathCompletion("open " + base + "Do") == nil && Autocomplete.pathCompletion("see " + base + "zzz") == nil
                  && Autocomplete.pathCompletion("no path here") == nil, "paths: names are finished from the disk, only when unambiguous")
            try? FileManager.default.removeItem(at: tmp)
            WritingMemory.shared.seedForTest(["Thanks for the quick turnaround on the invoice.", "Let's catch up after the design review tomorrow.", "The weather was lovely all weekend."])
            check(WritingMemory.shared.similar(to: "Thanks for the invoice turnaround", force: true).first == "Thanks for the quick turnaround on the invoice."
                  && WritingMemory.shared.similar(to: "Something unrelated entirely here", force: true).isEmpty, "memory: finds the user's similar sentences")
            WritingMemory.shared.seedForTest([])
            var ctx = Autocomplete.Context(app: "Mail", window: nil, field: nil, after: "")
            ctx.memory = ["Thanks for the quick turnaround."]; ctx.clipboard = "Invoice 2291"
            let req = Autocomplete.request(before: "Thanks for the", context: ctx, length: .phrase, tone: .natural, language: "English (US)")
            check(req.contains("quick turnaround") && req.contains("Invoice 2291"), "suggestion: request carries writing memory and clipboard")
            check(CorrectPrompt.system(languageName: "English (UK)", preferences: "Use British spelling.").contains("Use British spelling."), "engine: standing instructions reach the grammar prompt")
        }
        check(AppSettings.importData(Data("not a plist".utf8)) == nil
              && AppSettings.importData((try? PropertyListSerialization.data(fromPropertyList: ["other": 1], format: .xml, options: 0)) ?? Data()) == nil, "backup: only Inkwell settings files are imported")
        do {
            Autocomplete.configureExtraKey(.leftShift, custom: .default)
            let shift = Autocomplete.extraKey == 56 && Autocomplete.extraIsModifier
            Autocomplete.configureExtraKey(.custom, custom: Shortcut(keyCode: 50, modifiers: UInt32(4096), key: "`"))
            let custom = Autocomplete.extraKey == 50 && !Autocomplete.extraIsModifier && Autocomplete.extraMods == CGEventFlags.maskControl.rawValue
            // A modifier as the accept key fires only when tapped alone while a suggestion shows.
            Autocomplete.configureExtraKey(.leftShift, custom: .default)
            Autocomplete.ghostVisible = true
            _ = Autocomplete.modifierTapped(code: 56, down: true)
            let alone = Autocomplete.modifierTapped(code: 56, down: false)
            _ = Autocomplete.modifierTapped(code: 56, down: true)
            Autocomplete.modifierArmed = false                       // what the tap does when a letter is typed
            let withLetter = Autocomplete.modifierTapped(code: 56, down: false)
            _ = Autocomplete.modifierTapped(code: 58, down: true)     // a different modifier
            let otherKey = Autocomplete.modifierTapped(code: 58, down: false)
            Autocomplete.ghostVisible = false
            _ = Autocomplete.modifierTapped(code: 56, down: true)
            let noGhost = Autocomplete.modifierTapped(code: 56, down: false)
            check(alone && !withLetter && !otherKey && !noGhost, "suggestion: Shift accepts only when tapped on its own")
            Autocomplete.configureExtraKey(.none, custom: .default)
            check(shift && custom && Autocomplete.extraKey == -1, "suggestion: extra accept key is set up for the keyboard tap")
            let s = AppSettings.shared
            check(AppSettings.siteKey("WWW.Docs.Google.com") == "docs.google.com" && s.siteValue(["google.com": "formal"], host: "docs.google.com") == "formal"
                  && s.siteValue(["google.com": "formal"], host: "notgoogle.com") == nil && s.siteValue(["google.com": "x"], host: nil) == nil, "sites: a setting covers the site and its subdomains only")
            check(StatsRange.allCases.map(\.label) == ["Today", "7 days", "30 days", "All time"], "stats: all time is a range")
            var old = DayStats(); old.words = 500
            var recent = DayStats(); recent.words = 20
            let kept = Stats.shared.days
            Stats.shared.preview([Stats.key(Date().addingTimeInterval(-400 * 86_400)): old, Stats.key(Date()): recent])
            let all = Stats.shared.summary(.all).total.words, month = Stats.shared.summary(.month).total.words
            Stats.shared.preview(kept)
            check(all == 520 && month == 20, "stats: all time counts every day ever recorded")
        }
        do {
            let en = WritingLanguage.all.first { $0.code == "en-US" } ?? WritingLanguage.all[0]
            if let es = WritingLanguage.all.first(where: { $0.code.hasPrefix("es") }) {
                let f = Autocomplete.foreignWord("Could you pass me the cuchara ", main: en, other: es)
                check(f?.word == "cuchara" && Autocomplete.foreignWord("Could you pass me the spoon ", main: en, other: es) == nil
                      && Autocomplete.foreignWord("Could you pass me the cuchara", main: en, other: es) == nil
                      && Autocomplete.foreignWord("Hola Pedro ", main: en, other: es) == nil, "other language: a foreign word is spotted, English words and names are not")
            }
            check(FixHistory.sortSchema["required"] as? [String] == ["topic"] && AIPurpose.explain.isFast && !AIPurpose.chat.isFast, "models: explanations use the fast model")
        }
        check(FieldButtonController.origin(for: CGRect(x: 100, y: 200, width: 600, height: 300)) == CGPoint(x: 668, y: 205)
              && FieldButtonController.origin(for: CGRect(x: 0, y: 0, width: 120, height: 300)) == nil
              && FieldButtonController.origin(for: CGRect(x: 0, y: 0, width: 600, height: 22)) == nil, "button: sits in the field's corner, not in fields too small for it")
        do {
            let codes = WritingLanguage.all.map(\.code)
            check(Set(codes).count == codes.count && codes.count >= 60 && Set(codes.map { String($0.split(separator: "-")[0]) }).count >= 36
                  && WritingLanguage.all.contains { $0.code == "de-CH" } && WritingLanguage.all.contains { $0.code == "es" }, "languages: 36 or more, with regional types, old codes kept")
            let ja = CorrectPrompt.spacelessIssues(from: "私は昨日学校に行きます。", to: "私は昨日学校に行きました。")
            check(EvalSet.apply(ja, to: "私は昨日学校に行きます。") == "私は昨日学校に行きました。" && !ja.isEmpty
                  && CorrectPrompt.spacelessIssues(from: "谢谢你的帮助。", to: "谢谢你的帮助。").isEmpty
                  && CorrectPrompt.spacelessIssues(from: "我昨天去学校了了。", to: "今天天气非常好我们出去玩吧。").isEmpty, "languages: Chinese and Japanese changes are found by character")
            check(TextTools.spelling("Dobrý deň, ako sa máte?", language: "", ignored: []).isEmpty
                  && WritingLanguage.all.first { $0.code == "zh-Hans" }?.isSpaceless == true && WritingLanguage.all.first { $0.code == "de" }?.isSpaceless == false, "languages: no dictionary means no spelling flags")
        }
        do {
            let v = "I am very happy today, well-known or not."
            func sel(_ w: String) -> NSRange { (v as NSString).range(of: w) }
            check(Synonyms.singleWord(in: v, selection: sel("happy")) == "happy" && Synonyms.singleWord(in: v, selection: sel("well-known")) == "well-known"
                  && Synonyms.singleWord(in: v, selection: sel("very happy")) == nil && Synonyms.singleWord(in: v, selection: sel("app")) == nil
                  && Synonyms.singleWord(in: v, selection: sel("am")) == nil && Synonyms.singleWord(in: v, selection: sel("today,")) == nil, "synonyms: only one whole word is looked up")
            let reply = #"{"senses":[{"meaning":"Feeling pleasure","synonyms":["glad","Happy","pleased","glad","delighted."]},{"meaning":"Lucky","synonyms":["fortunate"]},{"meaning":"Empty","synonyms":[]}]}"#
            let senses = Synonyms.parse(reply, word: "Happy") ?? []
            check(senses.count == 2 && senses[0].synonyms == ["Glad", "Pleased", "Delighted"] && senses[1].synonyms == ["Fortunate"], "synonyms: reply cleaned, the word itself and repeats dropped, capital kept")
            check(Synonyms.parse(#"{"senses":[]}"#, word: "the")?.isEmpty == true && Synonyms.parse("nonsense", word: "x") == nil, "synonyms: none is a valid answer")
            let more = Synonyms.parse(#"{"senses":[{"meaning":"Lucky","synonyms":["fortunate","glad","lucky"]}]}"#, word: "happy", alreadyGiven: ["glad", "pleased"]) ?? []
            check(more.first?.synonyms == ["fortunate", "lucky"], "synonyms: later meanings don't repeat words already shown")
            check(Synonyms.system(languageName: "English (US)").contains("ONE group") && Synonyms.system(languageName: "English (US)", after: "Feeling pleasure").contains("TWO other"), "synonyms: two-step prompt")
        }
        check(Autocomplete.firstWord(of: " quick brown") == " quick" && Autocomplete.firstWord(of: "s, then") == "s,", "suggestion: first word")
        check(Autocomplete.worthSuggesting("Hello, I am writing") && !Autocomplete.worthSuggesting("Hi") && !Autocomplete.worthSuggesting("Some text here\n"), "suggestion: when to suggest")
        check(!Autocomplete.worthSuggesting("That went well. ") && !Autocomplete.worthSuggesting("That went well. We"), "suggestion: not at a new sentence")
        check(Autocomplete.worthSuggesting("That went well. We should") && Autocomplete.worthSuggesting("Thanks for the upd"), "suggestion: mid-sentence and mid-word")
        check(Autocomplete.pick(#"{"completion":" questions.","confidence":5}"#, after: "Let me know if you have any", length: .phrase) == " questions.", "suggestion: confident reply kept")
        check(Autocomplete.pick(#"{"completion":" the report","confidence":2}"#, after: "Please send me", length: .phrase).isEmpty, "suggestion: unsure reply dropped")
        check(Autocomplete.pick(#"{"completion":" review of the document.","confidence":4}"#, after: "Thanks for your help with the", length: .phrase).isEmpty
              && Autocomplete.pick(#"{"completion":" hearing from you.","confidence":4}"#, after: "Looking forward to", length: .phrase) == " hearing from you.", "suggestion: long guesses need high confidence")
        check(!Autocomplete.isGrounded(" on March 14", in: "Let's meet") && !Autocomplete.isGrounded(" with Sarah", in: "I spoke"), "suggestion: invented dates and names dropped")
        check(Autocomplete.isGrounded(" with Sarah tomorrow", in: "Sarah said she'd call. I'll meet") && Autocomplete.isGrounded(" questions.", in: "Any"), "suggestion: grounded text kept")
        // Card text
        let ci = Checker.addContext(Issue(range: NSRange(location: 2, length: 3), kind: .grammar, original: "has", replacement: "have", explanation: ""), in: "I has a apple and it are red." as NSString)
        check(ci.before == "I " && ci.after.hasPrefix(" a apple"), "card: words around the issue")
        let segs = WordDiff.segments(from: "The meeting that we had was long.", to: "Our meeting was long.")
        check(segs.first?.kind == .removed && segs.contains { $0.kind == .added && $0.text == "Our" } && segs.last?.text == "was long.", "card: rewrite diff")
        check(CheckPrompt.parse(#"{"issues":[{"sentence":1,"kind":"clarity","original":"Thanks for your help.","replacement":"Thanks for your assistance.","explanation":"x"}]}"#, sentences: [1: "Thanks for your help."])?[1]?.isEmpty == true, "synonym swap dropped")

        // Custom tones
        let old = try? JSONDecoder().decode(Tone.self, from: Data("\"professional\"".utf8))
        check(old == .professional && old?.label == "Professional", "tones saved before custom tones still load")
        let savedCustom = ToneRegistry.custom
        ToneRegistry.custom = [CustomTone(id: "custom-test", name: "Pirate", guidance: "Talk like a pirate.", symbol: "flame")]
        let pirate = Tone(id: "custom-test")
        check(pirate.label == "Pirate" && pirate.guidance == "Talk like a pirate." && Tone.allCases.contains(pirate), "custom tone resolves name and guidance")
        check(CheckPrompt.system(.init(languageName: "English", tone: pirate, strictness: .standard, toneCheck: false)).contains("Pirate. Talk like a pirate."), "custom tone reaches the prompt")
        check((try? JSONEncoder().encode(pirate)).map { String(decoding: $0, as: UTF8.self) } == "\"custom-test\"", "tone encodes as its id")
        ToneRegistry.custom = []
        check(!pirate.exists && pirate.label == "Natural", "deleted custom tone falls back to Natural")
        ToneRegistry.custom = savedCustom

        // Word diff: whole-sentence "grammar" fixes become word fixes, big rewrites become clarity
        let ch = WordDiff.changes(from: "I has a apple and it are red.", to: "I have an apple and it is red.")
        check(ch.map(\.original) == ["has a", "are"] && ch.map(\.replacement) == ["have an", "is"], "word diff finds changed words (got \(ch.map(\.original)))")
        let split = CheckPrompt.parse(#"{"issues":[{"sentence":1,"kind":"grammar","original":"I has a apple and it are red.","replacement":"I have an apple and it is red.","explanation":"x"}]}"#, sentences: [1: "I has a apple and it are red."])
        check(split?[1]?.count == 2 && split?[1]?.first?.original == "has a" && split?[1]?.first?.location == 2, "long grammar fix is split into word fixes")
        let big = CheckPrompt.parse(#"{"issues":[{"sentence":1,"kind":"grammar","original":"The meeting that we had was a meeting where things were discussed by us.","replacement":"We discussed several things in the meeting.","explanation":"x"}]}"#, sentences: [1: "The meeting that we had was a meeting where things were discussed by us."])
        check(big?[1]?.count == 1 && big?[1]?.first?.kind == .clarity, "big rewrite becomes a clarity suggestion")

        // Phase 3: tone check prompt, stats
        let sys3 = CheckPrompt.system(.init(languageName: "English (US)", tone: .friendly, strictness: .standard, toneCheck: true))
        check(sys3.contains("\"tone\": the sentence doesn't fit") && !sys3.contains("Never use the kind"), "tone check adds the tone kind")
        check(Stats.wordCount("Hello, big world!") == 3 && Stats.wordCount("") == 0, "word count")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("inkwell-selftest-\(UUID().uuidString).json")
        let st = Stats(file: tmp)
        if AppSettings.shared.collectStats {
            st.wordsWritten(12, app: "Notes")
            st.fixed(Issue(range: NSRange(location: 0, length: 3), kind: .spelling, original: "teh", replacement: "the", explanation: ""))
            st.found(.spelling); st.found(.grammar)
            let sum = st.summary(.day)
            check(sum.total.words == 12 && sum.total.apps["Notes"] == 12, "stats count words by app")
            check(sum.topMistakes.first?.0 == "teh → the", "stats keep common mistakes")
            check(sum.acceptRate == 0.5, "accept rate")
            check(st.summary(.month).perDay.count == 30 && st.summary(.week).perDay.last?.stats.words == 12, "week/month ranges end today")
            st.save()
            check(Stats(file: tmp).summary(.day).total.words == 12, "stats persist to disk")
        }
        try? FileManager.default.removeItem(at: tmp)
        let replyMsgs = ChatPrompt.messages(source: "Can you join Friday?", turns: [ChatModel.Turn(prompt: "Draft a reply", instruction: QuickAction.reply.instruction, isReply: true)])
        check(replyMsgs.first?.text.contains("message I received") == true, "reply helper prompt")

        print(failures == 0 ? "All passed" : "\(failures) failed")
        return failures == 0
    }

    /// `Inkwell --aitest`: runs one real check with the configured engine and prints what comes back.
    static func aiTest() async -> Bool {
        var sentences = [1: "I has a apple and it are red. after lunch we left but the store was closed", 2: "The meeting that we had was a meeting where things were discussed by us.", 3: "Thanks for your help."]
        if let custom = ProcessInfo.processInfo.environment["INKWELL_CHECK_TEXT"] {
            sentences = Dictionary(uniqueKeysWithValues: TextTools.sentences(custom).enumerated().map { ($0.offset + 1, $0.element.text) })
        }
        print("Engine: \(AppSettings.shared.engine.rawValue)")
        do {
            let client = try AI.client()
            let opts = CheckPrompt.Options(languageName: "English (US)", tone: .professional, strictness: .standard, toneCheck: true)
            let start = Date()
            let raw = try await client.complete(system: CheckPrompt.system(opts), messages: [.init(role: .user, text: CheckPrompt.user(sentences.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }))],
                                                jsonSchema: CheckPrompt.schema, purpose: .check)
            print(String(format: "Reply in %.1fs", Date().timeIntervalSince(start)))
            guard let parsed = CheckPrompt.parse(raw, sentences: sentences) else { print("Unreadable reply:\n\(raw)"); return false }
            for (id, list) in parsed.sorted(by: { $0.key < $1.key }) {
                for i in list { print("  [\(id)] \(i.kind.rawValue): \"\(i.original)\" → \"\(i.replacement)\" (\(i.explanation))") }
            }
            return true
        } catch {
            print("Failed: \(error.localizedDescription)")
            return false
        }
    }

    /// `Inkwell --localtest MODEL_ID`: downloads a catalog model if needed, then runs a check and a rewrite with it.
    static func localTest(_ id: String) async -> Bool {
        let store = ModelStore.shared
        guard let m = store.model(id) else { print("Unknown model \(id)"); return false }
        if !store.installed.contains(id) {
            print("Downloading \(m.name) (\(m.sizeText))…")
            store.download(m)
            var last = -1
            while store.progress[id] != nil {
                let p = Int((store.progress[id] ?? 0) * 100)
                if p / 10 != last / 10 { print("  \(p)%"); last = p }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            if let e = store.errors[id] { print("Download failed: \(e)"); return false }
        }
        let client = LocalClient(model: m, path: store.path(m).path)
        var sentences = [1: "I has a apple and it are red. after lunch we left but the store was closed", 2: "The meeting that we had was a meeting where things were discussed by us.", 3: "Thanks for your help."]
        if let custom = ProcessInfo.processInfo.environment["INKWELL_CHECK_TEXT"] {
            sentences = Dictionary(uniqueKeysWithValues: TextTools.sentences(custom).enumerated().map { ($0.offset + 1, $0.element.text) })
        }
        do {
            var t = Date()
            let opts = CheckPrompt.Options(languageName: "English (US)", tone: .professional, strictness: .standard, toneCheck: false)
            let raw = try await client.complete(system: CheckPrompt.system(opts),
                                                messages: [.init(role: .user, text: CheckPrompt.user(sentences.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }))],
                                                jsonSchema: CheckPrompt.schema, purpose: .check)
            print(String(format: "Check (incl. loading) %.1fs", Date().timeIntervalSince(t)))
            if ProcessInfo.processInfo.environment["INKWELL_CHECK_TEXT"] != nil { print("Raw: \(raw)") }
            guard let parsed = CheckPrompt.parse(raw, sentences: sentences) else { print("Unreadable:\n\(raw)"); return false }
            for (sid, list) in parsed.sorted(by: { $0.key < $1.key }) {
                for i in list { print("  [\(sid)] \(i.kind.rawValue): \"\(i.original)\" → \"\(i.replacement)\"") }
            }
            t = Date()
            let chat = try await client.complete(system: ChatPrompt.system(tone: .professional, language: "English (US)", writeMode: false),
                                                 messages: ChatPrompt.messages(source: "hey can u send me the report by tmrw its urgent", turns: [.init(prompt: "make it professional")]),
                                                 jsonSchema: nil, purpose: .chat)
            print(String(format: "Rewrite %.1fs: %@", Date().timeIntervalSince(t), ChatPrompt.clean(chat)))
            print("— Plain continuation (local engine path)")
            for c in Self.completionCases {
                t = Date()
                let ctx = Autocomplete.Context(app: c.app, window: c.window, field: nil, after: c.after)
                let s = await Autocomplete.localSuggestion(before: c.before, context: ctx, length: .phrase, path: client.path)
                let shown = c.before.replacingOccurrences(of: "\n", with: "⏎").suffix(60)
                print(String(format: "Local %.2fs: …%@[%@]%@", Date().timeIntervalSince(t), String(shown), s, c.after))
            }
            print("— Instruction prompt (cloud / on-device path)")
            for c in Self.completionCases {
                t = Date()
                let ctx = Autocomplete.Context(app: c.app, window: c.window, field: nil, after: c.after)
                let words = await Autocomplete.wordCompletions(c.before)
                let user = Autocomplete.request(before: c.before, context: ctx, length: .phrase, tone: .natural, language: "English (US)", wordHint: words)
                let raw = try await client.complete(system: Autocomplete.system, messages: [.init(role: .user, text: user)],
                                                    jsonSchema: Autocomplete.schema, purpose: .complete)
                let picked = Autocomplete.pick(raw, after: c.before, length: .phrase)
                let shown = c.before.replacingOccurrences(of: "\n", with: "⏎").suffix(60)
                print(String(format: "Suggest %.1fs: …%@[%@]%@  (raw %@)", Date().timeIntervalSince(t), String(shown), picked, c.after, raw.replacingOccurrences(of: "\n", with: " ")))
            }
            return true
        } catch {
            print("Failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Realistic autocomplete cases for --localtest: (app, window, text before, text after).
    struct CompletionCase { var app: String; var window: String; var before: String; var after = "" }
    static let completionCases: [CompletionCase] = [
        .init(app: "Mail", window: "Re: Project update", before: "Let me know if you have any"),
        .init(app: "Mail", window: "Re: Project update", before: "Thanks for the upd"),
        .init(app: "Slack", window: "design-team", before: "We still don't know how they did it. Let's ask"),
        .init(app: "Slack", window: "Priya Shah", before: "hey, are you free later today? i wanted to go over the"),
        .init(app: "Slack", window: "Priya Shah", before: "sounds good! i'll ping you when i'm"),
        .init(app: "Mail", window: "Re: Q3 budget", before: "Hi Priya,\n\nThanks for sending over the Q3 budget. I had a quick look and I think we can cut the marketing spend. Could we set up a call to discuss the"),
        .init(app: "Mail", window: "Offsite", before: "Hi team,\n\nJust a quick reminder that the offsite is next Thursday. Please make sure to"),
        .init(app: "Notion", window: "Postmortem", before: "The main reason we switched to Postgres was performance. Our queries were taking too"),
        .init(app: "Google Docs", window: "Paper draft", before: "In this paper, we propose a novel approach to"),
        .init(app: "Mail", window: "Automatic reply", before: "I'm out of the office until Monday with limited access to"),
        .init(app: "Messages", window: "Sam", before: "omg congrats on the new job!! when do you"),
        .init(app: "Mail", window: "Invoice", before: "Hi Tom,\n\nPlease find the attached invo"),
        .init(app: "Pages", window: "Brand notes", before: "We still need to finalise the colour palette and organi"),
        .init(app: "Slack", window: "Priya Shah", before: "Can you ", after: " the meeting to 3pm?"),
        .init(app: "Mail", window: "Re: Support request", before: "Thank you for your patience while we looked into this. Unfortunately, we"),
        .init(app: "Mail", window: "Re: Project update", before: "If you have any questions,"),
        .init(app: "Mail", window: "Re: Catching up", before: "Apologies for the delay in getting back to you, I've been"),
        .init(app: "Mail", window: "Re: Contract", before: "The contract renewal is due on"),
        .init(app: "Notes", window: "Groceries", before: "Groceries: eggs, milk, bread,"),
        .init(app: "Safari", window: "Inbox (3) - Gmail", before: "Hi Alex, I hope you're"),
    ]
}
