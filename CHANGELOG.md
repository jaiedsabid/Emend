# Changelog

All notable changes to Emend (called Inkwell up to 0.3.0) are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.4.0] - 2026-11-29

### Changed

- Inkwell is now called **Emend**. Nothing else changes: the update installs over the old app, and your settings, API keys, dictionary, models, stats and the Accessibility permission are kept. The app renames itself to Emend.app and restarts once, and the data folder moves to `~/Library/Application Support/Emend` on first launch. Entries below this one use the old name.

### Fixed

- The fix card and the synonym card are readable over any app: a nearly solid background, stronger page arrows, "1 of 2", ••• menu, buttons and key hints, and a lighter blue for text on the dark card.
- Only one card shows at a time: hovering a mistake closes the synonyms, and selecting a word closes the fix card.

### Added

- **Synonyms for a selected word.** Select one word (double-click it, for example) and a card shows other words grouped by meaning, with the meaning used in your sentence first. Click one to swap it in; synonyms show the pointing-hand cursor and light up on hover. Typing or Esc closes the card; a switch in Settings → Writing turns it off.

## [0.3.0] - 2026-11-29

### Changed

- **New grammar engine.** The AI now returns each sentence corrected and Inkwell works out what changed, instead of asking the AI to list problems. Small local models are far more accurate this way: on the built-in test set Gemma 4 E2B fixes 95% of mistakes and leaves every correct sentence alone.
- A correct word is never swapped for a synonym, a rewrite is never shown as a correction, and a sentence you already fixed isn't checked again.
- **The suggestion card shows the whole sentence** with every fix in it. Tab accepts (all the fixes in the sentence, or the one), Esc ignores, and "This one" applies a single fix.
- Explanations are on request: click **Explain** on a fix. Checks are faster because the reason is no longer written for every fix.
- "Suggest clearer sentences" (blue lines) is now a setting, off by default, so Inkwell marks mistakes only unless you ask for more.
- Check speed is a simple choice: Fast, Balanced or Relaxed.
- Local models under about 1.5 GB (such as Llama 3.2 1B) no longer check grammar, because they invent mistakes. They still do next-word suggestions, and Inkwell tells you to pick a larger model.

### Fixed

- Chromium browsers (Chrome, Brave, Edge, Arc, Vivaldi, Opera) no longer animate slowly with window managers such as Rectangle while Inkwell runs: the accessibility mode Inkwell needs is on only while the browser is in front.

### Added

- **Suggestions that know what you're replying to.** With "Use the conversation on screen" on (off by default), next-word suggestions read the text shown in the same window, such as the message above your reply.
- **Choose your keys and length.** Pick what Tab and → accept (everything, one word or nothing), and the longest suggestion: 1, 2, 4, 7, 10 or 15 words. The gray text shows the key that accepts it.
- **Spelling fix as a suggestion.** After a misspelled word and a space, the suggestion is its right spelling; Tab swaps it in.
- **Instructions per app** in Settings → Apps & Websites (•••), used for rewrites and for suggestions with a cloud or Apple model.
- **Pause suggestions only** for 15 minutes or 1 hour from the menu bar.
- **Editor window** (⌃⌥ Space, or "Open the editor" in the menu): check and fix text from apps where Inkwell can't show its lines. It opens with your selection or the whole field; ⌘↩ puts the result back, ⇧⌘↩ copies it.
- **Alternatives.** Select a word or short phrase, press ⌥ Space and choose Alternatives to pick another way to say it.
- **Refresh and Discard** in the Improve panel: try again for a different version, or close without changing your text.
- **Per-app switches** for grammar and for next-word suggestions (Settings → Apps & Websites → •••), so one can be off while the other stays on.
- **Fix history** (off by default): the fixes you accept, with a few words around them, encrypted on your Mac. Search it, filter by topic, and choose to keep entries for 7 days, 30 days or without limit.
- **Practice** from your own mistakes: "which is right?" questions made from your history.
- **Stats by topic:** Grammar, Spelling & punctuation, Sentence structure, Wording & clarity, Other.
- **Learn how I write** (off by default): Inkwell remembers sentences you finish, encrypted on your Mac, so suggestions sound like you. Turning it off forgets them.
- **Snippets:** type a short code such as `;sig` and Tab swaps in your saved text.
- **File path completion** after `~/` or `/`, and **clipboard context** for suggestions (both off by default).
- **Your instructions** for every app (Settings → Writing), used by checks, rewrites and suggestions.
- **A model for each task:** with more than one local model downloaded, pick one for suggestions and one for rewrites.
- **Read aloud** in the Improve panel and the editor.
- **Export and import settings** to move them to another Mac (API keys are not included).
- The download opens in a window that shows where to drag Inkwell.
- **Another accept key** for suggestions: Left Shift, Option or Control (tapped on their own), Return, Space or a custom shortcut, one word per press.
- **Explain in** any language: explanations can use a different language from the one you write in.
- **Websites** get their own row in Settings → Apps & Websites, with instructions per website and a switch to turn Inkwell off there.
- **Learn from what I write here:** a switch per app and per website for the writing memory.
- **Pause suggestions until I resume,** an **All time** range in the stats, and switches to hide built-in actions from the Improve panel.
- **My other language:** type a word in your other language mid-sentence and Inkwell offers it in the language you're writing ("pass me the cuchara" → spoon). Tab swaps it in.
- **Run suggestions on a local model** while a cloud or Apple AI does the checks and rewrites: faster, and what you type as you go stays on your Mac.
- **A model for explanations** as well as for suggestions and for rewrites and alternatives.
- **Sort with AI** in the fix history: your AI puts rewordings and rewrites into the right topic. The stats also show how many accepted changes were to wording that was already correct.
- **Inkwell button in text fields** (off by default, Settings → General): a small button in the corner of the field you're typing in, to rewrite, translate, open the editor or pause with a click. Hide it per app from its menu.
- **41 languages in 63 regional varieties** (up from 19), including Swiss and Austrian German, Canadian French, Mexican Spanish, Chinese, Japanese, Korean, Arabic, Hebrew and Hindi. Chinese, Japanese and Thai changes are found character by character.
- **Quoted email text is skipped.** In a reply, Inkwell checks what you wrote, not the message below "On … wrote:", a forwarded-message line, an Outlook header block or ">" lines.
- `--evaltest MODEL_ID` scores the grammar engine on 90 sentences with known answers, and next-word suggestions on 26 cases.

