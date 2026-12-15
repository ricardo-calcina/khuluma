import Foundation

// The indicator's two short-lived answers: "Cancelled" after a discarded take
// and "No Speech" after a silent one. Foundation only, deterministic and
// time-passed-in, so every glyph and the whole ~1 s hold are unit-testable.

/// Which short-lived answer the indicator is showing.
public enum HUDTransientKind: String, CaseIterable, Hashable, Sendable {
  /// The recording was discarded (a cancel hotkey, the menu's Cancel).
  case cancelled
  case sent
  /// The take held no speech: the silence gate skipped it, or the transcriber
  /// heard nothing.
  case noSpeech

  /// What the capsule announces to VoiceOver.
  public var title: String {
    switch self {
    case .sent: return "Sent"
    case .cancelled: return "Cancelled"
    case .noSpeech: return "No Speech"
    }
  }
}

/// The life of one transient state: shown for `duration` seconds, then gone.
///
/// Time is passed in (`advance(by:)`), never read from a clock, so the hold is
/// exactly reproducible in tests and immune to a stalled run loop.
public struct HUDOutcomeHold: Equatable, Sendable {
  /// How long the answer stays on screen before the capsule fades away.
  public static let duration: Double = 1.0

  public private(set) var kind: HUDTransientKind
  public private(set) var elapsed: Double

  public init(kind: HUDTransientKind) {
    self.kind = kind
    self.elapsed = 0
  }

  /// Still on screen: the hold has not run out.
  public var isShowing: Bool { elapsed < Self.duration }

  /// How far through the hold it is, 0…1.
  public var progress: Double {
    min(max(elapsed / Self.duration, 0), 1)
  }

  /// Adds `dt` seconds (finite, never negative — so a bogus clock can't skip
  /// the hold) and returns whether it is still showing.
  @discardableResult
  public mutating func advance(by dt: Double) -> Bool {
    guard dt.isFinite, dt > 0 else { return isShowing }
    elapsed += dt
    return isShowing
  }
}

/// One transient frame's field: the grid, the dot pitch and the padding that
/// nest it in the capsule. Glyph styles fill the whole 123 × 30 pt capsule
/// exactly as the recording styles do; the word styles sit on the micro-dot
/// field (a 2 pt pitch), which is the only field fine enough to carry letters.
public struct HUDOutcomeGlyph: Equatable, Sendable {
  public let kind: HUDTransientKind
  public let cancelStyle: HUDCancelStyle
  public let noSpeechStyle: HUDNoSpeechStyle
  public let grid: HUDDotGrid
  public let pitch: Double
  public let top: Double
  public let leading: Double
  public let bottom: Double
  public let trailing: Double

  public var fieldWidth: Double { Double(grid.columns) * pitch }
  public var fieldHeight: Double { Double(grid.rows) * pitch }
  public var capsuleWidth: Double { leading + fieldWidth + trailing }
  public var capsuleHeight: Double { top + fieldHeight + bottom }

  /// The glyph fields, nesting a 3 pt dot matrix in the 30 pt capsule.
  public static let wideGlyphGrid = HUDDotGrid(rows: 9, columns: 40)
  public static let tallGlyphGrid = HUDDotGrid(rows: 40, columns: 9)
  /// The word fields: a 2 pt micro-dot matrix, the same pitch the Transcribing
  /// pill spells with, so the letters read at this size.
  public static let wideWordGrid = HUDDotGrid(rows: 13, columns: 60)
  public static let tallWordGrid = HUDDotGrid(rows: 60, columns: 13)
  public static let glyphPitch: Double = 3
  public static let wordPitch: Double = 2

