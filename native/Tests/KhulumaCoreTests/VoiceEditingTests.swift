import KhulumaCore
import Testing

struct VoiceEditingTests {
  @Test(arguments: [
    ("Make it blue. Dictation undo. Make it green.", "Make it green."),
    ("Keep the header. Remove the footer. Dictation undo.", "Keep the header."),
    ("Keep this! Bad choice? DICTATION UNDO! Better.", "Keep this! Better."),
    ("Wrong answer. Dictation undo", ""),
    ("Wrong answer. Dictation undo.", ""),
    ("Go 👋. Très bien. Dictation\tundo. À demain!", "Go 👋. À demain!"),
    ("Keep this.\nMake it red. Dictation undo. Make it blue.", "Keep this.\nMake it blue."),
    ("First. Second. Dictation undo. Third. Dictation undo. Fourth.", "First. Fourth."),
    ("First. Second. Dictation undo. Dictation undo.", "First. Dictation undo."),
    ("Don't keep this. Dictation undo. We'll see.", "We'll see."),
  ])
  func explicitCommands(_ input: String, _ expected: String) {
    #expect(VoiceEditing.apply(input) == expected)
  }

  @Test(arguments: [
    "", "Dictation undo.", "Start over.", "Keep this. Scratch that.", "Keep this. Delete the last sentence.",
    "Explain what scratch that means.", "Make it red, or rather, make it blue.",
    "Do it, dictation undo, try this.", "Change this. Dictation undo?",
    "Keep it. Don't dictation undo.", "Keep it. Never dictation undo.",
    "Keep it. Dictation undo idea.", "Keep it. Dictation undo if necessary.",
    "What does dictation undo mean?", "Say “dictation undo” to undo.",
    "Keep it. “Dictation undo.”", "He said “First. Second. Dictation undo. Third.”",
    "Keep it. \"Dictation undo.\"", "Keep it. `Dictation undo.`",
    "Try Dr. Smith. Dictation undo.", "Look at the U.S. Dictation undo.",
    "Save v1.2. Dictation undo.", "Keep this... Dictation undo.", "Keep this!\nDictation undo.",
    "Review this: Dictation undo.", "Keep this\nNo punctuation. Dictation undo.",
    "  Unchanged  text.  ",
  ])
  func ambiguousSpeechIsLiteral(_ input: String) {
    #expect(VoiceEditing.apply(input) == input)
  }

  @Test func longTakesOnlyLoseTheLastShortSentence() {
    let prefix = String(repeating: "Keep all of this. ", count: 500)
    #expect(VoiceEditing.apply(prefix + "Wrong. Dictation undo. Right.") == prefix + "Right.")
    let uncertain = String(repeating: "without punctuation ", count: 100) + "stop. Dictation undo."
    #expect(VoiceEditing.apply(uncertain) == uncertain)
  }
}
