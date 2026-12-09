import AppKit
import KhulumaCore
import SwiftUI

/// The on-screen marker (Settings › Recording › Show on-screen indicator): a
/// dark capsule that floats above everything, on the edge chosen in
/// Settings › Recording › Indicator position. It never takes focus and never
/// intercepts the mouse, so delivery still pastes into the app in front.
final class RecordingHUD {
  /// Transparent padding around the capsule inside the panel (see
  /// `HUDPlacement`).
  static let margin: CGFloat = HUDPlacement.margin

  /// Driven on main only (AppController's status updates and its timers).
  final class Model: ObservableObject {
    enum State: Equatable {
      case hidden
      /// Empty levels = Reduce Motion: the view shows a still dot.
      case recording(elapsed: String, levels: [Float])
      case processing
      case error(String)
    }
    @Published var state: State
    /// Which edge of the screen the capsule is anchored to.
    @Published var position: HUDPosition = .bottom
    /// The elapsed time on the capsule; off leaves just the waveform.
    @Published var showTimer = true
    /// How the capsule draws the live voice: ember bars, or one of the
    /// dot-matrix themes (Settings › Recording › Indicator style).
    @Published var style: HUDStyle = .bars
    /// The freshest level, read by the dot-matrix canvas. Deliberately not
    /// `@Published`: 30 Hz metering must not invalidate the view tree that the
    /// canvas animates itself at 30 fps.
    let liveLevel = LiveLevel()
    /// The dot-matrix simulations, held beside `liveLevel` for the same
    /// reason: the canvas animates itself, so this is never view state (the
    /// Command Line Tools build has no `@State` macro plugin either).
    let dotMatrixScene = DotMatrixSceneBox()
    init(state: State = .hidden) { self.state = state }

    /// A plain box the canvas reads instead of an observable property.
    final class LiveLevel {
      var value: Float = 0
    }
  }

  private let model = Model()
  private var panel: NSPanel?
  private var ticker: Timer?
  private var hideAfter: Timer?
  private var startedAt: Double?
  /// A re-layout is already queued for this run loop turn.
  private var reflowScheduled = false
  /// The elapsed text last drawn: the capsule only changes width with it.
  private var shownElapsed = ""
  /// A fade-out is in flight, and its id, so a `show()` during it wins.
  private var hiding = false
  private var hideGeneration: UInt64 = 0
  /// The indicator polls this while recording (the recorder's level).
  var level: () -> Float = { 0 }
  private var levels = LevelHistory(count: 9)
  /// The live ticker polls levels; under Reduce Motion it ticks elapsed only.
  private var metering = false

