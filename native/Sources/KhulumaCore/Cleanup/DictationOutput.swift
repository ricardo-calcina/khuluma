/// Only ordinary prose can use screen hints, be auto-sent or observed for corrections.
public struct DictationOutput {
  public let text: String
  public let allowsAutoSend: Bool

  public init(heard: String, local: String, developerMode: Bool,
              snippet: (String) -> String?, hints: (String) -> String) {
    if let literal = snippet(heard) {
      text = literal
      allowsAutoSend = false
    } else if developerMode {
      text = DeveloperFormatting.apply(local)
      allowsAutoSend = false
    } else {
      text = hints(local)
      allowsAutoSend = true
    }
  }
}
