import Foundation

// The transcribing pill: the word `Transcribing` (or `TRANSCRIBING`) spelled in
// a micro-dot font on a bottom or top edge, and a breathing dot-matrix diamond
// on a left or right one. Foundation only, like `HUDDotMatrix`, so every frame
// is deterministic and unit-testable.
//
// The pill's capsule is exactly the recording dot-matrix pill's — 123 × 30 pt
// horizontal, 30 × 123 pt upright — so the switch from recording to
// transcribing swaps the dot matrix inside the stadium and never resizes it.
// The horizontal word runs at a finer 2 pt pitch (13 × 60 dots) than the
// oscilloscope's 3 pt (9 × 40): the field is 120 × 26 pt in a 123 × 30 pt
// capsule, the same capsule the oscilloscope's 120 × 27 pt field sits in. The
// casing (Settings › Recording › Transcribing label) only changes the glyphs:
// 7-row capitals, or a 9-row sentence case with ascenders and `g`'s tail, both
// centred in the same field.
//
// The breathing is a *pure function of time* — no simulation state, no `dt` —
// because the pill only lives for the 0.4–1.5 s a transcription takes: whatever
// date the canvas first draws, the word is already bright and already moving,
// and nothing has to be advanced before it looks alive. The voice is not
// involved; this pill marks work in progress, not speech.

public enum HUDTranscribing {
  // MARK: The fields

  /// The horizontal field: 60 columns at a 2 pt pitch fill 120 pt of the pill's
  /// 123 pt length, 13 rows fill 26 pt of its 30 pt height, and 2 pt above and
  /// 1.5 pt beside nest it concentrically, so the capsule is exactly 123 × 30 pt
  /// — the recording pill's own.
  public static let wideGrid = HUDDotGrid(rows: 13, columns: 60)
  /// The upright field: the oscilloscope's own 40 × 9 dots at 3 pt (120 × 27 pt)
  /// in a 1.5 pt inset, so the capsule is exactly 30 × 123 pt.
  public static let tallGrid = HUDDotGrid(rows: 40, columns: 9)

  /// The micro pitch the word is set in, and the coarser one the upright field
  /// keeps so it matches the upright recording pill dot for dot.
  public static let widePitch: Double = 2
  public static let tallPitch: Double = 3
  /// The padding that nests a field in its capsule: 1.5 pt beside every field,
  /// and 2 pt above and below the shallower micro field, so both capsules come
  /// out 30 pt tall (or wide, upright).
  static let fieldInset: Double = 1.5
  static let wideFieldInset: Double = 2

  public static func pitch(position: HUDPosition) -> Double {
    position.isVertical ? tallPitch : widePitch
  }

  public static func grid(position: HUDPosition) -> HUDDotGrid {
    position.isVertical ? tallGrid : wideGrid
  }

  /// The capsule's field and insets — identical in every dimension to
  /// `HUDDotMatrix.layout(for: .oscilloscope, position: position, showTimer: false)`.
  public static func layout(position: HUDPosition) -> HUDDotLayout {
    let vertical = position.isVertical
    return HUDDotLayout(grid: grid(position: position), pitch: pitch(position: position),
                        top: vertical ? fieldInset : wideFieldInset, leading: fieldInset,
                        bottom: vertical ? fieldInset : wideFieldInset, trailing: fieldInset,
                        timerSpacing: 0, timerMaxWidth: nil)
  }

  // MARK: The word

  /// The word a casing spells: `Transcribing` (the calm default) or the
  /// original status-word `TRANSCRIBING`.
  public static func word(for casing: HUDTranscribingCasing) -> String {
    switch casing {
    case .title: return "Transcribing"
    case .uppercase: return "TRANSCRIBING"
    }
  }

  /// How tall a glyph draws, in dots: 7 capitals fit the 13-row field with 3
  /// clear rows above and below; the sentence case is declared as a 9-row band
  /// so its ascenders, x-height and `g`'s tail have room, and its ninth row is
  /// blank padding — the ink itself is 8 rows.
  public static func glyphHeight(for casing: HUDTranscribingCasing) -> Int {
    switch casing {
    case .title: return 9
    case .uppercase: return 7
    }
  }