  /// Driven from `refreshStatus()`. `startedAt` is monotonic ms.
  func update(phase: ActivityStatus.Phase, recordingStartedAt: Double?, enabled: Bool,
              position: HUDPosition = .bottom, showTimer: Bool = true,
              style: HUDStyle = .bars) {
    startedAt = recordingStartedAt
    configure(position: position, showTimer: showTimer, style: style)
    guard enabled else { hide(); return }
    switch phase {
    case .recording:
      hideAfter?.invalidate(); hideAfter = nil
      metering = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      // A take starting, or changing back into recording, can resize the
      // capsule; `tick` only re-anchors when the digits (and so the width) do.
      let entering: Bool
      if case .recording = model.state { entering = false } else { entering = true }
      if entering {
        // A new take starts its own simulation, never the last take's frame
        // time or a half-played yarn cat; reset before `show` lays the panel
        // out, so its first frame is not the last take's.
        model.dotMatrixScene.reset()
      }
      tick()
      // 15 Hz while metering (30 Hz for the dot-matrix styles; common modes, so an open menu can't stall it);
      // 0.5 s for the elapsed time alone; none at all when neither the bars
      // nor the timer can change (Reduce Motion with the timer off).
      if ticker == nil || ticker?.timeInterval != recordingInterval {
        startTicker(interval: recordingInterval)
      }
      show()
      if entering { scheduleReflow() }
    case .processing:
      stopTicker()
      hideAfter?.invalidate(); hideAfter = nil
      model.state = .processing
      show()
      scheduleReflow()
    case .error(let message):
      stopTicker()
      model.state = .error(message)
      show()
      scheduleReflow()
      hideAfter?.invalidate()
      hideAfter = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
        self?.hide()
      }
    case .ready:
      hide()
    }
  }

  /// The settings that shape the capsule. A change while it is on screen
  /// resizes and re-anchors it at once; a hidden one, or one already faded
  /// out, is left for `update` to place, so a dismissed error can't come back
  /// on a settings reload.
  func configure(position: HUDPosition, showTimer: Bool, style: HUDStyle = .bars) {
    guard model.position != position || model.showTimer != showTimer || model.style != style else {
      return
    }
    let wasDotMatrix = model.style.isDotMatrix
    let changedFrame = model.style != style || model.position != position
    model.position = position
    model.showTimer = showTimer
    model.style = style
    // A different style or edge draws a different grid: start its simulation
    // afresh rather than carrying the other one's dots across.
    if changedFrame { model.dotMatrixScene.reset() }
    // Reduce Motion with the timer off needs no ticker, and the timer alone
    // needs the slow one.
    if case .recording = model.state,
       ticker == nil || ticker?.timeInterval != recordingInterval {
      startTicker(interval: recordingInterval)
    }
    // A dot-matrix take only publishes its state on entry or a timer change,
    // so the bars need a frame at once when the style comes back to them.
    if wasDotMatrix, !style.isDotMatrix, case .recording = model.state {
      tick()
    }
    guard model.state != .hidden, !hiding, panel?.isVisible == true else { return }
    scheduleReflow()
  }

  /// How often the recording capsule must be redrawn, nil when it can't change.
  private var recordingInterval: TimeInterval? {
    // The dot-matrix canvas draws at 30 fps and replays the voice along the
    // pill, so it meters at 30 Hz to catch each syllable's onset; the bars
    // keep their 15 Hz cadence.
    if metering { return model.style.isDotMatrix ? 1.0 / 30 : 1.0 / 15 }
    return model.showTimer ? 0.5 : nil
  }

  private func tick() {
    guard let startedAt else { return }
    let seconds = max(0, Int((monotonicMs() - startedAt) / 1000))
    let elapsed = String(format: "%d:%02d", seconds / 60, seconds % 60)
    let entering: Bool
    if case .recording = model.state { entering = false } else { entering = true }
    let elapsedChanged = shownElapsed != elapsed
    // A tick moves the bars but not the capsule's edge; only a longer timer
    // (9:59 → 10:00, and only while it is shown) changes the width.
    let wider = model.showTimer && shownElapsed.count != elapsed.count
    shownElapsed = elapsed
    if metering {
      let current = level()
      // The dot-matrix canvas reads this itself; the bars read the history
      // (still pushed here, so switching back to Bars has live bars at once).
      model.liveLevel.value = current
      levels.push(current)
    } else {
      model.liveLevel.value = 0
    }
    // A dot-matrix style animates itself and reads `liveLevel`, so metering
    // must not publish a new state 30 times a second: only entry, a changed
    // timer or the bars (which do need every level) republish the model.
    if !model.style.isDotMatrix || entering || elapsedChanged {
      // The dot-matrix styles don't read the history, so they don't carry it.
      model.state = .recording(elapsed: elapsed,
                               levels: metering && !model.style.isDotMatrix ? levels.levels : [])
    }
    if wider { scheduleReflow() }
  }

  private func startTicker(interval: TimeInterval?) {
    ticker?.invalidate()
    ticker = nil
    guard let interval else { return }
    let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(timer, forMode: .common)
    ticker = timer
  }

  private func stopTicker() {
    ticker?.invalidate()
    ticker = nil
    metering = false
  }

  /// Re-anchors once SwiftUI has applied the new content, so the capsule
  /// never drifts off its edge as the timer or the waveform changes width.
  private func scheduleReflow() {
    guard !reflowScheduled else { return }
    reflowScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.reflowScheduled = false
      guard self.model.state != .hidden, !self.hiding,
            let panel = self.panel, panel.isVisible else { return }
      self.place(panel)
    }
  }

  private func show() {
    hideGeneration &+= 1
    let wasHiding = hiding
    hiding = false
    let panel = panel ?? makePanel()
    if !panel.isVisible { panel.alphaValue = 0 }
    place(panel)
    if !panel.isVisible { panel.orderFrontRegardless() }
    // Fade in whenever it wasn't fully there: the first show, or a fade-out
    // that an update just interrupted.
    if wasHiding || panel.alphaValue < 1 {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.15
        panel.animator().alphaValue = 1
      }
    }
  }

  private func hide() {
    hideGeneration &+= 1
    let gen = hideGeneration
    hiding = true
    stopTicker()
    hideAfter?.invalidate(); hideAfter = nil
    model.state = .hidden
    model.dotMatrixScene.reset()
    guard let panel, panel.isVisible else {
      hiding = false
      return
    }
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = 0.15
      panel.animator().alphaValue = 0
    }, completionHandler: { [weak self, weak panel] in
      // A show during the fade owns the panel again; only the latest hide
      // takes it off screen.
      guard let self, let panel, self.hideGeneration == gen, self.model.state == .hidden else { return }
      panel.orderOut(nil)
      self.hiding = false
    })
  }

  private func makePanel() -> NSPanel {
    // The margin makes room for the capsule's shadow; the view itself draws
    // no background, so nothing shows around the capsule.
    let hosting = NSHostingView(rootView: RecordingHUDView(model: model).padding(Self.margin))
    let panel = HUDPanel(contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                         styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
    panel.level = .statusBar
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.contentView = hosting
    self.panel = panel
    return panel
  }

  /// The capsule — not the panel — anchored by `HUDPlacement` on the display
  /// it already lives on, so a pointer drifting to another screen mid-take
  /// never teleports it. Only a hidden panel is placed under the pointer.
  private func place(_ panel: NSPanel) {
    guard let hosting = panel.contentView else { return }
    hosting.layoutSubtreeIfNeeded()
    let size = hosting.fittingSize
    let anchored = panel.isVisible && !hiding
    let screen = anchored ? (panel.screen ?? screenUnderPointer()) : screenUnderPointer()
    guard let frame = screen?.visibleFrame else { return }
    let origin = HUDPlacement.origin(panelSize: size, visibleFrame: frame,
                                     position: model.position, margin: Self.margin)
    // One atomic geometry change: a resize and a move never show as two.
    let target = NSRect(origin: origin, size: size)
    if panel.frame != target { panel.setFrame(target, display: true) }
  }

  /// The display under the pointer: where a fresh capsule appears.
  private func screenUnderPointer() -> NSScreen? {
    let mouse = NSEvent.mouseLocation
    return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
  }
}

