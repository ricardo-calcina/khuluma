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

    func read() throws -> GameDelivery.Snapshot {
      if mode == "focus", pasted > 0 { throw GameDelivery.Failure.target }
      return .init(text: text, names: files.map(\.lastPathComponent), pending: mode == "pending" && pasted == 2,
                   ready: mode != "busy")
    }

    func paste() throws {
      pasted += 1
      if pasted == 1 {
        text = board.string(forType: .string) ?? ""
        if mode == "clipboard" { board.clearContents() }
      } else {
        files = board.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        if mode == "missing" { files = [] }
        if mode == "extra" { files.append(URL(fileURLWithPath: "/extra.wav")) }
        if mode == "edit" { text += " edited" }
      }
    }

    func send() throws {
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

  @Test(arguments: ["draft", "focus", "clipboard", "missing", "extra", "edit", "pending", "busy", "unknown"])
  func failClosed(_ mode: String) async {
    let box = Box()
    defer { box.board.releaseGlobally() }
    box.mode = mode
    if mode == "draft" { box.text = "existing draft" }
    do {
      try await GameDelivery.deliver(prompt: "Jump [jump.wav]", urls: [URL(fileURLWithPath: "/jump.wav")],
                                     to: box, autoSend: true, board: box.board, attempts: 1)
      Issue.record("Expected delivery to stop")
    } catch {
      #expect(box.sent == (mode == "unknown" ? 1 : 0))
      if mode == "draft" { #expect(box.pasted == 0) }
    }
  }
}