  /// The widest a glyph draws (R, A, N, B, G in the capitals; every lowercase
  /// letter but `i` in the sentence case). Letters are proportional, so a bare
  /// `I`/`i` is a single dot column.
  public static let maxGlyphWidth = 4
  /// One empty dot column between two letters, in both casings.
  public static let letterSpacing = 1

  public static func glyphWidth(_ letter: Character,
                                casing: HUDTranscribingCasing) -> Int {
    font(for: casing)[letter]?.first?.count ?? 0
  }

  /// The dot columns the word itself occupies: its glyph columns and the
  /// one-dot gaps between its letters.
  public static func wordColumns(for casing: HUDTranscribingCasing) -> Int {
    wordData(casing).columns
  }

  /// Where each letter starts inside the word, in dot columns: proportional, so
  /// the `i` after the first `r` takes one column where that `r` takes three.
  public static func letterStarts(for casing: HUDTranscribingCasing) -> [Int] {
    wordData(casing).starts
  }

  /// The blank dot columns before the first and after the last letter, centring
  /// the word in the field: wide enough that no glyph dot lands in the stadium
  /// mask's dimmed rounded end.
  public static func sideInset(for casing: HUDTranscribingCasing) -> Int {
    (wideGrid.columns - wordColumns(for: casing)) / 2
  }

  /// The word's top row: its glyph rows centred in the 13-row wide field.
  public static func wordTop(for casing: HUDTranscribingCasing) -> Int {
    (wideGrid.rows - glyphHeight(for: casing)) / 2
  }

  /// The wide field's column where letter `index` begins, insets included.
  public static func letterColumn(_ index: Int,
                                  casing: HUDTranscribingCasing) -> Int {
    let starts = letterStarts(for: casing)
    guard starts.indices.contains(index) else { return sideInset(for: casing) }
    return sideInset(for: casing) + starts[index]
  }

  // MARK: Font

  static func font(for casing: HUDTranscribingCasing) -> [Character: [String]] {
    switch casing {
    case .title: return titleFont
    case .uppercase: return uppercaseFont
    }
  }

  /// The 7-row dot-matrix capitals: one string per row, `#` lit, rows the same
  /// width so a glyph is proportional but rectangular. Each letter is a distinct
  /// silhouette at 2 pt — R keeps its open leg and B its closed lower bowl, C
  /// stays open on the right where G closes it, A has its crossbar and apex, N
  /// its thick diagonal, and a one-dot I reads as a bright bar.
  static let uppercaseFont: [Character: [String]] = [
    "T": ["###", ".#.", ".#.", ".#.", ".#.", ".#.", ".#."],
    "R": ["###.", "#..#", "#..#", "###.", "#.#.", "#.#.", "#..#"],
    "A": [".##.", "#..#", "#..#", "####", "#..#", "#..#", "#..#"],
    "N": ["#..#", "##.#", "##.#", "#.##", "#.##", "#..#", "#..#"],
    "S": [".##", "#..", "#..", ".##", "..#", "..#", "##."],
    "C": [".##", "#..", "#..", "#..", "#..", "#..", ".##"],
    "I": ["#", "#", "#", "#", "#", "#", "#"],
    "B": ["###.", "#..#", "#..#", "###.", "#..#", "#..#", "###."],
    "G": [".###", "#...", "#...", "#.##", "#..#", "#..#", ".###"],
  ]

  /// The 9-row sentence-case band: a 7-row `T` in rows 0–6, a 5-row x-height in
  /// rows 2–6, `b`'s ascender and `i`'s dot in the two rows above it, and `g`'s
  /// tail on row 7 below the baseline. Row 8 is the band's blank padding, so
  /// the ink is 8 rows and, set two rows down, it fills rows 2–9 of the 13-row
  /// field: two clear rows above it, three below, clear of the capsule's caps.
  static let titleFont: [Character: [String]] = [
    "T": ["###", ".#.", ".#.", ".#.", ".#.", ".#.", ".#.", "...", "..."],
    "r": ["...", "...", "###", "#.#", "#..", "#..", "#..", "...", "..."],
    "a": ["...", "...", ".##", "..#", ".##", "#.#", ".##", "...", "..."],
    "n": ["...", "...", "##.", "#.#", "#.#", "#.#", "#.#", "...", "..."],
    "s": ["...", "...", ".##", "#..", ".##", "..#", "##.", "...", "..."],
    "c": ["...", "...", ".##", "#..", "#..", "#..", ".##", "...", "..."],
    "i": ["#", ".", "#", "#", "#", "#", "#", ".", "."],
    "b": ["#..", "#..", "##.", "#.#", "#.#", "#.#", "##.", "...", "..."],
    "g": ["...", "...", ".##", "#.#", "#.#", ".##", "..#", "##.", "..."],
  ]

