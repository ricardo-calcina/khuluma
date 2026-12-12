import Darwin
import Foundation

public struct T3Address: Equatable, Sendable {
  let environmentID: String
  let threadID: String

  public init?(_ url: URL) {
    let prefix = "t3code://app/#/"
    guard url.absoluteString.hasPrefix(prefix) else { return nil }
    let parts = url.absoluteString.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: false)
    guard parts.count == 2, UUID(uuidString: String(parts[0])) != nil else { return nil }
    // T3 creates agent-launched conversations with a namespaced identifier.
    // Accept only this exact form or a UUID, never arbitrary URL components.
    let id = String(parts[1]).replacingOccurrences(of: "%3A", with: ":")
    if UUID(uuidString: id) == nil {
      let prefix = "mcp:launch:"
      let digest = id.dropFirst(prefix.count)
      guard id.hasPrefix(prefix), digest.utf8.count == 64,
            digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
    }
    environmentID = String(parts[0])
    threadID = id
  }
}

/// For the serial delivery worker only. No window activation, clipboard or keystrokes.
public enum T3Sender {
  private enum Failure: LocalizedError {
    case unavailable, busy, unconfirmed

    var errorDescription: String? {
      switch self {
      case .unavailable: return "Couldn’t verify the starting T3 conversation. Check History."
      case .busy: return "The T3 conversation isn’t idle or needs your attention. Check History."
      case .unconfirmed: return "Delivery is uncertain. Check the T3 conversation and History before retrying."
      }
    }
  }

  private struct Snapshot: Decodable {
    struct Thread: Decodable {
      let threadId: String
      let status: String
      let pendingRequestCount: Int
      let archived, settled, snoozed: Bool
      let readOnly: Bool?
      let activeRunId: String?
    }
    let thread: Thread
  }

  private struct Receipt: Decodable {
    let threadId: String
    let delivery: String
  }

  public static func send(_ text: String, to target: T3Address, recheckComposer: () -> Bool) throws {
    guard !AppRuntimePaths.isolated else { throw Failure.unavailable }
    try send(text, to: target, root: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".t3"),
             recheckComposer: recheckComposer)
  }

  static func send(_ text: String, to target: T3Address, root: URL, recheckComposer: () -> Bool) throws {
    let id = target.threadID
    let environment = root.appendingPathComponent("userdata/environment-id")
    func local() -> Bool {
      let raw = try? String(contentsOf: environment, encoding: .utf8)
      return raw?.trimmingCharacters(in: .whitespacesAndNewlines) == target.environmentID
    }
    guard local(),
          !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          let data = try? run(root, ["show", id, "--messages", "0"]),
          let state = try? JSONDecoder().decode(Snapshot.self, from: data).thread,
          state.threadId == id else { throw Failure.unavailable }

    // The CLI can interpret a message as an answer to a pending question.
    // Never deliberately queue against an active run or wake a settled thread.
    guard ["completed", "idle"].contains(state.status), state.activeRunId == nil,
          state.pendingRequestCount == 0, !state.archived, !state.settled,
          !state.snoozed, state.readOnly != true else { throw Failure.busy }

    // The CLI lookup may take seconds. A draft, attachment or change of
    // focus during that wait must invalidate the original background route.
    guard recheckComposer(), local() else { throw Failure.unavailable }

    // Once launched, even a timeout can mean the prompt landed. Never retry.
    guard let output = try? run(root, ["send", id, "-"], input: Data(text.utf8)),
          let receipt = try? JSONDecoder().decode(Receipt.self, from: output),
          receipt.threadId == id, ["started", "queued"].contains(receipt.delivery)
    else { throw Failure.unconfirmed }
  }

  /// Drain both pipes without blocking on a hung child or a long dictation.
  private static func run(_ root: URL, _ arguments: [String], input: Data = Data()) throws -> Data {
    let process = Process()
    process.executableURL = root.appendingPathComponent("bin/t3")
    process.arguments = ["thread"] + arguments + ["--json", "--base-dir", root.path]
    process.environment = ["HOME": root.deletingLastPathComponent().path, "T3CODE_HOME": root.path,
                           "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
    let stdin = Pipe(), stdout = Pipe()
    process.standardInput = stdin
    process.standardOutput = stdout
    process.standardError = FileHandle.nullDevice
    let writer = stdin.fileHandleForWriting, reader = stdout.fileHandleForReading
    let writeFD = writer.fileDescriptor, readFD = reader.fileDescriptor
    defer {
      try? reader.close()
      try? writer.close()
      if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
    guard fcntl(writeFD, F_SETNOSIGPIPE, 1) == 0,
          fcntl(writeFD, F_SETFL, O_NONBLOCK) == 0, fcntl(readFD, F_SETFL, O_NONBLOCK) == 0
    else { throw Failure.unavailable }
    try process.run()
    let deadline = ContinuousClock.now + .seconds(4)
    var offset = 0, eof = false, output = Data()
    var buffer = [UInt8](repeating: 0, count: 8192)
    if input.isEmpty { try writer.close() }
    while ContinuousClock.now < deadline {
      if offset < input.count {
        let n = input.withUnsafeBytes { bytes in
          Darwin.write(writeFD, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
        }
        if n > 0 {
          offset += n
          if offset == input.count { try writer.close() }
        } else if n < 0 && errno != EAGAIN && errno != EINTR { throw Failure.unavailable }
      }
      if !eof {
        let n = Darwin.read(readFD, &buffer, buffer.count)
        if n > 0 {
          guard output.count + n <= 1_048_576 else { throw Failure.unavailable }
          output.append(buffer, count: n)
          continue
        }
        if n == 0 { eof = true }
        else if errno != EAGAIN && errno != EINTR { throw Failure.unavailable }
      }
      if eof && !process.isRunning {
        guard offset == input.count, process.terminationStatus == 0 else { throw Failure.unavailable }
        return output
      }
      usleep(5_000)
    }
    throw Failure.unavailable
  }
}
