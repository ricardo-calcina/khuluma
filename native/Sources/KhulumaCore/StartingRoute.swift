/// A target belongs to one take. Never switch to the current app when a
/// capture is missing, a setting changed during recognition, or a send failed.
public enum StartingRoute: Equatable {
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