/// Borderless and non-activating: it can never take key or main status.
private final class HUDPanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

/// The capsule itself. One dark look in both appearances, like the system's
/// own HUDs, since it floats over other apps' content. A bottom or top
/// position is a horizontal capsule; a left or right one stands upright.
struct RecordingHUDView: View {
  @ObservedObject var model: RecordingHUD.Model

  /// A side edge stands the capsule upright.
  private var vertical: Bool { model.position.isVertical }

  var body: some View {
    Group {
      switch model.state {
      case .hidden:
        EmptyView()
      case .recording(let elapsed, let levels):
        recording(elapsed: elapsed, levels: levels)
      case .processing:
        processing
      case .error(let message):
        failure(message)
      }
    }
    .accessibilityElement(children: .combine)
  }

  // MARK: Recording

  @ViewBuilder
  private func recording(elapsed: String, levels: [Float]) -> some View {
    let label = model.showTimer ? "Recording, \(elapsed)" : "Recording"
    if model.style.isDotMatrix {
      dotMatrix(elapsed: elapsed)
        .accessibilityLabel(label)
    } else if vertical {
      // A slim upright pill: the bars stacked top to bottom, the compact
      // timer beneath them.
      pill {
        VStack(spacing: 6) {
          RecordingWaveformView(levels: levels, orientation: .vertical)
          if model.showTimer { elapsedText(elapsed, size: 10) }
        }
        .padding(.horizontal, 8)
        // Room for a long timer (10:00, 100:00) clear of the capsule's curve.
        .padding(.vertical, 12)
      }
      .accessibilityLabel(label)
    } else {
      pill {
        HStack(spacing: 8) {
          RecordingWaveformView(levels: levels, orientation: .horizontal)
          if model.showTimer { elapsedText(elapsed, size: 12.5) }
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
      }
      .accessibilityLabel(label)
    }
  }

  /// The dot-matrix styles: a matte-black pill with the grid, and the same
  /// timer beside (horizontal) or beneath (upright) it, laid out by
  /// `HUDDotMatrix.layout`.
  @ViewBuilder
  private func dotMatrix(elapsed: String) -> some View {
    let layout = HUDDotMatrix.layout(for: model.style, position: model.position,
                                     showTimer: model.showTimer)
    let dots = RecordingHUDDotMatrixView(style: model.style, position: model.position,
                                         layout: layout, level: model.liveLevel,
                                         scene: model.dotMatrixScene)
    let insets = EdgeInsets(top: layout.top, leading: layout.leading,
                            bottom: layout.bottom, trailing: layout.trailing)
    if vertical {
      dotMatrixPill {
        VStack(spacing: layout.timerSpacing) {
          dots
          if model.showTimer {
            elapsedText(elapsed, size: 10)
              .lineLimit(1)
              .minimumScaleFactor(0.5)
              .frame(maxWidth: layout.timerMaxWidth.map { CGFloat($0) })
          }
        }
        .padding(insets)
      }
    } else {
      dotMatrixPill {
        HStack(spacing: layout.timerSpacing) {
          dots
          if model.showTimer { elapsedText(elapsed, size: 12.5) }
        }
        .padding(insets)
      }
    }
  }

  private func dotMatrixPill<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content().modifier(DotMatrixPill())
  }