## [0.2.0] - 2026-11-23

### Added

- **Automatic updates** with [Sparkle](https://sparkle-project.org): Inkwell checks once a day and asks before installing; Settings → General has Check for Updates… and a switch for automatic checks. Updates are signed and verified, and settings and the Accessibility permission are kept.
- The app now lists its copyright and category (Productivity).

## [0.1.1] - 2026-11-23

### Fixed

- The diagnostic log no longer records flagged words; logs from 0.1.0 are deleted on first launch.
- Idle CPU use drops from about 6% to under 1% (state that didn't change no longer redraws every view four times a second).
- VoiceOver names every switch and button in the menu bar panel, the Improve panel and the suggestion card, and skips decorative icons.

### Added

- A warning when the Improve shortcut is taken, or when an app that often uses ⌥ Space (Alfred, ChatGPT, Raycast, Claude) is running, with a quick way to pick another; Inkwell takes the shortcut back if the other app quits.
- Onboarding mentions Tab suggestions and offers "Open Inkwell when I log in" (on by default, easy to untick).
- README: what to do when the menu bar icon is hidden by the notch, and how to uninstall.

## [0.1.0] - 2026-11-22

### Added

- **Checks in every app.** Spelling, grammar, punctuation, capitalization, clearer sentences and an optional tone check in Mail, Slack, Notes, browsers, Google Docs, Notion and most other Mac apps, through the Accessibility API.
- **Suggestion card.** Hover an underline for the fix, the reason and the words around it. Accept, Ignore, Fix all, Undo, Add to dictionary, always ignore a suggestion, stop a kind of check, or turn Inkwell off for the app or website.
- **Instant offline checks.** Doubled words, a/an by sound, commonly confused words (its/it's, then/than, your/you're, could of), a lowercase "I", spacing around punctuation, a missing full stop or capital, commas after introductory words, and wordy phrases.
- **Improve selected text.** Select text, press ⌥ Space and ask for any change. Quick actions (Fix grammar, Shorter, Longer, Simpler, Friendlier, Professional, Confident), Translate, Draft a reply, your own saved prompts, and writing new text at the cursor.
- **Next-word suggestions.** Gray text after the cursor: Tab accepts, → takes one word, Esc dismisses. A word, a phrase or the rest of the sentence. Local models continue your text directly and keep only words they're sure of; macOS predictive text finishes half-typed words instantly.
- **Tones and languages.** Seven built-in tones, your own tones, a tone per app, 19 languages with automatic detection.
- **Choice of AI.** Free local models from Hugging Face (Gemma 4, Qwen 3.5, Llama 3.x or any GGUF) run by the bundled llama.cpp, with a recommendation for your Mac; Apple's on-device model on macOS 26; or your own key for Anthropic, OpenAI, Google Gemini, OpenRouter or Ollama. Keys are kept in the Keychain.
- **Menu bar panel.** On/off everywhere, pause, off for the current app or website, the tone there, default tone and language, and today's words, fixes and rewrites.
- **Writing stats.** Words, fixes, rewrites, accept rate, common mistakes and apps for today, 7 or 30 days. Counts only, stored on your Mac.
- **Custom shortcut** for Improve selected text, with ⌥ Space as the default.
- **Privacy defaults.** Password fields are never read; password managers and terminals are off by default; no analytics. Accepting a fix types the text instead of using the clipboard, and any paste is marked so clipboard managers skip it.
- Settings show in the Dock and ⌘Tab while open; the version is shown in Settings → General → About.

[Unreleased]: https://github.com/jaiedsabid/Emend/compare/v0.4.0...HEAD
[0.4.0]: https://github.com/jaiedsabid/Emend/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/jaiedsabid/Emend/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/jaiedsabid/Emend/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/jaiedsabid/Emend/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/jaiedsabid/Emend/releases/tag/v0.1.0
