import SwiftUI

package enum LabPalette {
  package static let accent = Color(nsColor: NSColor(name: nil) { look in
    look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      ? NSColor(srgbRed: 0.96, green: 0.59, blue: 0.34, alpha: 1)
      : NSColor(srgbRed: 0.72, green: 0.25, blue: 0.10, alpha: 1)
  })
  package static let flame = Color(red: 0.89, green: 0.34, blue: 0.12)
  package static let canvas = Color(nsColor: NSColor(name: nil) { look in
    look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .windowBackgroundColor : .white
  })
  package static let well = Color.primary.opacity(0.045)
  package static let rule = Color.primary.opacity(0.11)
  package static let mainButton = Color(red: 0.73, green: 0.25, blue: 0.09)
}