  private func elapsedText(_ elapsed: String, size: CGFloat) -> some View {
    Text(elapsed)
      .font(.system(size: size, weight: .medium).monospacedDigit())
      .foregroundStyle(.white.opacity(0.92))
  }

  // MARK: Processing

  @ViewBuilder
  private var processing: some View {
    if vertical {
      // Upright: a compact round pill with just the spinner.
      pill {
        SpinnerArc()
          .padding(8)
      }
      .accessibilityLabel("Transcribing")
    } else {
      pill {
        HStack(spacing: 8) {
          SpinnerArc()
          Text("Transcribing")
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.white.opacity(0.92))
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
      }
    }
  }

  // MARK: Error

  /// Readable at any edge: a horizontal capsule, anchored by the panel.
  private func failure(_ message: String) -> some View {
    pill(fits: false) {
      HStack(spacing: 8) {
        Image(systemName: "exclamationmark.triangle.fill")
          .font(.system(size: 11))
          .foregroundStyle(Ember.accent)
        Text(message)
          .font(.system(size: 12.5, weight: .medium))
          .foregroundStyle(.white.opacity(0.92))
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(maxWidth: 320, alignment: .leading)
      }
      .padding(.horizontal, 12)
      .frame(height: 30)
    }
  }

  /// `fits` pins the content to its ideal size; error text is capped instead
  /// so a long message can't stretch the capsule across the screen. The
  /// capsule follows its content, so an upright pill needs no separate shape.
  private func pill<Content: View>(fits: Bool = true, @ViewBuilder _ content: () -> Content) -> some View {
    content()
      .modifier(FitIf(fits))
      .background(Capsule().fill(Color(red: 0.11, green: 0.11, blue: 0.12).opacity(0.94)))
      .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
      .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
      .environment(\.colorScheme, .dark)
  }

