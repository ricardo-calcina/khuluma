import Foundation
import KhulumaCore
import Testing
@testable import KhulumaLab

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