  /// One letter's bitmap, row-major, `glyphHeight(for: casing)` rows of
  /// `glyphWidth(_:casing:)` dots. An unknown letter is blank rather than a
  /// crash.
  public static func glyph(_ letter: Character,
                           casing: HUDTranscribingCasing) -> [[Bool]] {
    let rows = font(for: casing)[letter] ?? []
    let width = glyphWidth(letter, casing: casing)
    return (0..<glyphHeight(for: casing)).map { row in
      let characters = row < rows.count ? Array(rows[row]) : []
      return (0..<width).map { column in
        column < characters.count && characters[column] == "#"
      }
    }
  }

  /// One casing's word pre-composed into a `columns × height` bitmap, so a
  /// 30 fps canvas costs one lookup per dot instead of a glyph lookup.
  struct Word {
    let columns: Int
    let height: Int
    /// Row-major, `height * columns`.
    let bitmap: [Bool]
    /// Where each letter starts, in dot columns.
    let starts: [Int]

    func isLit(row: Int, column: Int) -> Bool {
      guard row >= 0, row < height, column >= 0, column < columns else { return false }
      return bitmap[row * columns + column]
    }
  }

  /// Both words, built once: `Transcribing` and `TRANSCRIBING` never change.
  static let uppercaseWord = makeWord(for: .uppercase)
  static let titleWord = makeWord(for: .title)

  static func wordData(_ casing: HUDTranscribingCasing) -> Word {
    switch casing {
    case .title: return titleWord
    case .uppercase: return uppercaseWord
    }
  }

  private static func makeWord(for casing: HUDTranscribingCasing) -> Word {
    let letters = Array(word(for: casing))
    let height = glyphHeight(for: casing)
    var starts: [Int] = []
    var columns = 0
    for letter in letters {
      starts.append(columns)
      columns += glyphWidth(letter, casing: casing) + letterSpacing
    }
    let inkColumns = max(columns - letterSpacing, 0)
    var bitmap = [Bool](repeating: false, count: inkColumns * height)
    for (index, letter) in letters.enumerated() {
      let cells = glyph(letter, casing: casing)
      let left = starts[index]
      for row in 0..<height {
        for column in 0..<glyphWidth(letter, casing: casing) where cells[row][column] {
          bitmap[row * inkColumns + left + column] = true
        }
      }
    }
    return Word(columns: inkColumns, height: height, bitmap: bitmap, starts: starts)
  }

  /// Whether the word lights this dot of the wide field.
  public static func isGlyphDot(row: Int, column: Int,
                                casing: HUDTranscribingCasing) -> Bool {
    let word = wordData(casing)
    return word.isLit(row: row - wordTop(for: casing),
                      column: column - sideInset(for: casing))
  }

  /// Every dot the word lights in `grid`, row-major: an upright field spells
  /// nothing, so it has none.
  public static func glyphDots(in grid: HUDDotGrid,
                               casing: HUDTranscribingCasing) -> [Int] {
    guard grid.isWide else { return [] }
    return grid.indices.filter {
      isGlyphDot(row: grid.row(of: $0), column: grid.column(of: $0), casing: casing)
    }
  }

  // MARK: Breathing

