import Testing
@testable import KhulumaCore

@Suite struct DeveloperFormattingTests {
  @Test(arguments: [
    ("Camel case user profile.", "userProfile"),
    ("camelCase API key", "apiKey"),
    ("Snake case user ID", "user_id"),
    ("Pascal case build 2 status", "Build2Status"),
    ("KEBAB CASE Last Login.", "last-login"),
    ("package dot JSON.", "package.json"),
    ("AppDelegate dot Swift", "AppDelegate.swift"),
    ("dot gitignore", ".gitignore"),
    ("src slash app dot js", "src/app.js"),
    ("dot slash tools slash build dash app dot sh", "./tools/build-app.sh"),
    ("slash Users slash Dev slash project", "/Users/Dev/project"),
    ("Git status.", "git status"),
    ("PNPM run dev.", "pnpm run dev"),
    ("Swift test double dash verbose", "swift test --verbose"),
    ("Double dash dry run", "--dry-run"),
    ("Dash v.", "-v"),
    ("Git log double dash one line dash p", "git log --oneline -p"),
    ("Git status double dash short.", "git status --short"),
    ("  Git diff.\r\n\tSnake case item ID.  \n\nThanks!", "  git diff\r\n\titem_id  \n\nThanks!"),
  ])
  func formatsWholeLines(_ input: String, _ expected: String) {
    let output = DeveloperFormatting.apply(input)
    #expect(output == expected)
    #expect(DeveloperFormatting.apply(output) == output)
  }

  @Test(arguments: [
    "", "   ", "Please use camel case user profile.", "Camel case is useful.",
    "Snake case or camel case", "Kebab case", "camel case 1 user", "Git status looks good.",
    "Git push?", "Git status double dash", "dash across the room", "double dash dry run today",
    "Run git status.", "src/app.js", "read slash write", "blue dot", "dot dot dot",
    "I like package dot json.", "src slash slash file dot js", "Git status. Then push.",
    "git status && echo hello", "Camel case\nuser ID", "🐈 tab slash app dot js",
  ])
  func leavesProseAndIncompleteCommandsAlone(_ input: String) {
    #expect(DeveloperFormatting.apply(input) == input)
  }
}