  /// The field for one kind, edge and style pair. A glyph style is edge to
  /// edge; a word style centres its 120 pt field in the same capsule, so the
  /// capsule stays exactly 123 × 30 pt (or 30 × 123 pt) either way.
  public init(kind: HUDTransientKind, position: HUDPosition,
              cancelStyle: HUDCancelStyle = .pulseX,
              noSpeechStyle: HUDNoSpeechStyle = .flatline) {
    self.kind = kind
    self.cancelStyle = cancelStyle
    self.noSpeechStyle = noSpeechStyle
    let vertical = position.isVertical
    if Self.isWord(cancelStyle: cancelStyle, noSpeechStyle: noSpeechStyle, kind: kind) {
      let grid = vertical ? Self.tallWordGrid : Self.wideWordGrid
      let across = (30 - Double(grid.thickness) * Self.wordPitch) / 2
      self.grid = grid
      self.pitch = Self.wordPitch
      self.top = vertical ? 1.5 : across
      self.leading = vertical ? across : 1.5
      self.bottom = vertical ? 1.5 : across
      self.trailing = vertical ? across : 1.5
    } else {
      let grid = vertical ? Self.tallGlyphGrid : Self.wideGlyphGrid
      let inset = (30 - Double(grid.thickness) * Self.glyphPitch) / 2
      self.grid = grid
      self.pitch = Self.glyphPitch
      self.top = inset
      self.leading = inset
      self.bottom = inset
      self.trailing = inset
    }
  }

  /// Whether the chosen style spells a word rather than drawing a glyph.
  public static func isWord(cancelStyle: HUDCancelStyle, noSpeechStyle: HUDNoSpeechStyle,
                            kind: HUDTransientKind) -> Bool {
    switch kind {
    case .sent: return false
    case .cancelled: return cancelStyle == .word
    case .noSpeech: return noSpeechStyle == .word
    }
  }

  /// The word a word style spells: Title case, capital S.
  public var word: String {
    switch kind {
    case .sent: return "Sent"
    case .cancelled: return "Cancelled"
    case .noSpeech: return "No Speech"
    }
  }

  // MARK: Frames

  /// The frame at `elapsed` seconds into the hold. Pure, so a test can pin every
  /// pose; `reduceMotion` freezes it at one calm, legible frame.
  public func frame(at elapsed: Double, reduceMotion: Bool = false) -> HUDDotFrame {
    let time = elapsed.isFinite ? max(elapsed, 0) : 0
    switch (kind, cancelStyle, noSpeechStyle) {
    case (.sent, _, _):
      return Self.sentTick(grid: grid, at: time, still: reduceMotion)
    case (.cancelled, .pulseX, _):
      return Self.pulseX(grid: grid, at: time, still: reduceMotion)
    case (.cancelled, .wipe, _):
      return Self.wipe(grid: grid, at: time, still: reduceMotion)
    case (.cancelled, .crossStrike, _):
      return Self.crossStrike(grid: grid, at: time, still: reduceMotion)
    case (.noSpeech, _, .flatline):
      return Self.flatline(grid: grid, at: time, still: reduceMotion)
    case (.noSpeech, _, .ellipsis):
      return Self.ellipsis(grid: grid, at: time, still: reduceMotion)
    case (_, .word, _), (_, _, .word):
      return Self.wordFrame(word, grid: grid, tone: kind, at: time, still: reduceMotion)
    }
  }
}

// MARK: - The glyphs

extension HUDOutcomeGlyph {
  /// Unlit dots: the warm ember charcoal every dot-matrix style rests on.
  static let backdrop: Float = 0.10
  /// A glyph's live dot: bright and hot, so the answer reads at a glance.
  static let glyphHeat: Float = 0.84
  static let glyphIntensity: Float = 0.98

  /// The inverse of Cancelled. Keep the tick upright on all four edges.
  static func sentTick(grid: HUDDotGrid, at time: Double, still: Bool) -> HUDDotFrame {
    let phase = still ? 0.36 : min(time, 1)
    let radius = 7.8 - 5.2 * phase
    return glyphFrame(grid) { along, across, mask in
      let long = Double(along) - 19.5
      let short = Double(across) - 4
      let (x, y) = grid.isWide ? (long, short) : (short, long)
      if abs(x) <= 3.5, abs(y - (x < -1 ? x + 3 : 1 - x)) <= 0.51 {
        return HUDDot(glyphIntensity * mask, tint: .mint, heat: 0.7)
      }
      if abs(hypot(x, y) - radius) < 0.72 {
        return HUDDot(Float(0.68 * (1 - 0.8 * phase)) * mask, tint: .mint)
      }
      return HUDDot(backdrop * mask, tint: .ember)
    }
  }