  /// The whole word's breath: one full swell every 1.5 s, never below
  /// `breathFloor` of full brightness, so the letters stay readable at the
  /// trough instead of sinking into the backdrop.
  public static let breathPeriod: Double = 1.5
  public static let breathFloor: Double = 0.72
  /// The glow wave crosses the word in this long (s) — a fifth of it inside the
  /// 0.4 s the shortest transcription lasts, so the pill is never mistaken for
  /// a still image…
  public static let wavePeriod: Double = 1.1
  /// …and is this share of the word wide, so it laps two letters at a time.
  public static let waveWidth: Double = 0.16
  /// Unlit dots: the same warm ember charcoal the other dot-matrix styles rest
  /// on (a neutral charcoal in Monochrome, which maps the ember tint through
  /// its own ramp).
  public static let backdrop: Float = 0.085
  /// The dimmest a letter dot ever draws: far above the backdrop, and always at
  /// full opacity once the ramp paints it, so 2 pt dots shine rather than dim.
  public static let letterFloor: Float = 0.94
  /// The coolest a letter dot ever burns: deep ember at the trough, cream-gold
  /// at the wave's crest.
  public static let heatFloor: Float = 0.42
  /// The Reduce Motion pose: every letter bright, the whole word warm.
  public static let stillHeat: Float = 0.9

  /// The word's brightness now: 1 at the crest of the breath, `breathFloor` at
  /// the trough.
  public static func breath(at time: Double) -> Double {
    let t = sanitised(time)
    return breathFloor + (1 - breathFloor) * (0.5 + 0.5 * cos(2 * .pi * t / breathPeriod))
  }

  /// Where the glow wave's hottest point sits along the word now, 0…1 from its
  /// leading end. It travels the whole word every `wavePeriod`.
  public static func glow(at time: Double) -> Double {
    fractional(sanitised(time) / wavePeriod)
  }

  /// How near a glow wave centred at `origin` passing `u` is now: 1 at its
  /// hottest point, easing to 0 well away from it.
  static func wave(at u: Double, origin: Double) -> Double {
    let distance = abs(fractional(u) - origin)
    let nearest = min(distance, 1 - distance)
    return exp(-pow(nearest / waveWidth, 2))
  }

  // MARK: Frames

  /// One frame at `time` seconds: the word breathing in its 30 pt capsule
  /// (bottom/top), or the breathing diamond (left/right). The casing only ever
  /// changes the horizontal word; the upright diamond is the same shape.
  public static func frame(at time: Double, position: HUDPosition,
                           casing: HUDTranscribingCasing = .title) -> HUDDotFrame {
    position.isVertical ? tallFrame(at: time) : wideFrame(at: time, casing: casing)
  }

  /// Reduce Motion: one crisp, bright, static pose — no breath, no wave, no
  /// time.
  public static func stillFrame(position: HUDPosition,
                                casing: HUDTranscribingCasing = .title) -> HUDDotFrame {
    position.isVertical ? tallFrame(at: 0, still: true) : wideFrame(at: 0, still: true, casing: casing)
  }

  /// The horizontal pill: the dim dot-matrix backdrop, the word on top of it,
  /// and a glow wave travelling through the letters while the whole word
  /// breathes. A dot's heat runs from deep ember away from the wave to
  /// cream-gold at its crest, and its intensity never falls to the backdrop's.
  static func wideFrame(at time: Double, still: Bool = false,
                        casing: HUDTranscribingCasing = .title) -> HUDDotFrame {
    let grid = wideGrid
    let mask = HUDDotMatrix.capsuleMask(grid)
    var frame = HUDDotFrame(grid: grid)
    for index in grid.indices {
      frame.set(HUDDot(backdrop * mask[index], tint: .ember), at: index)
    }
    let brightness = still ? 1 : breath(at: time)
    let origin = glow(at: time)
    for row in 0..<grid.rows {
      for column in 0..<grid.columns
      where isGlyphDot(row: row, column: column, casing: casing) {
        let u = (Double(column) + 0.5) / Double(grid.columns)
        let shimmer = still ? Double(stillHeat) : wave(at: u, origin: origin)
        let intensity = brightness * (Double(letterFloor) + (1 - Double(letterFloor)) * shimmer)
        let heat = still
          ? Double(stillHeat)
          : Double(heatFloor) + (1 - Double(heatFloor)) * shimmer * brightness
        let index = grid.index(row: row, column: column)
        frame.set(HUDDot(Float(intensity) * mask[index], tint: .ember, heat: Float(heat)),
                  at: index)
      }
    }
    return frame
  }

