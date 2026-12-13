import ApplicationServices

/// Plain Accessibility reads. Callers keep their own deadlines, budgets and
/// messaging timeouts and apply them around these calls.
enum AXRead {
  static func attribute(_ object: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(object, key as CFString, &value) == .success else { return nil }
    return value
  }

  /// Narrows an attribute value already read to an element.
  static func element(_ value: CFTypeRef?) -> AXUIElement? {
    guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
  }
}