  /// Glyph A: a bright centred X with a clearly visible expanding ripple. The
  /// ring's radius travels out from the cross and fades as it goes, so the
  /// answer pulses once per hold.
  static func pulseX(grid: HUDDotGrid, at time: Double, still: Bool) -> HUDDotFrame {
    let cycle = still ? 0.32 : fractional(time * 0.95)
    let ringRadius = 2.6 + cycle * 5.2
    let ringFade = still ? 0.62 : max(0.12, 1 - cycle * 0.82)
    let centreAlong = Double(grid.length - 1) / 2
    let centreAcross = Double(grid.thickness - 1) / 2
    return glyphFrame(grid) { along, across, mask in
      let arm = abs(Double(along) - centreAlong)
      let rise = abs(Double(across) - centreAcross)
      if arm <= 2.1, abs(arm - rise) < 0.62 {
        return HUDDot(glyphIntensity * mask, tint: .ember, heat: glyphHeat)
      }
      let distance = (arm * arm + rise * rise).squareRoot()
      if abs(distance - ringRadius) < 0.72 {
        return HUDDot(Float(ringFade * 0.72) * mask, tint: .ember, heat: 0.46)
      }
      return HUDDot(backdrop * mask, tint: .ember)
    }
  }

  /// Glyph C: a bright sweep that wipes the wave away from the far end back to
  /// the near one (right-to-left, bottom-to-top).
  static func wipe(grid: HUDDotGrid, at time: Double, still: Bool) -> HUDDotFrame {
    let cycle = still ? 0.48 : (time * 0.85).truncatingRemainder(dividingBy: 1.25)
    let head = Double(grid.length) - min(1, cycle) * (Double(grid.length) + 4)
    return glyphFrame(grid) { along, across, mask in
      let distanceFromHead = abs(Double(along) - head)
      if distanceFromHead < 1.4, across >= 1, across <= grid.thickness - 2 {
        let share = 1 - distanceFromHead / 1.4
        return HUDDot(Float(0.96 * share) * mask, tint: .ember,
                      heat: Float(0.68 + 0.28 * share))
      }
      if Double(along) < head, abs(Double(across) - waveAcross(along, of: grid)) < 1.15 {
        return HUDDot(0.78 * mask, tint: .ember, heat: 0.56)
      }
      return HUDDot(0.09 * mask, tint: .ember)
    }
  }

  /// Glyph B: two strokes slash an X across the dimmed wave — the first
  /// diagonal rises, the second crosses it.
  static func crossStrike(grid: HUDDotGrid, at time: Double, still: Bool) -> HUDDotFrame {
    let phase = still ? 1.0 : (time * 0.95).truncatingRemainder(dividingBy: 1.45)
    let first = min(1, phase / 0.38)
    let second = min(max((phase - 0.34) / 0.38, 0), 1)
    return glyphFrame(grid) { along, across, mask in
      let u = Double(along - 16) / 7
      let rising = 7.5 - u * 7
      let falling = 0.5 + u * 7
      let onFirst = u >= 0 && u <= first && abs(Double(across) - rising) < 0.65
      let onSecond = u >= 0 && u <= second && abs(Double(across) - falling) < 0.65
      if onFirst || onSecond {
        return HUDDot(glyphIntensity * mask, tint: .ember, heat: glyphHeat)
      }
      if abs(Double(across) - struckWaveAcross(along, of: grid)) < 1.05 {
        return HUDDot(0.36 * mask, tint: .ember, heat: 0.24)
      }
      return HUDDot(0.09 * mask, tint: .ember)
    }
  }

  /// Glyph A of No Speech: the live wave damping onto a flat horizon — a
  /// horizontal line across the middle of the pill (a static dash upright).
  static func flatline(grid: HUDDotGrid, at time: Double, still: Bool) -> HUDDotFrame {
    let settle = still ? 0 : exp(-(time * 1.2).truncatingRemainder(dividingBy: 2.2) * 2.2) * 1.5
    let alongIn = max(2, Int(Double(grid.length) * 0.2))
    let alongOut = min(grid.length - 2, Int(Double(grid.length) * 0.8))
    let span = Double(max(alongOut - alongIn, 1))
    return glyphFrame(grid) { along, across, mask in
      if grid.isWide {
        guard along >= alongIn, along <= alongOut else {
          return HUDDot(backdrop * mask, tint: .ember)
        }
        let envelope = sin(Double(along - alongIn) / span * .pi)
        let line = Double(grid.thickness - 1) / 2
          + sin(Double(along) * 0.55 - time * 6) * settle * envelope
        guard abs(Double(across) - line) < 0.72 else {
          return HUDDot(backdrop * mask, tint: .ember)
        }
        return HUDDot(0.82 * mask, tint: .ember, heat: 0.60)
      }
      // Upright: a calm dash across the pill's waist, dead still.
      let middle = grid.length / 2 - 1
      guard along == middle || along == middle + 1, across >= 2, across <= 6 else {
        return HUDDot(backdrop * mask, tint: .ember)
      }
      return HUDDot(0.84 * mask, tint: .ember, heat: 0.62)
    }
  }

