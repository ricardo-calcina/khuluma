import KhulumaCore
import Testing

struct VoiceEditingTests {
  @Test(arguments: [
    ("Make it blue. Scratch that. Make it green.", "Make it green."),
    ("Keep the header. Remove the footer. Scratch that.", "Keep the header."),
    ("Keep this! Bad choice? DELETE the LAST sentence! Better.", "Keep this! Better."),
    ("Wrong answer. Scratch that", ""),
    ("Wrong answer. Delete the last sentence.", ""),
    ("Go 👋. Très bien. Scratch\tthat. À demain!", "Go 👋. À demain!"),
    ("Keep this.\nMake it red. Scratch that. Make it blue.", "Keep this.\nMake it blue."),
    ("First. Second. Scratch that. Third. Scratch that. Fourth.", "First. Fourth."),
    ("First. Second. Scratch that. Scratch that.", "First. Scratch that."),
    ("Don't keep this. Scratch that. We'll see.", "We'll see."),
  ])
  func explicitCommands(_ input: String, _ expected: String) {
    #expect(VoiceEditing.apply(input) == expected)
  }

  @Test(arguments: [
    "", "Scratch that.", "Delete the last sentence.", "Start over.",
    "Do it, scratch that, try this.", "Change this. Scratch that?",
    "Keep it. Don't scratch that.", "Keep it. Never delete the last sentence.",
    "Keep it. Scratch that idea.", "Keep it. Delete the last sentence if necessary.",
    "What does scratch that mean?", "Say “scratch that” to undo.",
    "Keep it. “Scratch that.”", "He said “First. Second. Scratch that. Third.”",
    "Keep it. \"Delete the last sentence.\"", "Keep it. `Scratch that.`",
    "Try Dr. Smith. Scratch that.", "Look at the U.S. Scratch that.",
    "Save v1.2. Scratch that.", "Keep this... Scratch that.", "Keep this!\nScratch that.",
    "Review this: Scratch that.", "Keep this\nNo punctuation. Scratch that.",
    "  Unchanged  text.  ",
  ])
  func ambiguousSpeechIsLiteral(_ input: String) {
    #expect(VoiceEditing.apply(input) == input)
  }

  @Test func longTakesOnlyLoseTheLastShortSentence() {
    let prefix = String(repeating: "Keep all of this. ", count: 500)
    #expect(VoiceEditing.apply(prefix + "Wrong. Scratch that. Right.") == prefix + "Right.")
    let uncertain = String(repeating: "without punctuation ", count: 100) + "stop. Scratch that."
    #expect(VoiceEditing.apply(uncertain) == uncertain)
  }
}
