import Foundation

/// A line is either a complete spoken code fragment or unchanged prose.
/// Never scan inside sentences, guess where an argument ends or execute text.
public enum DeveloperFormatting {
  public static func apply(_ text: String) -> String {
    var output = ""
    var start = text.startIndex
    for index in text.indices where text[index].isNewline {
      output += format(text[start..<index])
      output.append(text[index])
      start = text.index(after: index)
    }
    return output + format(text[start...])
  }

  private static func format(_ line: Substring) -> String {
    let phrase = line.trimmingCharacters(in: .whitespaces)
    let body = phrase.hasSuffix(".") ? phrase.dropLast() : phrase[...]
    let tokens = body.split(whereSeparator: { $0 == " " || $0 == "\t" })
    guard tokens.count >= 2, tokens.allSatisfy({ token in
      token.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }) else { return String(line) }

    let words = tokens.map { $0.lowercased() }
    guard let result = identifier(words) ?? command(words) ?? path(tokens, words) else {
      return String(line)
    }
    return line.replacingOccurrences(of: phrase, with: result, options: .literal)
  }

  private static func identifier(_ words: [String]) -> String? {
    let separateCase = words[1] == "case" && !words[0].hasSuffix("case")
    let cue = separateCase ? words[0] + "case" : words[0]
    let name = words.dropFirst(separateCase ? 2 : 1)
    guard (1...8).contains(name.count), name.first?.first?.isLetter == true,
      name.allSatisfy({ !["is", "was", "are", "and", "or", "for", "in", "of", "to", "with"].contains($0) })
    else { return nil }

    switch cue {
    case "camelcase": return name.prefix(1).joined() + name.dropFirst().map(\.capitalized).joined()
    case "pascalcase": return name.map(\.capitalized).joined()
    case "snakecase": return name.joined(separator: "_")
    case "kebabcase": return name.joined(separator: "-")
    default: return nil
    }
  }

  /// Only whole, known invocations and optional spoken flags. A partial
  /// match like "Git status looks good" must keep its punctuation and case.
  private static let commands: Set<String> = [
    "git status", "git diff", "git log", "git branch", "git fetch", "git pull", "git push",
    "npm install", "npm test", "npm run dev", "npm run build",
    "pnpm install", "pnpm test", "pnpm dev", "pnpm build", "pnpm run dev", "pnpm run build",
    "swift build", "swift test", "swift run", "cargo build", "cargo test", "cargo run",
    "docker compose up", "docker compose down", "docker ps", "ls",
  ]

  private static func command(_ words: [String]) -> String? {
    let base = words.prefix { $0 != "double" && $0 != "dash" }
    let invocation = base.joined(separator: " ")
    guard invocation.isEmpty || commands.contains(invocation) else { return nil }
    var rest = words.dropFirst(base.count)
    var parts = invocation.isEmpty ? [] : [invocation]
    while !rest.isEmpty {
      if rest.starts(with: ["double", "dash"]) {
        rest = rest.dropFirst(2)
        let value = rest.prefix { $0 != "double" && $0 != "dash" }
        let flag = value.elementsEqual(["one", "line"]) ? "oneline" : value.joined(separator: "-")
        guard value.count == 1 || ["dry-run", "no-cache", "oneline", "no-color", "no-deps", "no-save"].contains(flag)
        else { return nil }
        parts.append("--" + flag)
        rest = rest.dropFirst(value.count)
      } else if rest.first == "dash", let value = rest.dropFirst().first, value.count == 1 {
        parts.append("-" + value)
        rest = rest.dropFirst(2)
      } else {
        return nil
      }
    }
    return parts.joined(separator: " ")
  }

  private static let extensions: Set<String> = [
    "swift", "js", "jsx", "ts", "tsx", "json", "html", "css", "py", "rb", "rs", "go", "java",
    "c", "cpp", "h", "sh", "sql", "md", "txt", "csv", "xml", "yaml", "yml", "toml", "env",
    "png", "jpg", "svg", "pdf", "log", "gitignore",
  ]

  private static func path(_ tokens: [Substring], _ words: [String]) -> String? {
    let hasExtension = words[words.count - 2] == "dot" && extensions.contains(words[words.count - 1])
    // "read slash write" and "blue dot" can both be ordinary speech.
    guard hasExtension || words.first == "slash" || words.starts(with: ["dot", "slash"])
      || words.filter({ $0 == "slash" }).count >= 2 else { return nil }

    let separators = ["slash": "/", "dot": ".", "dash": "-", "underscore": "_"]
    var result = ""
    var needsName = true
    for (index, word) in words.enumerated() {
      if let separator = separators[word] {
        guard !needsName || (index == 0 && (word == "slash" || word == "dot"))
          || (index == 1 && words.starts(with: ["dot", "slash"])) else { return nil }
        result += separator
        needsName = true
      } else {
        guard needsName else { return nil }
        result += hasExtension && index == words.count - 1 ? word : String(tokens[index])
        needsName = false
      }
    }
    return needsName ? nil : result
  }
}