  /// Glyph B of No Speech: a bold multi-dot pause — three 2 × 2 clusters that
  /// light up one after another, then rest a beat before the next round.
  static func ellipsis(grid: HUDDotGrid, at time: Double, still: Bool) -> HUDDotFrame {
    let step = still ? 1 : Int(max(0, (time * 2.2).truncatingRemainder(dividingBy: 4)))
    let clusters = Self.clusterStarts(of: grid)
    return glyphFrame(grid) { along, across, mask in
      guard across == 3 || across == 4,
            let index = clusters.firstIndex(where: { along == $0 || along == $0 + 1 })
      else {
        return HUDDot(0.09 * mask, tint: .ember)
      }
      return index == step
        ? HUDDot(glyphIntensity * mask, tint: .ember, heat: 0.88)
        : HUDDot(0.56 * mask, tint: .ember, heat: 0.36)
    }
  }

  /// Where the three ellipsis clusters start along the pill: centred and evenly
  /// spaced, so the pause reads across both edge orientations.
  static func clusterStarts(of grid: HUDDotGrid) -> [Int] {
    let middle = grid.length / 2
    return [middle - 7, middle - 1, middle + 5]
  }

  /// Where the dim wave sits across the pill at `along`, for the wipe.
  static func waveAcross(_ along: Int, of grid: HUDDotGrid) -> Double {
    let envelope = sin((Double(along) + 0.5) / Double(grid.length) * .pi)
    let centre = Double(grid.thickness - 1) / 2
    return centre + sin(Double(along) * 0.42) * 2.3 * envelope
  }

  /// The cross-strike's wave: a slightly tighter swing than the wipe's.
  static func struckWaveAcross(_ along: Int, of grid: HUDDotGrid) -> Double {
    let envelope = sin((Double(along) + 0.5) / Double(grid.length) * .pi)
    let centre = Double(grid.thickness - 1) / 2
    return centre + sin(Double(along) * 0.42) * 2.1 * envelope
  }

  /// The word styles: the answer spelled in the micro-dot font, breathing
  /// gently. Cancelled burns bright, No Speech sits calmer.
  static func wordFrame(_ word: String, grid: HUDDotGrid, tone: HUDTransientKind,
                        at time: Double, still: Bool) -> HUDDotFrame {
    let breath = still ? 0.65 : 0.5 + 0.5 * sin(time * 2.8)
    let bright = tone == .cancelled
    let heat = Float(bright ? 0.64 + 0.22 * breath : 0.60 + 0.14 * breath)
    let intensity = Float(bright ? 0.92 + 0.08 * breath : 0.78 + 0.12 * breath)
    let mask = HUDDotMatrix.capsuleMask(grid)
    // The word box is centred in the field: along the pill by its ink, across
    // it by the font's own nine-row band.
    let left = (grid.length - HUDWordFont.width(of: word)) / 2
    let top = (grid.thickness - HUDWordFont.height) / 2
    var frame = HUDDotFrame(grid: grid)
    for index in grid.indices {
      let along = (grid.isWide ? grid.column(of: index) : grid.row(of: index)) - left
      // Upright, the word is rotated 90° clockwise (a plain transpose would
      // mirror it): the glyph's rows run across the pill from right to left.
      let across = grid.isWide
        ? grid.row(of: index) - top
        : (HUDWordFont.height - 1) - (grid.column(of: index) - top)
      guard mask[index] > 0.01 else {
        frame.set(HUDDot(), at: index)
        continue
      }
      if HUDWordFont.isLit(row: across, column: along, word: word) {
        frame.set(HUDDot(intensity * mask[index], tint: .ember, heat: heat), at: index)
      } else {
        frame.set(HUDDot(0.11 * mask[index], tint: .ember), at: index)
      }
    }
    return frame
  }

