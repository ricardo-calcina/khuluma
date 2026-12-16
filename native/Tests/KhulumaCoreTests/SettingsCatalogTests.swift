import Foundation
import Testing
@testable import KhulumaCore

/// `SettingTopic.all` is kept by hand beside the Settings views. These tests
/// read the view sources so the catalog cannot drift from what the window
/// shows. A page's views live in the files whose names contain the page
/// title (`SettingsView+Recording.swift`, `SnippetsSettingsView.swift`).
@Suite struct SettingsCatalogTests {
  static let folder = CleanupParity.repoRoot.appendingPathComponent("native/Sources/Khuluma/Settings")

  /// Rows that report status, warn or link to another page: not settings.
  static let unlisted: Set<String> = [
    "General/Needs approval",
    "Transcription/Scribe needs an ElevenLabs key.",
    "Paste & send/No app rules",
  ]

  struct Sources {
    let files: [String: String]
    let pages: [String]

    init() throws {
      let names = try FileManager.default.contentsOfDirectory(atPath: SettingsCatalogTests.folder.path)
        .filter { $0.hasSuffix(".swift") }
      var files: [String: String] = [:]
      for name in names {
        files[name] = try String(contentsOf: SettingsCatalogTests.folder.appendingPathComponent(name), encoding: .utf8)
      }
      self.files = files
      // The sidebar's titles, from `SettingsPage.title`.
      let all = files.values.joined(separator: "\n")
      let start = try #require(all.range(of: "enum SettingsPage"))
      let titleStart = try #require(all.range(of: "var title: String {", range: start.upperBound..<all.endIndex))
      let titleEnd = try #require(all.range(of: "var symbol", range: titleStart.upperBound..<all.endIndex))
      pages = SettingsCatalogTests.matches(#"case \.\w+: "([^"]+)""#, in: String(all[titleStart.upperBound..<titleEnd.lowerBound]))
    }

    func pageFiles(_ page: String) -> [String] { files.keys.filter { $0.contains(page == "Paste & send" ? "Delivery" : page) }.sorted() }
    func text(_ page: String) -> String { pageFiles(page).compactMap { files[$0] }.joined(separator: "\n") }
  }

  static func matches(_ pattern: String, in text: String) -> [String] {
    let regex = try! NSRegularExpression(pattern: pattern)
    return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
      Range($0.range(at: 1), in: text).map { String(text[$0]) }
    }
  }

  /// The string literal passed first to `call`, wherever it is called with one.
  static func literals(_ call: String, in text: String) -> [String] {
    matches(#"(?<![\w.])"# + call + #"\(\s*"([^"\\]*)""#, in: text)
  }

  @Test func cleanupSearchOpensThePreset() {
    #expect(SettingTopic.find("Remove fillers and repeats").first?.key == "cleanup.level")
    #expect(!SettingTopic.find("cleanup.enabled").contains { $0.key == "cleanup.enabled" })
  }

  @Test func commonSearchesOpenTheirIntendedControls() {
    for (query, title) in [("autosend", "Auto-send"), ("paste only", "Paste without sending"),
                           ("API key", "ElevenLabs key"), ("logs", "Log"), ("sound", "Play sounds"),
                           ("keyboard shortcut", "Dictation shortcut"), ("brands", "Manage Vocabulary"),
                           ("saved recordings", "Keep audio for"), ("window colour", "Window theme"),
                           ("holiday themes", "Automatic holiday scenes"), ("privacy", "Keep audio for")] {
      #expect(SettingTopic.find(query).first?.title == title, "Wrong match for \(query)")
    }
  }

  @Test func groupedDestinations() {
    for (query, page) in [("Border colour", "Indicator"), ("Window theme", "Theme"),
                          ("Scratchpad", "Experimental"), ("Developer mode", "Experimental"),
                          ("Auto-send", "Paste & send"), ("Delivery", "Paste & send"),
                          ("Advanced", "Diagnostics"), ("Cloud", "Transcription"),
                          ("Typing speed", "General"), ("Learn from corrections", "Text")] {
      #expect(SettingTopic.find(query).first?.page == page, "Wrong destination for \(query)")
    }
  }

  @Test func pagesMatchTheSidebar() throws {
    let sources = try Sources()
    #expect(!sources.pages.isEmpty)
    #expect(Set(SettingTopic.find("").map(\.page)) == Set(sources.pages))
    for page in sources.pages {
      #expect(!sources.pageFiles(page).isEmpty, "No file in Settings/ names the \(page) page")
    }
  }

  @Test func everyWindowResultIsOnItsPage() throws {
    let sources = try Sources()
    for item in SettingTopic.find("") {
      let text = sources.text(item.page)
      let location = "\(item.page) page (\(sources.pageFiles(item.page).joined(separator: ", ")))"
      #expect(text.contains("\"\(item.card)\""), "Card \"\(item.card)\" is not on the \(location)")
      #expect(text.contains("\"\(item.title)\""), "Title \"\(item.title)\" is not on the \(location)")
      if let disclosure = item.disclosure {
        #expect(Self.literals("details", in: text).contains(disclosure),
                "Disclosure \"\(disclosure)\" is not on the \(location)")
      }
    }
  }

  @Test func everyLabelledRowCardAndDisclosureIsListed() throws {
    let sources = try Sources()
    var rowsOnPages = 0
    for page in sources.pages {
      let text = sources.text(page)
      let topics = SettingTopic.find("").filter { $0.page == page }
      for card in Self.literals("SettingsCard", in: text) {
        #expect(topics.contains { $0.card == card }, "Card \"\(card)\" on \(page) has no catalog entry")
      }
      for disclosure in Self.literals("details", in: text) {
        #expect(topics.contains { $0.disclosure == disclosure },
                "Disclosure \"\(disclosure)\" on \(page) has no catalog entry")
      }
      for title in Self.literals("SettingsRow", in: text) where !title.isEmpty {
        rowsOnPages += 1
        #expect(topics.contains { $0.title == title } || Self.unlisted.contains(page + "/" + title),
                "Row \"\(title)\" on \(page) has no catalog entry")
      }
    }
    // Every labelled row, card and disclosure in Settings/ belongs to a page,
    // so none escapes the check above.
    let all = sources.files.values.joined(separator: "\n")
    let everywhere = ["SettingsRow", "SettingsCard", "details"]
      .flatMap { Self.literals($0, in: all) }.filter { !$0.isEmpty }.count
    let onPages = sources.pages.map { page in
      ["SettingsRow", "SettingsCard", "details"]
        .flatMap { Self.literals($0, in: sources.text(page)) }.filter { !$0.isEmpty }.count
    }.reduce(0, +)
    #expect(rowsOnPages > 40)
    #expect(everywhere == onPages, "A labelled row, card or disclosure sits outside the page files")
    for entry in Self.unlisted {
      let parts = entry.split(separator: "/", maxSplits: 1).map(String.init)
      #expect(Self.literals("SettingsRow", in: sources.text(parts[0])).contains(parts[1]),
              "\(entry) is no longer a row: drop it from unlisted")
    }
  }
}
