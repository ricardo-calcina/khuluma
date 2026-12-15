import Foundation
import KhulumaCore
import Testing

struct GameSoundsTests {
  @Test func threeSoundsWithDuplicateNames() throws {
    var samples = [Float](repeating: 0, count: 48000)
    var words = [PromptComparison.TimedWord]()
    for (i, name) in ["Jump", "Land", "Jump"].enumerated() {
      let start = i * 1000
      words.append(.init(text: name, startMs: start, endMs: start + (i == 2 ? 620 : 200)))
      for j in 0..<3200 {
        samples[start * 16 + j] = 0.75
        samples[(start + 480) * 16 + j] = 0.25
      }
    }
    var game = GameSounds("Jump, land, jump!", words: words, audio: samples)
    #expect(game.clips.map(\.name) == ["jump", "land", "jump-2"])
    #expect(game.prompt == "Jump [jump.wav], land [land.wav], jump [jump-2.wav]!")
    #expect(game.clips.map(\.span) == [440..<740,1440..<1740,2440..<2740])
    let first = try #require(game.clips.first)
    let changed0 = game.rename(first.id, to: "land")
    #expect(!changed0)
    let changed1 = game.rename(first.id, to: "../foo")
    #expect(!changed1)
    let changed2 = game.rename(first.id, to: "boing")
    #expect(changed2)
    #expect(game.prompt.hasPrefix("Jump [boing.wav]"))
    let output = try game.export(audio: samples, to: FileManager.default.temporaryDirectory)
    defer { try? FileManager.default.trashItem(at: output, resultingItemURL: nil) }
    #expect(try String(contentsOf: output.appendingPathComponent("Prompt.txt"), encoding: .utf8) == game.prompt)
    let data = try Data(contentsOf: output.appendingPathComponent("boing.wav"))
    #expect(data == WAVEncoder.encode(samples: Array(samples[(440*16)..<(740*16)])))
    game.remove(game.clips[0])
    #expect(!game.prompt.contains("boing"))
    #expect(game.problem == nil)
  }

  @Test func nanoUsesOnlyUnambiguousPairsAndAllowsManualMarks() {
    var audio = [Float](repeating: 0, count: 32_000)
    for start in [0, 480, 1_000, 1_480] {
      for i in 0..<3200 { audio[start * 16 + i] = 0.2 }
    }
    let nano = GameSounds(pass: .init(text: "Jump, land."), audio: audio, marks: [])
    #expect(nano.clips.map(\.name) == ["jump", "land"])
    #expect(nano.clips.map(\.span) == [440..<740, 1440..<1740])
    #expect(nano.prompt == "Jump [jump.wav], land [land.wav].")
    let ambiguous = GameSounds(pass: .init(text: "Jump now."), audio: audio, marks: [])
    #expect(ambiguous.clips.isEmpty)
    let marked = GameSounds(pass: .init(text: "Jump now."), audio: audio, marks: [444..<777])
    #expect(marked.clips.map(\.span) == [444..<777])
    #expect(marked.prompt == "Jump now. [sound.wav]")
    var silent = GameSounds(pass: .init(text: ""), audio: audio, marks: [340..<710])
    #expect(silent.problem != nil)
    silent.prompt = "Make it go [sound.wav]."
    #expect(silent.problem == nil)
  }

  @Test func parakeetUsesWordTimingsWhenThereIsMoreSpeechThanCues() {
    var audio = [Float](repeating: 0, count: 32_000)
    for start in [0, 500, 1300] {
      for i in 0..<3200 { audio[start * 16 + i] = 0.2 }
    }
    let game = GameSounds(pass: .init(text: "Hit now", wordSpansMs: [[0, 180], [1_300, 1_500]]),
                          audio: audio, marks: [])
    #expect(game.clips.map(\.span) == [460..<760])
    let corrupt = GameSounds(pass: .init(text: "Hit now", wordSpansMs: [[-1, 50], [0, 180]]),
                             audio: audio, marks: [])
    #expect(corrupt.clips.isEmpty)
  }

  @Test func marksOverrideSilenceDetection() {
    let game = GameSounds("Move then stop", words: [
      .init(text: "Move", startMs: 0, endMs: 210),
      .init(text: "then", startMs: 400, endMs: 500),
      .init(text: "stop", startMs: 530, endMs: 620)
    ], audio: Array(repeating: 0.1, count: 16000), marks: [220..<390, 650..<990])
    #expect(game.prompt == "Move [sound.wav] then stop [sound-2.wav]")
    #expect(game.clips.map(\.span) == [220..<390, 650..<990])
  }

  @Test func manualCutRequiresMatchingReference() {
    let samples = [Float](repeating: 0, count: 16000)
    var game = GameSounds("Make it sound like", words: [.init(text: "like", startMs: 0, endMs: 100)], audio: samples)
    #expect(game.clips.isEmpty)
    let clip = game.add(0..<450)
    #expect(game.problem == nil)
    game.prompt += " [unknown.wav]"
    #expect(game.problem != nil)
    game.prompt = "Missing"
    #expect(game.problem != nil)
    game.remove(clip)
    #expect(game.problem != nil)
    #expect(!GameSounds.valid("test\n"))
  }
}
