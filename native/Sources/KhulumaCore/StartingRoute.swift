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
    case unavailable, nativeField, t3(empty: Bool)
  }

  case foreground, submitThread, insertText, keep

  public static func decide(_ capture: Capture, focused: Bool, autoSend: Bool) -> Self {
    switch capture {
    case .unavailable: return .keep
    case .nativeField: return focused ? .foreground : .insertText
    case .t3(let empty):
      if focused { return .foreground }
      return empty && autoSend ? .submitThread : .keep
    }
  }
}
