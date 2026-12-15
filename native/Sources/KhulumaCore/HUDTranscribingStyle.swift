import Foundation

public enum HUDTranscribingStyle: String, Codable, CaseIterable, Sendable {
  case roundFace = "round_face"
  case silhouette
  case word

  public var title: String {
    switch self {
    case .roundFace: return "Round face"
    case .silhouette: return "Silhouette"
    case .word: return "Word"
    }
  }

  public func frame(at time: Double, position: HUDPosition, casing: HUDTranscribingCasing = .title,
                    reduceMotion: Bool = false) -> HUDDotFrame {
    if position.isVertical || self == .word {
      return reduceMotion
        ? HUDTranscribing.stillFrame(position: position, casing: casing)
        : HUDTranscribing.frame(at: time, position: position, casing: casing)
    }
    let phase = reduceMotion || !time.isFinite ? 0.375 : max(0, time).truncatingRemainder(dividingBy: 0.96) / 0.96
    let grid = HUDTranscribing.wideGrid
    let mask = HUDDotMatrix.capsuleMask(grid)
    var frame = HUDDotFrame(grid: grid)
    func pixel(_ x: Int, _ y: Int, _ intensity: Float = 1, heat: Float = 0.86) {
      let index = grid.index(row: y, column: x)
      frame.set(HUDDot(intensity * mask[index], tint: .ember, heat: heat), at: index)
    }
    func stamp(_ x: Int, _ y: Int, _ rows: [String], heat: Float = 0.86) {
      for (dy, line) in rows.enumerated() {
        for (dx, byte) in line.utf8.enumerated() where byte == 35 {
          pixel(x + dx, y + dy, heat: heat)
        }
      }
    }
    for index in grid.indices {
      frame.set(HUDDot(0.10 * mask[index], tint: .ember), at: index)
    }
    let open = phase < 0.55
    if self == .roundFace {
      stamp(5, 0, [
        "....#####....", "..##.....##..", ".#.........#.", ".#.........#.",
        "#....#...#..#", "#....#...#..#", "#...........#", "#....#####..#",
        open ? "#.....###...#" : "#...........#", open ? ".#.....#...#." : ".#.........#.",
        ".#.........#.", "..##.....##..", "....#####....",
      ])
    } else {
      stamp(6, 0, [
        "...#####...", "..#######..", ".#########.", ".#########.", ".######.##.",
        ".##########", ".##########", "..######...", open ? "..#######.." : "..########.",
        "...#######.", "...######..", "..####.....", ".######....",
      ])
    }
    for k in 0..<5 {
      let height = k + 1
      let distance = (Double(k) - phase * 6 + 1) / 1.3
      let intensity = Float(0.24 + 0.76 * exp(-distance * distance))
      for y in -height...height {
        let bend = Int((Double(y * y) / (Double(height) * 1.9)).rounded())
        pixel(20 + k * 4 - bend, 6 + y, intensity, heat: k < 2 ? 0.58 : 0.86)
      }
    }
    stamp(40, 1, ["#############"] + Array(repeating: "#...........#", count: 7)
          + ["#############", "......#......", "....#####...."])
    stamp(43, 3, ["#", ".#", "..#", ".#", "#..###"], heat: 0.58)
    return frame
  }
}
