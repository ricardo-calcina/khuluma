/// A target belongs to one take. Never switch to the current app when a
/// capture is missing, a setting changed during recognition, or a send failed.
public enum StartingRoute: Equatable {
  public static let t3BundleID = "com.t3tools.t3code"

  public static func needsCapture(_ target: String?) -> Bool {
    target == "locked" || target == "t3"
  }

  /// Choose the route before recording. A failed T3 capture must never
  /// turn into an app activation, even after a settings change.
  public enum Plan: Equatable {
    case ordinary, exact, restoreApp, unavailable
  }

  public static func plan(target: String?, bundleID: String?) -> Plan {
    if target == "locked" { return .exact }
    guard target == "t3" else { return .ordinary }
    guard let bundleID, !bundleID.isEmpty else { return .unavailable }
    return bundleID == t3BundleID ? .exact : .restoreApp
  }

  public enum Capture {
    case unavailable, nativeField, t3(startedEmpty: Bool, stillEmpty: Bool)
  }

  /// Require the standard two-row layout. An attachment adds a context row.
  /// Even a single character may be a draft without the empty paragraph and placeholder.
  public static func emptyComposer(characterCount: Int?, emptyParagraph: Bool, placeholder: Bool,
                                   rowCount: Int, editorFirst: Bool, emptyFooter: Bool) -> Bool {
    guard let characterCount, (0...1).contains(characterCount) else { return false }
    return emptyParagraph && placeholder && rowCount == 2 && editorFirst && emptyFooter
  }

  case foreground, submitThread, insertText, keep

  public static func decide(_ capture: Capture, focused: Bool?, autoSend: Bool,
                            afterPaste: Bool = false) -> Self {
    // An AX timeout is not evidence of focus moving to a preview.
    guard let focused else { return .keep }
    switch capture {
    case .unavailable: return .keep
    case .nativeField: return focused ? .foreground : .insertText
    case .t3(let startedEmpty, let stillEmpty):
      // A draft or attachment appearing during dictation invalidates the
      // empty target. After our paste, new contents are expected instead.
      if afterPaste { return focused && !stillEmpty ? .foreground : .keep }
      guard startedEmpty == stillEmpty else { return .keep }
      if focused { return .foreground }
      return startedEmpty && autoSend ? .submitThread : .keep
    }
  }
}
