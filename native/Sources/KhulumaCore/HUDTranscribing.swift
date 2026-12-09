import Foundation

// The transcribing pill: the word TRANSCRIBING spelled in a 5-row dot-matrix
// font on a bottom or top edge, and a breathing dot column on a left or right
// one. Foundation only, like `HUDDotMatrix`, so every frame is deterministic
// and unit-testable.
//
// The breathing is a *pure function of time* — no simulation state, no `dt` —
// because the pill only lives for the 0.4–1.5 s a transcription takes: whatever
// date the canvas first draws, the word is already bright and already moving,
// and nothing has to be advanced before it looks alive. The voice is not
// involved; this pill marks work in progress, not speech.

public enum HUDTranscribing {
  // MARK: The word

  /// The word the pill spells, one glyph per letter.
  public static let word = "TRANSCRIBING"
  /// Every glyph is 5 dots wide and 5 rows tall.
  public static let glyphWidth = 5
  public static let glyphHeight = 5
  /// One empty dot column between two letters.
  public static let letterSpacing = 1
  /// Blank dot columns before the first and after the last letter: wide enough
  /// that no glyph dot lands in the stadium mask's dimmed rounded end.
  public static let sideInset = 3

  /// The dot columns the word itself occupies: 11 glyphs and the 10 gaps.
  public static var wordColumns: Int {
    word.count * glyphWidth + max(word.count - 1, 0) * letterSpacing
  }

  /// The wide field: 9 rows at a 3 pt pitch fill 27 pt of the 30 pt capsule,
  /// and the word plus its insets fill the length.
  public static let wideGrid = HUDDotGrid(rows: 9, columns: wordColumns + 2 * sideInset)
  /// The upright field: the same 9 columns across a 30 pt capsule, 15 rows
  /// (45 pt) down it.
  public static let tallGrid = HUDDotGrid(rows: 15, columns: 9)

  /// The dot-matrix pitch, the same 3 pt the other styles use, and the padding
  /// that nests the field's rounded ends concentrically in the capsule's caps.
  public static let pitch: Double = 3
  static let fieldInset: Double = 1.5

  /// The word's top row: 5 rows centred in the 9-row wide field.
  public static var wordTop: Int { (wideGrid.rows - glyphHeight) / 2 }

  public static func grid(position: HUDPosition) -> HUDDotGrid {
    position.isVertical ? tallGrid : wideGrid
  }

  /// The 30 pt capsule's field and insets: edge to edge, like every other
  /// dot-matrix pill. The horizontal capsule is wider than the recording
  /// pill's because it spells a word; the upright one is a slim 30 × 48 pt.
  public static func layout(position: HUDPosition) -> HUDDotLayout {
    HUDDotLayout(grid: grid(position: position), pitch: pitch,
                 top: fieldInset, leading: fieldInset,
                 bottom: fieldInset, trailing: fieldInset,
                 timerSpacing: 0, timerMaxWidth: nil)
  }

  // MARK: Font

  /// The 5 × 5 dot-matrix font: one string per row, `#` lit. Each letter is a
  /// distinct silhouette at 3 pt — R keeps its leg, A its crossbar, C stays
  /// open on the right where G closes it, B a closed lower bowl where R opens.
  static let font: [Character: [String]] = [
    "T": ["#####", "..#..", "..#..", "..#..", "..#.."],
    "R": ["####.", "#...#", "####.", "#..#.", "#...#"],
    "A": [".###.", "#...#", "#####", "#...#", "#...#"],
    "N": ["#...#", "##..#", "#.#.#", "#..##", "#...#"],
    "S": [".####", "#....", ".###.", "....#", "####."],
    "C": [".####", "#....", "#....", "#....", ".####"],
    "I": ["#####", "..#..", "..#..", "..#..", "#####"],
    "B": ["####.", "#...#", "####.", "#...#", "####."],
    "G": [".####", "#....", "#.###", "#...#", ".###."],
  ]

  /// One letter's bitmap, row-major, `glyphHeight` rows of `glyphWidth` dots.
  /// An unknown letter is blank rather than a crash.
  public static func glyph(_ letter: Character) -> [[Bool]] {
    let rows = font[letter] ?? []
    return (0..<glyphHeight).map { row in
      let characters = row < rows.count ? Array(rows[row]) : []
      return (0..<glyphWidth).map { column in
        column < characters.count && characters[column] == "#"
      }
    }
  }

  /// The whole word pre-composed into one `wordColumns × glyphHeight` bitmap,
  /// so a 30 fps canvas costs one lookup per dot instead of a glyph lookup.
  static let wordBitmap: [Bool] = {
    var bitmap = [Bool](repeating: false, count: wordColumns * glyphHeight)
    for (index, letter) in word.enumerated() {
      let cells = glyph(letter)
      let left = index * (glyphWidth + letterSpacing)
      for row in 0..<glyphHeight {
        for column in 0..<glyphWidth where cells[row][column] {
          bitmap[row * wordColumns + left + column] = true
        }
      }
    }
    return bitmap
  }()

  /// Whether the word lights this dot of the wide field.
  public static func isGlyphDot(row: Int, column: Int) -> Bool {
    let left = column - sideInset
    let top = row - wordTop
    guard left >= 0, left < wordColumns, top >= 0, top < glyphHeight else { return false }
    return wordBitmap[top * wordColumns + left]
  }

