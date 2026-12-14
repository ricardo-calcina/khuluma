import Foundation
import Testing
@testable import KhulumaCore

@Suite struct ParakeetRestartsTests {
  @Test func narrowEditsPreserveEmphasisAndLiteralText() {
    let literal = [
      "That that was his plan was obvious.", "They had had a long day.", "What it is is clear.",
      "I mean what I said.", "I think I think differently.", "I said no, no, no!",
      "I really, really need that.", "Never, never do that again.", "No, no, don't send it.",
      "Do not, do not merge this.", "I shouldn't, I shouldn't be there.",
      "I will not, I will not go.",
      "We can. We can do better.", "You, you!", "We, we.", "I. I can confirm.",
      "I want to stop, I want to stop now.", "Tuesday, actually, Thursday.",
      "Send it. Dictation undo.",
      "We were listening to The The yesterday.", "Please play The The again.",
      "I, I think we should wait.\nNew line.", "‘I, I am here’ is a quote.",
      "He said, \"I, I know.\"", "`I, I think`", "I, I use GitHub.com/a.",
      "iOS is ready for testing.", "eBay has a new logo.", "git push origin main.",
      "the_file is right here.", "the.first = the.the", "we need to visit https://example.com.",
      "the meeting starts at 10:30.", "the quick", "the lights are on", "I, I use me@example.com.",
      "Please send £5.50 tomorrow.", "Version 1.2.3 is already installed.",
      "theCamelCase is not a word.",
      "We, we’re going to stop.", "Go, go, go.", "Very very good.", "100 100 300", "I’m, I’m fine.",
      String(repeating: "We, we need this. ", count: 1000),
    ]
    let changed = [
      "I, I think it's ready.": "I think it's ready.",
      "We, we should not delete this.": "We should not delete this.",
      "Could you, could you wait?": "Could you wait?",
      "Is there, is there a fix?": "Is there a fix?",
      "I want to- I want to go.": "I want to go.",
      "the first build is ready.": "The first build is ready.",
      "Please show the the logs.": "Please show the logs.",
      "I, I see it. We, we need more time.": "I see it. We need more time.",
      "I, I, I heard it.": "I heard it.",
    ]
    for input in literal { #expect(input == ParakeetRestarts.apply(input)) }
    for (input, expected) in changed {
      #expect(expected == ParakeetRestarts.apply(input))
      #expect(expected == ParakeetRestarts.apply(expected))
    }
  }

  private func dictate(_ input: String, provider: String = "parakeet", language: String = "en",
                       developer: Bool = false, clean: Bool = true, smart: Bool = false,
                       enabled: Bool = true, directory: String = "/nonexistent-khuluma-vocabulary") -> TakeRecord {
    var settings = CleanupSettings(configDir: directory, clean: clean ? "1" : "0", repeatsLevel: "3")
    settings.parakeetRestarts = enabled ? "1" : nil
    settings.smartCleanup = smart ? "1" : nil
    let transcription = TranscriptionSettings(socketPath: "", modelPath: nil, language: language, provider: provider)
    var record = TakeRecord(takeId: "test", status: "ok", delivered: false)
    let result = TextPipeline(settings: settings).processDictation(
      transcript: input, voiceEditing: true, record: &record, transcription: transcription, developerMode: developer)
    if case .text(let raw, let text) = result.outcome {
      #expect(raw == record.rawText)
      #expect(text == record.text)
    }
    return record
  }

  @Test func onlyEnabledEnglishParakeetProseChanges() {
    let input = "I, I think we should wait."
    let record = dictate(input)
    #expect(record.text == "I think we should wait.")
    #expect(record.rawText == input)
    #expect(dictate(input, enabled: false).text == input)
    #expect(dictate(input, provider: "cohere").text == input)
    #expect(dictate(input, provider: "elevenlabs").text == input)
    #expect(dictate(input, language: "fr").text == input)
    #expect(dictate(input, language: "auto").text == input)
    #expect(dictate(input, developer: true).text == input)
    #expect(dictate(input, clean: false).text == input)
    #expect(dictate(input, smart: true).text == input)
    let snippet = DictationOutput(heard: input, local: record.text, developerMode: false,
                                  snippet: { $0 == input ? "We, we ship." : nil }, hints: { $0 })
    #expect(snippet.text == "We, we ship.")
    #expect(!snippet.allowsAutoSend)
  }

  @Test func commandsAndVocabularyComeFirst() throws {
    let original = "I, I agree. Dictation undo."
    let cleared = dictate(original)
    #expect(cleared.status == "voice_cleared")
    #expect(cleared.rawText == original)
    #expect(cleared.text.isEmpty)
    let root = try SettingsTests.Root()
    defer { root.cleanup() }
    let sheet = VocabularySheet(fillers: ["um"], brands: [.init(heard: "project", write: "the the project")], words: [])
    try JSONEncoder().encode(sheet).write(to: root.url.appendingPathComponent("vocabulary.json"))
    #expect(dictate("Open project today.", directory: root.path).text == "Open the the project today.")
    #expect(dictate("Um, please send the update.", directory: root.path).text == "Please send the update.")
    #expect(ParakeetRestarts.apply("just the right word.", protectedTerms: ["just"]) == "just the right word.")
  }

  @Test func defaultsOffAndSavesIndependently() throws {
    let root = try SettingsTests.Root()
    defer { root.cleanup() }
    let store = SettingsStore(folder: root.url.appendingPathComponent("app"))
    let absent = try SettingsStore.decode(Data(#"{"schema_version":1}"#.utf8))
    #expect(!absent.cleanup.parakeetRestarts)
    _ = try store.set("clean.repeats_level", value: "3")
    _ = try store.set("clean.parakeet_restarts", value: "true")
    let app = store.load().settings
    #expect(app.cleanup.repeatsLevel == 3)
    #expect(!app.cleanup.smartCleanup)
    #expect(CleanupSettings(app: app, configDir: root.path).parakeetRestarts == "1")
    _ = try store.set("clean.parakeet_restarts", value: "false")
    #expect(!store.load().settings.cleanup.parakeetRestarts)
  }
}