  /// The processing arc: a white trim spinning once every 0.9 s, still
  /// under Reduce Motion.
  private struct SpinnerArc: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
      if reduceMotion {
        arc(angle: 0)
      } else {
        TimelineView(.animation) { context in
          arc(angle: context.date.timeIntervalSinceReferenceDate * 400)
        }
      }
    }

    private func arc(angle: Double) -> some View {
      Circle()
        .trim(from: 0, to: 0.7)
        .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        .frame(width: 12, height: 12)
        .rotationEffect(.degrees(angle.truncatingRemainder(dividingBy: 360)))
    }
  }

  private struct FitIf: ViewModifier {
    let fits: Bool
    init(_ fits: Bool) { self.fits = fits }
    func body(content: Content) -> some View {
      if fits { content.fixedSize() } else { content }
    }
  }
}

/// The live waveform in the indicator, or a still dot under Reduce Motion.
///
/// The `bars` style: ember bars whose fill runs along the bar, base to tip.
/// `Orientation` owns only the geometry and the fill, and the pills above own
/// only the space around it. The dot-matrix styles share one canvas instead
/// (`RecordingHUDDotMatrixView`), so a new character never touches this view.
struct RecordingWaveformView: View {
  enum Orientation {
    case horizontal, vertical
  }

  let levels: [Float]
  let orientation: Orientation

  var body: some View {
    if levels.isEmpty {
      // Reduce Motion: a still dot where the bars would be.
      Circle().fill(Ember.red).frame(width: 8, height: 8)
    } else if orientation == .vertical {
      VStack(alignment: .center, spacing: metrics.gap) {
        ForEach(levels.indices, id: \.self) { index in bar(levels[index]) }
      }
      .frame(width: metrics.maxLength)
      .animation(.linear(duration: 1.0 / 15), value: levels)
    } else {
      HStack(alignment: .center, spacing: metrics.gap) {
        ForEach(levels.indices, id: \.self) { index in bar(levels[index]) }
      }
      .frame(height: metrics.maxLength)
      .animation(.linear(duration: 1.0 / 15), value: levels)
    }
  }

  /// One bar: `thickness` across, growing along the row or column with the
  /// level.
  private func bar(_ level: Float) -> some View {
    let length = metrics.minLength + CGFloat(level) * metrics.travel
    return Capsule()
      .fill(fill)
      .frame(width: orientation == .vertical ? length : metrics.thickness,
             height: orientation == .vertical ? metrics.thickness : length)
  }

  /// Base to tip, using the theme's ramps: bottom to top for the horizontal
  /// capsule, left to right for the upright one.
  private var fill: LinearGradient {
    orientation == .vertical ? Ember.horizontal : Ember.vertical
  }

  private var metrics: Metrics {
    orientation == .vertical ? .vertical : .horizontal
  }

  /// Bar geometry for one orientation.
  private struct Metrics {
    /// Across the bar.
    let thickness: CGFloat
    /// Between bars.
    let gap: CGFloat
    let minLength: CGFloat
    let maxLength: CGFloat
    /// How far a full level stretches the bar past `minLength`.
    var travel: CGFloat { maxLength - minLength }

    /// Nine bars in a 30 pt tall capsule.
    static let horizontal = Metrics(thickness: 2.5, gap: 2, minLength: 3, maxLength: 14)
    /// Nine bars across a slim upright capsule: more spaced and further
    /// reaching than the horizontal style, so the column carries its weight.
    static let vertical = Metrics(thickness: 2.5, gap: 2.5, minLength: 4, maxLength: 16)
  }
}
