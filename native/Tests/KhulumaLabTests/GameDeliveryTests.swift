import AppKit
import Testing
import KhulumaCore
@testable import KhulumaAudioLab

@MainActor
struct GameDeliveryTests {
  final class Box: GameDelivery.Target {
    let board = NSPasteboard.withUniqueName()
    var text = ""
    var files = [URL]()
    var sent = 0
    var pasted = 0
    var mode = "ok"
    var textPastes = 0
    var afterFiles = 0
    var attachedAt: ContinuousClock.Instant?
    var delay: Duration?

    func read() throws -> GameDelivery.Snapshot {
      if mode == "focus", pasted > 0 { throw GameDelivery.Failure.target }
      if !files.isEmpty {
        afterFiles += 1
        if afterFiles == 2 {
          if mode == "lateFocus" { throw GameDelivery.Failure.target }
          if mode == "lateEdit" { text += "?" }
          if mode == "lateRemoval" { files = [] }
          if mode == "lateClipboard" { board.clearContents(); board.setString("new", forType: .string) }
        }
      }
      return .init(text: text, names: files.map(\.lastPathComponent), pending: mode == "pending" && !files.isEmpty,
                   ready: mode != "busy")
    }

    func paste() throws {
      pasted += 1
      if board.types?.contains(.fileURL) != true {
        textPastes += 1
        text = board.string(forType: .string) ?? ""
      } else {
        attachedAt = .now
        files = board.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        if mode == "duplicate" { files += files }
        if mode == "missing" { files = [] }
        if mode == "extra" { files.append(URL(fileURLWithPath: "/extra.wav")) }
        if mode == "edit" { text += " edited" }
      }
      if mode == "clipboard" { board.clearContents(); board.setString("new", forType: .string) }
    }

    func send() throws {
      delay = attachedAt?.duration(to: .now)
      sent += 1
      if mode == "unknown" { throw GameDelivery.Failure.uncertain }
    }
  }

  @Test(arguments: [true, false])
  func multiFileDelivery(_ submit: Bool) async throws {
    let box = Box()
    defer { box.board.releaseGlobally() }
    let audio = [Float](repeating: 0.3, count: 16000)
    var game = GameSounds("Jump then land", words: [], audio: audio)
    _ = game.add(10..<300, base: "jump", at: game.prompt.endIndex)
    _ = game.add(400..<700, base: "land", at: game.prompt.endIndex)
    let folder = try game.export(audio: audio, to: FileManager.default.temporaryDirectory, includePrompt: false)
    defer { try? FileManager.default.trashItem(at: folder, resultingItemURL: nil) }
    let urls = game.clips.map { folder.appendingPathComponent($0.name + ".wav") }
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    try await GameDelivery.deliver(prompt: game.prompt, urls: urls, to: box, autoSend: submit, board: box.board)
    #expect(box.pasted == 2)
    #expect(box.text == game.prompt)
    #expect(box.files == urls)
    #expect(box.sent == (submit ? 1 : 0))
  }

  @Test(arguments: [true, false])
  func wholeFileAndNoText(_ submit: Bool) async throws {
    let box = Box()
    defer { box.board.releaseGlobally() }
    // Deliberately shorter than one second, with silence and a fractional millisecond.
    var samples = [Float](repeating: 0, count: 5_479)
    samples[0] = -0.375
    samples[samples.count - 1] = 0.625
    let attachment = AudioExperiment.whole.prepare(samples: samples, marks: [20..<100]) {
      Issue.record("Whole WAV called the recogniser")
      return .init(text: "Should not appear")
    }
    #expect(attachment.prompt == nil)
    let urls = try attachment.export(samples: samples, to: FileManager.default.temporaryDirectory)
    let url = try #require(urls.first)
    let directory = url.deletingLastPathComponent()
    defer { try? FileManager.default.trashItem(at: directory, resultingItemURL: nil) }
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == [url.lastPathComponent])
    #expect(try Data(contentsOf: url) == WAVEncoder.encode(samples: samples))
    try await GameDelivery.deliver(prompt: attachment.prompt, urls: urls, to: box, autoSend: submit, board: box.board)
    #expect(box.textPastes == 0)
    #expect(box.pasted == 1)
    #expect(box.files == [url])
    #expect(box.sent == (submit ? 1 : 0))
    #expect(box.board.string(forType: .fileURL) == nil)
    if submit { #expect(try #require(box.delay) >= .milliseconds(300)) }
  }

  @Test func gameWithoutATranscriptNeverFallsThroughToWholeAudio() {
    let samples = [Float](repeating: 0, count: 16_000)
    let attachment = AudioExperiment.game.prepare(samples: samples, marks: [0..<300]) { .init(text: "") }
    #expect(attachment.prompt != nil)
    #expect(throws: (any Error).self) {
      try attachment.export(samples: samples, to: FileManager.default.temporaryDirectory)
    }
  }

  @Test func cancellationStopsThePendingSend() async throws {
    let box = Box()
    defer { box.board.releaseGlobally() }
    let task = Task {
      try await GameDelivery.deliver(prompt: nil, urls: [URL(fileURLWithPath: "/test.wav")],
                                     to: box, autoSend: true, board: box.board)
    }
    for _ in 0..<100 where box.pasted == 0 { try await Task.sleep(for: .milliseconds(5)) }
    #expect(box.pasted == 1)
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(box.sent == 0)
  }

  @Test(arguments: ["draft", "priorFile", "focus", "clipboard", "missing", "extra", "duplicate", "edit", "pending",
                    "busy", "unknown", "lateFocus", "lateEdit", "lateRemoval", "lateClipboard"], [true, false])
  func failClosed(_ mode: String, _ fileOnly: Bool) async {
    let box = Box()
    defer { box.board.releaseGlobally() }
    box.mode = mode
    if mode == "draft" { box.text = "existing draft" }
    if mode == "priorFile" { box.files = [URL(fileURLWithPath: "/old.wav")] }
    do {
      try await GameDelivery.deliver(prompt: fileOnly ? nil : "Jump [jump.wav]", urls: [URL(fileURLWithPath: "/jump.wav")],
                                     to: box, autoSend: true, board: box.board, attempts: 1)
      Issue.record("Expected delivery to stop")
    } catch {
      #expect(box.sent == (mode == "unknown" ? 1 : 0))
      if mode == "draft" || mode == "priorFile" { #expect(box.pasted == 0) }
      if mode == "clipboard" || mode == "lateClipboard" { #expect(box.board.string(forType: .string) == "new") }
    }
  }
}
