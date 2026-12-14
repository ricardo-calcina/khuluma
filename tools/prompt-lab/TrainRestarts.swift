import Darwin
import Foundation

/// Compile with PromptRestarts.swift. One pair per recording on stdin.
/// Input can be piped directly from a local decoder. Never print it.
@main
struct TrainRestarts {
  struct Row: Decodable {
    let primary: String
    let teacher: String
  }

  static func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
  }

  static func main() {
    guard CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--output" else {
      stop("Usage: train-restarts --output NEW_FILE")
    }
    umask(0o077)
    let output = URL(fileURLWithPath: CommandLine.arguments[2])
    let decoder = JSONDecoder()
    var pairs = [(primary: String, teacher: String)]()
    var seen = Set<String>()
    while let line = readLine() {
      if line.isEmpty { continue }
      guard line.utf8.count <= 2_000_000, pairs.count < 10_000,
            let row = try? decoder.decode(Row.self, from: Data(line.utf8)),
            row.primary.utf8.count <= 65_536, row.teacher.utf8.count <= 65_536 else {
        stop("Expected one local primary and teacher reading per line.")
      }
      guard !row.primary.isEmpty, !row.teacher.isEmpty, seen.insert(row.primary).inserted else { continue }
      pairs.append((row.primary, row.teacher))
    }
    let model = PromptRestarts(pairs: pairs)
    guard model.count > 0 else {
      print("No consistent restarts found. No file written.")
      return
    }
    do {
      try FileManager.default.createDirectory(
        at: output.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      try model.encoded().write(to: output, options: .withoutOverwriting)
    } catch { stop("Choose a new file in a writable local folder.") }
    print("Saved \(model.count) restart rules from \(pairs.count) distinct pairs.")
  }
}
