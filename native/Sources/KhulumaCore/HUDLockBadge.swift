import Foundation

// The hold-to-talk lock: a 5 × 7 dot-matrix padlock that sits in the
// indicator's leading (or top) cap beside whichever recording style is live.
// Foundation only, so its geometry and its dots are unit-testable values.

/// The padlock beside a locked (hands-free) take.
///
/// It is always the same 5 × 7 matrix at a 2 pt pitch — a little finer than the
/// 3 pt strand field, so the keyhole and shackle read at 1× — drawn in the
/// palette's hottest register so it is unmistakable without competing with the
/// wave beside it.
public enum HUDLockBadge {
  /// The matrix, top row first: shackle, body, and a keyhole bitten out of it.
  public static let glyph = [
    ".###.",
    "#...#",
    "#...#",
    "#####",
    "##.##",
    "#####",
    "#####",
  ]

  public static let columns = 5
  public static let rows = 7
  public static let grid = HUDDotGrid(rows: rows, columns: columns)
  /// A 2 pt pitch: 10 × 14 pt of dots inside the 30 pt capsule.
  public static let pitch: Double = 2
  public static let fieldWidth: Double = Double(columns) * pitch
  public static let fieldHeight: Double = Double(rows) * pitch

  /// Clear air between the padlock and the style's own field: 10 + 8 along a
  /// wide pill, 14 + 4 up an upright one — 18 pt either way, so the capsule
  /// grows by the same amount on every edge.
  public static let wideSpacing: Double = 8
  public static let tallSpacing: Double = 4

  /// How much longer the capsule gets when the padlock joins it.
  public static let capsuleExtra: Double = fieldWidth + wideSpacing

  /// The gap between the padlock and the field it stands beside.
  public static func spacing(for position: HUDPosition) -> Double {
    position.isVertical ? tallSpacing : wideSpacing
  }

  /// The padlock's own dots: every lit cell at the palette's hot end.
  public static func frame() -> HUDDotFrame {
    var frame = HUDDotFrame(grid: grid)
    for row in 0..<rows {
      let line = Array(glyph[row])
      for column in 0..<columns where line[column] == "#" {
        frame.set(HUDDot(0.94, tint: .ember, heat: 0.72), at: grid.index(row: row, column: column))
      }
    }
    return frame
  }

  /// Whether the padlock lights a cell, for tests and for a painter that wants
  /// to place something else beside it.
  public static func isLit(row: Int, column: Int) -> Bool {
    guard (0..<rows).contains(row) else { return false }
    let line = Array(glyph[row])
    guard (0..<columns).contains(column) else { return false }
    return line[column] == "#"
  }
}