  /// The upright pill: a diamond of dots breathing long and short down the
  /// capsule, its rim the brightest line in the field, with a band of light
  /// travelling through it. Drawn over the same stadium-masked backdrop, in the
  /// same 40 × 9 field the upright recording pill uses, so the switch swaps the
  /// dots and never the capsule.
  static func tallFrame(at time: Double, still: Bool = false) -> HUDDotFrame {
    let grid = tallGrid
    let mask = HUDDotMatrix.capsuleMask(grid)
    var frame = HUDDotFrame(grid: grid)
    for index in grid.indices {
      frame.set(HUDDot(backdrop * mask[index], tint: .ember), at: index)
    }
    let t = sanitised(time)
    let brightness = still ? 1 : breath(at: t)
    let pulse = still ? 0.5 : bandStart + bandSpan * fractional(t / wavePeriod)
    let centreRow = Double(grid.rows - 1) / 2
    let centreColumn = Double(grid.columns - 1) / 2
    // The diamond's half-length in rows: it swells from 10 rows (30 pt) at the
    // breath's trough to 19 (57 pt, the stadium's own ends) at its crest.
    let half = minHalfLength + (maxHalfLength - minHalfLength) * brightness
    for row in 0..<grid.rows {
      let distance = abs(Double(row) - centreRow)
      guard distance <= half else { continue }
      // 1 at the waist, 0 at a tip: the diamond's point.
      let taper = max(1 - distance / half, 1e-6)
      let reach = diamondHalfWidth * taper
      for column in 0..<grid.columns {
        let across = abs(Double(column) - centreColumn)
        guard across <= reach else { continue }
        // The rim is where the diamond's edge passes this row, so a bright line
        // draws the rhombus while the inside stays a dim, breathing fill.
        let edge = across / diamondHalfWidth
        let rim = exp(-pow((edge - taper) / rimWidth, 2))
        let fill = max(1 - edge / taper, 0)
        let intensity = brightness * min(1, rim + rimFill * fill)
        // The travelling band mostly decides how hot the dots burn, so a whole
        // slice of the diamond flares gold as the band passes.
        let u = (Double(row) + 0.5) / Double(grid.rows)
        let band = travellingBand(at: u, position: pulse)
        let heat = still
          ? Double(stillHeat)
          : min(1, brightness * (Double(heatFloor) + (1 - Double(heatFloor)) * band))
        let index = grid.index(row: row, column: column)
        frame.set(HUDDot(Float(intensity) * mask[index], tint: .ember, heat: Float(heat)),
                  at: index)
      }
    }
    return frame
  }

  // MARK: Upright diamond

  /// The diamond's shortest and longest half-length, in dots: 30 pt at the
  /// trough, the stadium's full 57 pt at the crest. Every lit dot still sits in
  /// the mask's full body — the caps dim only what the diamond's own taper has
  /// already left dark.
  static let minHalfLength: Double = 10
  static let maxHalfLength: Double = 19
  /// The diamond's half-width at its waist, in dots: the full 9-column field.
  static let diamondHalfWidth: Double = 4
  /// How wide the bright rim is, in shares of the waist's half-width: about
  /// 1.4 dots, so the rhombus reads as a clean line rather than a smear.
  static let rimWidth: Double = 0.35
  /// How much light the diamond's inside carries behind its rim.
  static let rimFill: Double = 0.30
  /// The travelling band's half-width, as a share of the pill's length.
  static let bandWidth: Double = 0.24
  /// Where the band starts and how far it travels along the pill: inside the
  /// diamond's own tips, so it is always seen against lit dots, never the caps.
  static let bandStart: Double = 0.1
  static let bandSpan: Double = 0.8

  /// How bright the band of light travelling down the upright pill is at `u`
  /// (0…1 along it) when its centre sits at `position`.
  static func travellingBand(at u: Double, position: Double) -> Double {
    let nearest = min(abs(u - position), 1 - abs(u - position))
    return exp(-pow(nearest / bandWidth, 2))
  }

  // MARK: Maths

  /// A finite, non-negative time: a stalled or bogus clock draws the first pose
  /// rather than trapping or going blank.
  private static func sanitised(_ time: Double) -> Double {
    time.isFinite ? max(time, 0) : 0
  }

  /// A value moved into 0..<1.
  static func fractional(_ value: Double) -> Double {
    guard value.isFinite else { return 0 }
    let remainder = value.truncatingRemainder(dividingBy: 1)
    return remainder < 0 ? remainder + 1 : remainder
  }
}