  /// Every dot the word lights in `grid`, row-major: an upright field spells
  /// nothing, so it has none.
  public static func glyphDots(in grid: HUDDotGrid) -> [Int] {
    guard grid.isWide else { return [] }
    return grid.indices.filter { isGlyphDot(row: grid.row(of: $0), column: grid.column(of: $0)) }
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
  /// The dimmest a letter dot ever draws: far above the backdrop, and at full
  /// opacity once the ramp paints it.
  public static let letterFloor: Float = 0.76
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
  /// (bottom/top), or the breathing dot column (left/right).
  public static func frame(at time: Double, position: HUDPosition) -> HUDDotFrame {
    position.isVertical ? tallFrame(at: time) : wideFrame(at: time)
  }

  /// Reduce Motion: one crisp, bright, static pose — no breath, no wave, no
  /// time.
  public static func stillFrame(position: HUDPosition) -> HUDDotFrame {
    position.isVertical ? tallFrame(at: 0, still: true) : wideFrame(at: 0, still: true)
  }

  /// The horizontal pill: the dim dot-matrix backdrop, the word on top of it,
  /// and a glow wave travelling through the letters while the whole word
  /// breathes. A dot's heat runs from deep ember away from the wave to
  /// cream-gold at its crest, and its intensity never falls to the backdrop's.
  static func wideFrame(at time: Double, still: Bool = false) -> HUDDotFrame {
    let grid = wideGrid
    let mask = HUDDotMatrix.capsuleMask(grid)
    var frame = HUDDotFrame(grid: grid)
    for index in grid.indices {
      frame.set(HUDDot(backdrop * mask[index], tint: .ember), at: index)
    }
    let brightness = still ? 1 : breath(at: time)
    let origin = glow(at: time)
    for row in 0..<grid.rows {
      for column in 0..<grid.columns where isGlyphDot(row: row, column: column) {
        let u = (Double(column) + 0.5) / Double(grid.columns)
        let glow = still ? Double(stillHeat) : wave(at: u, origin: origin)
        let intensity = brightness * (Double(letterFloor) + (1 - Double(letterFloor)) * glow)
        let heat = still ? Double(stillHeat) : 0.08 + 0.92 * glow * brightness
        let index = grid.index(row: row, column: column)
        frame.set(HUDDot(Float(intensity) * mask[index], tint: .ember, heat: Float(heat)),
                  at: index)
      }
    }
    return frame
  }

  /// The upright pill: a mirrored dot column that breathes wider and narrower,
  /// with a band of light travelling down it. Bars rather than a word — a 30 pt
  /// wide capsule has no room for 12 letters at this pitch.
  static func tallFrame(at time: Double, still: Bool = false) -> HUDDotFrame {
    let grid = tallGrid
    let mask = HUDDotMatrix.capsuleMask(grid)
    var frame = HUDDotFrame(grid: grid)
    for index in grid.indices {
      frame.set(HUDDot(backdrop * mask[index], tint: .ember), at: index)
    }
    let t = sanitised(time)
    let brightness = still ? 1 : breath(at: t)
    let length = grid.length
    let thickness = grid.thickness
    let centreColumn = Double(thickness - 1) / 2
    let centreRow = Double(length - 1) / 2
    let pulse = still ? 0.5 : bandStart + bandSpan * fractional(t / wavePeriod)
    for column in 0..<thickness {
      // A soft dome across the capsule: the middle column reaches furthest.
      let reach = 1 - abs(Double(column) - centreColumn) / (centreColumn + 0.5)
      let profile = pow(max(reach, 0), columnProfile)
      let half = minHalfLength + (maxHalfLength - minHalfLength) * profile * brightness
      for row in 0..<length {
        let distance = abs(Double(row) - centreRow)
        guard distance <= half else { continue }
        // A dot at the tip of its bar is dimmer than one at the middle, so the
        // column's edge stays soft instead of ending on a hard row.
        let core = 1 - distance / half
        let u = (Double(row) + 0.5) / Double(length)
        let band = travellingBand(at: u, position: pulse)
        // The dome decides how bright a dot is, the travelling band mostly how
        // hot: the whole row of dots the band passes burns gold together.
        let intensity = Float(min(1, brightness * (0.52 + 0.48 * core) * (0.86 + 0.14 * band)))
        let heat = Float(min(1, brightness * (0.08 + 0.92 * band)))
        let index = grid.index(row: row, column: column)
        frame.set(HUDDot((backdrop + (1 - backdrop) * intensity) * mask[index],
                         tint: .ember, heat: heat), at: index)
      }
    }
    return frame
  }

  // MARK: Upright column

  /// The shortest and longest half-column, in dots: the edge columns' 1.4 dots
  /// keep clear of the capsule's rounded ends, the middle column's 5.2 fill it.
  static let minHalfLength: Double = 1.4
  static let maxHalfLength: Double = 5.2
  /// How sharply the column domes from its middle out to its edges.
  static let columnProfile: Double = 1.3
  /// The travelling band's half-width, as a share of the pill's length.
  static let bandWidth: Double = 0.24
  /// Where the band starts and how far it travels along the pill: inside the
  /// bars' own ends, so it is always seen against lit dots, never the caps.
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