  /// Walks the field once, in (along, across) space, and stamps each dot the
  /// closure returns. The one place the two edge orientations are reconciled:
  /// a wide field counts along its columns, an upright one along its rows.
  private static func glyphFrame(_ grid: HUDDotGrid,
                                 _ dot: (Int, Int, Float) -> HUDDot) -> HUDDotFrame {
    let mask = HUDDotMatrix.capsuleMask(grid)
    var frame = HUDDotFrame(grid: grid)
    for index in grid.indices {
      let along = grid.isWide ? grid.column(of: index) : grid.row(of: index)
      let across = grid.isWide ? grid.row(of: index) : grid.column(of: index)
      frame.set(dot(along, across, mask[index]), at: index)
    }
    return frame
  }

  /// `t` wrapped into 0…1, safe for a bogus or negative clock.
  static func fractional(_ t: Double) -> Double {
    guard t.isFinite else { return 0 }
    let wrapped = t.truncatingRemainder(dividingBy: 1)
    return wrapped < 0 ? wrapped + 1 : wrapped
  }
}

/// The micro-dot font the word styles spell with: mixed-case letters on a
/// 9-row band (the register the design board draws), declared as text so every
/// letter is inspectable at a glance.
public enum HUDWordFont {
  /// The band's height: capitals fill the top seven rows, descenders reach the
  /// ninth.
  public static let height = 9

  /// Every letter the two transient words need, plus the space between them.
  static let glyphs: [Character: [String]] = [
    "C": [".##", "#..", "#..", "#..", "#..", "#..", ".##", "...", "..."],
    "N": ["#..#", "##.#", "##.#", "#.##", "#.##", "#..#", "#..#", "....", "...."],
    "S": [".##", "#..", "#..", ".##", "..#", "..#", "##.", "...", "..."],
    "a": ["...", "...", ".##", "..#", ".##", "#.#", ".##", "...", "..."],
    "c": ["...", "...", ".##", "#..", "#..", "#..", ".##", "...", "..."],
    "d": ["..#", "..#", ".##", "#.#", "#.#", "#.#", ".##", "...", "..."],
    "e": ["...", "...", ".##", "#.#", "###", "#..", ".##", "...", "..."],
    "h": ["#..", "#..", "##.", "#.#", "#.#", "#.#", "#.#", "...", "..."],
    "l": ["#", "#", "#", "#", "#", "#", "#", ".", "."],
    "n": ["...", "...", "##.", "#.#", "#.#", "#.#", "#.#", "...", "..."],
    "o": ["...", "...", ".##", "#.#", "#.#", "#.#", ".##", "...", "..."],
    "p": ["...", "...", "##.", "#.#", "#.#", "##.", "#..", "#..", "#.."],
    " ": ["..", "..", "..", "..", "..", "..", "..", "..", ".."],
  ]

  /// The empty column between letters.
  public static let letterSpacing = 1

  /// The columns a letter's bitmap spans.
  static func width(of letter: Character) -> Int {
    glyphs[letter]?.first?.count ?? 0
  }

  /// The columns a whole word spans: its letters plus a gap between each.
  public static func width(of word: String) -> Int {
    let letters = Array(word)
    guard !letters.isEmpty else { return 0 }
    return letters.map { Self.width(of: $0) }.reduce(0, +)
      + letterSpacing * (letters.count - 1)
  }

  /// Whether a letter's bitmap lights this cell.
  static func isLit(_ letter: Character, row: Int, column: Int) -> Bool {
    guard let bitmap = glyphs[letter], bitmap.indices.contains(row) else { return false }
    let line = Array(bitmap[row])
    guard line.indices.contains(column) else { return false }
    return line[column] == "#"
  }

  /// Whether a word lights the cell at `row`/`column` of its own box (the box's
  /// origin is the first letter's top-left).
  public static func isLit(row: Int, column: Int, word: String) -> Bool {
    guard row >= 0, row < height, column >= 0 else { return false }
    var start = 0
    for letter in word {
      let span = Self.width(of: letter)
      if column < start + span {
        return isLit(letter, row: row, column: column - start)
      }
      start += span + letterSpacing
    }
    return false
  }
}
