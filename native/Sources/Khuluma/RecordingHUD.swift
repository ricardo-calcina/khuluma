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
      /// The capsule is live. The style draws itself from `liveLevel` through
      /// `barsScene` (Bars) or `dotMatrixScene` (the dot-matrix styles), so both animate at
      /// 30 fps without the state changing frame by frame.
      case recording(elapsed: String)
      case processing
      case error(String)
      /// A short-lived answer — Cancelled, No Speech — drawn by
      /// `RecordingHUDOutcomeView` for about a second, then gone.
      case outcome(HUDTransientKind)
    }
    @Published var state: State
    /// Which edge of the screen the capsule is anchored to.
    @Published var position: HUDPosition = .bottom
    /// The elapsed time on the capsule; off leaves just the waveform.
    @Published var showTimer = true
    /// How the capsule draws the live voice: the bars, one of the dot-matrix
    /// themes, or the sine wave (Settings › Recording › Indicator style).
    @Published var style: HUDStyle = .bars
    /// Which ramp every style burns with, the bars included (Settings ›
    /// Recording › Indicator colour). Only the colours change; the simulation
    /// does not.
    @Published var palette: HUDPalette = .ember
    @Published var finish = PillFinish()
    /// How the transcribing pill sets its word (Settings › Recording ›
    /// Transcribing label): `Transcribing` or `TRANSCRIBING`. Only the glyphs
    /// change; the capsule never resizes.
    @Published var transcribingStyle: HUDTranscribingStyle = .roundFace
    @Published var transcribingCasing: HUDTranscribingCasing = .title
    /// How a discarded take says goodbye (Settings › Recording › Cancelled
    /// indicator).
    @Published var cancelStyle: HUDCancelStyle = .pulseX
    /// How a silent take says so (Settings › Recording › No speech indicator).
    @Published var noSpeechStyle: HUDNoSpeechStyle = .flatline
    /// The take is locked (hold-to-talk double tap): the padlock leads every
    /// style's field.
    @Published var locked = false
    /// The freshest level, read by the bars and dot-matrix canvases. Deliberately not
    /// `@Published`: 30 Hz metering must not invalidate the view tree that the
    /// canvas animates itself at 30 fps.
    let liveLevel = LiveLevel()
    /// The dot-matrix simulations, held beside `liveLevel` for the same
    /// reason: the canvas animates itself, so this is never view state (the
    /// Command Line Tools build has no `@State` macro plugin either).
    let dotMatrixScene = DotMatrixSceneBox()
    /// The bars' simulation, held beside them for the same reason.
    let barsScene = BarsSceneBox()
    /// The transient answer's hold and frame time.
    let outcomeScene = OutcomeSceneBox()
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
  /// The live ticker polls levels; under Reduce Motion it ticks elapsed only.
  private var metering = false
  /// Whether Settings › Recording › Show on-screen indicator is on: a
  /// transient answer never appears on a hidden indicator.
  private var enabled = true
  /// The transient answer's auto-hide, so a new take or a settings change can
  /// take the capsule back at once.
  private var outcomeTimer: Timer?

  /// Driven from `refreshStatus()`. `startedAt` is monotonic ms.
  func update(phase: ActivityStatus.Phase, recordingStartedAt: Double?, enabled: Bool,
              position: HUDPosition = .bottom, showTimer: Bool = true,
              style: HUDStyle = .bars, palette: HUDPalette = .ember,
              finish: PillFinish = PillFinish(),
              transcribingStyle: HUDTranscribingStyle = .roundFace,
              transcribingCasing: HUDTranscribingCasing = .title,
              cancelStyle: HUDCancelStyle = .pulseX,
              noSpeechStyle: HUDNoSpeechStyle = .flatline, locked: Bool = false) {
    startedAt = recordingStartedAt
    self.enabled = enabled
    // A locked take grows the capsule by the padlock's strip, so a lock that
    // arrives or goes mid-take re-anchors the panel.
    let lockChanged = model.locked != locked
    if lockChanged { model.locked = locked }
    configure(position: position, showTimer: showTimer, style: style, palette: palette, finish: finish,
              transcribingStyle: transcribingStyle,
              transcribingCasing: transcribingCasing, cancelStyle: cancelStyle,
              noSpeechStyle: noSpeechStyle)
    guard enabled else { endOutcome(); hide(); return }
    if lockChanged, !hiding, panel?.isVisible == true { scheduleReflow() }
    // A status refresh that says nothing new must not cut a transient answer
    // short: only a take starting, or an error worth more, replaces it.
    if case .outcome = model.state {
      switch phase {
      case .recording, .error: endOutcome()
      case .ready, .processing: return
      }
    }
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
        model.barsScene.reset()
      }
      tick()
      // 30 Hz while metering, for every live style (common modes, so an open
      // menu can't stall it); 0.5 s for the elapsed time alone; none at all
      // when neither the bars nor the timer can change (Reduce Motion with the
      // timer off).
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

  // MARK: Transient answers

  /// Shows a short-lived answer — Cancelled, No Speech — in place of the
  /// recording pill for about a second, then fades it away. A take starting
  /// during it replaces it immediately (`update` ends it).
  func showOutcome(_ kind: HUDTransientKind) {
    guard enabled else { return }
    // A live take always wins: a transient answer never covers a recording
    // that has already started in its place.
    if case .recording = model.state { return }
    endOutcome()
    hideAfter?.invalidate()
    hideAfter = nil
    stopTicker()
    model.outcomeScene.start(kind)
    model.state = .outcome(kind)
    show()
    scheduleReflow()
    let timer = Timer(timeInterval: HUDOutcomeHold.duration, repeats: false) { [weak self] _ in
      self?.hide()
    }
    RunLoop.main.add(timer, forMode: .common)
    outcomeTimer = timer
  }

  /// Ends a transient answer: its timer, its frame clock and, if it was what
  /// the capsule was showing, the capsule itself.
  private func endOutcome() {
    outcomeTimer?.invalidate()
    outcomeTimer = nil
    model.outcomeScene.reset()
    if case .outcome = model.state { model.state = .hidden }
  }

  /// The settings that shape the capsule. A change while it is on screen
  /// resizes and re-anchors it at once; a hidden one, or one already faded
  /// out, is left for `update` to place, so a dismissed error can't come back
  /// on a settings reload.
  func configure(position: HUDPosition, showTimer: Bool, style: HUDStyle = .bars,
                 palette: HUDPalette = .ember,
                 finish: PillFinish = PillFinish(),
                 transcribingStyle: HUDTranscribingStyle = .roundFace,
                 transcribingCasing: HUDTranscribingCasing = .title,
                 cancelStyle: HUDCancelStyle = .pulseX,
                 noSpeechStyle: HUDNoSpeechStyle = .flatline) {
    guard model.position != position || model.showTimer != showTimer || model.style != style
            || model.palette != palette || model.finish != finish
            || model.transcribingStyle != transcribingStyle
            || model.transcribingCasing != transcribingCasing
            || model.cancelStyle != cancelStyle
            || model.noSpeechStyle != noSpeechStyle else {
      return
    }
    let changedFrame = model.style != style || model.position != position
    let changedShape = changedFrame || model.showTimer != showTimer
      || model.cancelStyle != cancelStyle || model.noSpeechStyle != noSpeechStyle
    model.position = position
    model.showTimer = showTimer
    model.style = style
    model.palette = palette
    model.finish = finish
    model.transcribingStyle = transcribingStyle
    model.transcribingCasing = transcribingCasing
    model.cancelStyle = cancelStyle
    model.noSpeechStyle = noSpeechStyle
    // A different style or edge draws a different grid: start its simulation
    // afresh rather than carrying the other one's dots across.
    if changedFrame {
      model.dotMatrixScene.reset()
      model.barsScene.reset()
    }
    // Reduce Motion with the timer off needs no ticker, and the timer alone
    // needs the slow one.
    if case .recording = model.state,
       ticker == nil || ticker?.timeInterval != recordingInterval {
      startTicker(interval: recordingInterval)
    }
    // A palette repaints the same dots: the capsule keeps its size and place.
    // A casing is the same capsule too — only the glyphs inside it change.
    guard changedShape else { return }
    guard model.state != .hidden, !hiding, panel?.isVisible == true else { return }
    scheduleReflow()
  }

  /// How often the recording capsule must be redrawn, nil when it can't change.
  private var recordingInterval: TimeInterval? {
    // Both live styles draw at 30 fps and meter at 30 Hz, so each canvas frame
    // gets a fresh syllable onset; nothing is published, the canvas animates
    // itself.
    if metering { return 1.0 / 30 }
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
    // The styles read this plain box themselves while their canvas animates;
    // it is deliberately not `@Published`, so 30 Hz metering never invalidates
    // the view tree.
    model.liveLevel.value = metering ? level() : 0
    // Only entry or a changed timer needs a new state: the voice is the
    // canvas's own business.
    if entering || elapsedChanged {
      model.state = .recording(elapsed: elapsed)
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
    endOutcome()
    model.state = .hidden
    model.dotMatrixScene.reset()
    model.barsScene.reset()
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
      case .recording(let elapsed):
        recording(elapsed: elapsed)
      case .processing:
        processing
      case .error(let message):
        failure(message)
      case .outcome(let kind):
        outcome(kind)
      }
    }
    .environment(\.pillFinish, model.finish)
    .accessibilityElement(children: .combine)
  }

  // MARK: Recording

  @ViewBuilder
  private func recording(elapsed: String) -> some View {
    let label = model.showTimer ? "Recording, \(elapsed)" : "Recording"
    if model.style.isDotMatrix {
      dotMatrix(elapsed: elapsed)
        .accessibilityLabel(label)
    } else {
      bars(elapsed: elapsed)
        .accessibilityLabel(label)
    }
  }

  /// The `bars` style: the bars beside (horizontal) or above (upright) the
  /// timer, sized by `HUDBarLayout` so they fill the capsule without touching
  /// it. The bars animate themselves, so the timer is the only thing here that
  /// changes with the state.
  @ViewBuilder
  private func bars(elapsed: String) -> some View {
    if vertical {
      pill {
        VStack(spacing: HUDLockBadge.spacing(for: model.position)) {
          if model.locked { lockBadge }
          VStack(spacing: 6) {
            barField(.vertical)
            if model.showTimer {
              elapsedText(elapsed, size: 10)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: CGFloat(HUDBarLayout.uprightTimerMaxWidth))
            }
          }
        }
        // Room for a long timer (10:00, 100:00) clear of the capsule's curve.
        .padding(.vertical, CGFloat(HUDBarLayout.axisInset))
      }
    } else {
      pill {
        HStack(spacing: HUDLockBadge.spacing(for: model.position)) {
          if model.locked { lockBadge }
          barField(.horizontal)
          if model.showTimer { elapsedText(elapsed, size: 12.5) }
        }
        .padding(.horizontal, CGFloat(HUDBarLayout.axisInset))
        .frame(height: CGFloat(HUDBarLayout.capsuleThickness))
      }
    }
  }

  /// The hold-to-talk padlock beside whichever style is live: the 5 × 7
  /// dot-matrix matrix from `HUDLockBadge`, in the palette's own dots.
  private var lockBadge: some View {
    RecordingHUDLockBadge(palette: model.palette)
  }

  /// The live bars canvas. Its own view so the harness's generated shim can
  /// swap it for a fixed frame without touching the pill composition.
  private func barField(_ orientation: HUDBarOrientation) -> some View {
    RecordingWaveformView(orientation: orientation, palette: model.palette,
                          level: model.liveLevel, scene: model.barsScene)
  }

  /// The dot-matrix styles: a matte-black pill with the grid, and the same
  /// timer beside (horizontal) or beneath (upright) it, laid out by
  /// `HUDDotMatrix.layout`.
  @ViewBuilder
  private func dotMatrix(elapsed: String) -> some View {
    let layout = HUDDotMatrix.layout(for: model.style, position: model.position,
                                     showTimer: model.showTimer, locked: model.locked)
    let dots = RecordingHUDDotMatrixView(style: model.style, position: model.position,
                                         layout: layout, palette: model.style.artworkPalette(model.palette),
                                         level: model.liveLevel,
                                         scene: model.dotMatrixScene)
    let insets = EdgeInsets(top: layout.top, leading: layout.leading,
                            bottom: layout.bottom, trailing: layout.trailing)
    if vertical {
      dotMatrixPill {
        VStack(spacing: layout.lockSpace) {
          if model.locked { lockBadge }
          VStack(spacing: layout.timerSpacing) {
            dots
            if model.showTimer {
              elapsedText(elapsed, size: 9.5)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: layout.timerMaxWidth.map { CGFloat($0) })
            }
          }
        }
        .padding(insets)
      }
    } else {
      dotMatrixPill {
        HStack(spacing: layout.lockSpace) {
          if model.locked { lockBadge }
          HStack(spacing: layout.timerSpacing) {
            dots
            if model.showTimer { elapsedText(elapsed, size: 12.5) }
          }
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
      .foregroundStyle(HUDPaletteRamp.timerColor(in: model.palette).color)
  }

  // MARK: Processing

  /// Transcribing: the dot-matrix word pill (see
  /// `RecordingHUDTranscribingView`), which draws itself in its own stadium
  /// capsule in the palette and casing chosen in settings.
  private var processing: some View {
    RecordingHUDTranscribingView(position: model.position, palette: model.palette,
                                 style: model.transcribingStyle, casing: model.transcribingCasing)
      .accessibilityLabel("Transcribing")
  }

  // MARK: Transient answers

  /// Cancelled / No Speech: the dot-matrix answer on its own, in the same
  /// capsule, chosen in Settings › Recording.
  private func outcome(_ kind: HUDTransientKind) -> some View {
    RecordingHUDOutcomeView(kind: kind, position: model.position,
                            cancelStyle: model.cancelStyle,
                            noSpeechStyle: model.noSpeechStyle,
                            palette: model.palette, hold: model.outcomeScene)
      .accessibilityLabel(kind.title)
  }

  // MARK: Error

  /// Readable at any edge: a horizontal capsule, anchored by the panel. The
  /// text stays crisp SF Pro (never the dot matrix), and the triangle takes the
  /// palette's colour — warm amber when the recording was saved.
  private func failure(_ message: String) -> some View {
    pill(fits: false) {
      HStack(spacing: 8) {
        Image(systemName: "exclamationmark.triangle.fill")
          .font(.system(size: 11))
          .foregroundStyle(HUDErrorPill.iconPaint(message: message, palette: model.palette).color)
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
      .modifier(DotMatrixPill(fixed: false))
  }

  private struct FitIf: ViewModifier {
    let fits: Bool
    init(_ fits: Bool) { self.fits = fits }
    func body(content: Content) -> some View {
      if fits { content.fixedSize() } else { content }
    }
  }
}

/// Which way the bars grow: along a wide pill, or across an upright one.
enum HUDBarOrientation {
  case horizontal, vertical
}

/// Holds the running bars between frames, owned by `RecordingHUD.Model`: a
/// plain class, never view state, because the canvas drives itself.
final class BarsSceneBox {
  private var bars = HUDBars()
  private var lastDate: Date?
  /// A seeded pose is drawn as it is, frame after frame.
  private var still = false

  /// Starts a fresh take: a resting, live simulation and no stale frame time,
  /// so the first frame of the next take is a still one rather than a jump.
  func reset() {
    bars = HUDBars()
    lastDate = nil
    still = false
  }

  /// Holds one pose for the docs' HUD snapshot; `reset()` makes it live again.
  func seed(_ fills: [Double]) {
    bars.seed(fills)
    still = true
  }

  /// The nine fills for this frame, from the level 30 Hz metering last read.
  func fills(at date: Date, level: Float) -> [Double] {
    guard !still else { return bars.fills }
    // A paused canvas (Reduce Motion, or the pill hidden) leaves a stale date:
    // `HUDBars` clamps it, and a still frame is drawn either way.
    let dt = lastDate.map { date.timeIntervalSince($0) } ?? 0
    lastDate = date
    return bars.frame(dt: dt, level: level)
  }
}

/// The live bars in the indicator, or a still dot under Reduce Motion.
///
/// The canvas animates itself at 30 fps, so it reads the live level from
/// `RecordingHUD.Model.LiveLevel` and its simulation from `BarsSceneBox`
/// instead of `@Published` properties or view `@State`: metering never
/// invalidates the view tree, and the Command Line Tools build has no
/// `SwiftUIMacros` plugin for `@State`.
struct RecordingWaveformView: View {
  let orientation: HUDBarOrientation
  let palette: HUDPalette
  let level: RecordingHUD.Model.LiveLevel
  let scene: BarsSceneBox

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
      Canvas { canvas, size in
        if reduceMotion {
          BarsPainter.drawStill(palette: palette, in: &canvas, size: size)
        } else {
          BarsPainter.draw(scene.fills(at: context.date, level: level.value),
                           palette: palette, orientation: orientation,
                           in: &canvas, size: size)
        }
      }
    }
    .frame(width: CGFloat(width), height: CGFloat(height))
    // The capsule already announces "Recording"; the bars are decoration.
    .accessibilityHidden(true)
  }

  /// The field the bars are drawn in: the column of bars along the axis, and
  /// the capsule's own thickness across them.
  private var width: Double {
    orientation == .vertical ? HUDBarLayout.capsuleThickness : HUDBarLayout.columnLength
  }

  private var height: Double {
    orientation == .vertical ? HUDBarLayout.columnLength : HUDBarLayout.capsuleThickness
  }
}

/// Turns the bars' fills into their capsules: the geometry comes from
/// `HUDBarLayout`, the colours from `HUDPaletteRamp`, so this only draws and
/// the view only holds the frame.
enum BarsPainter {
  /// One capsule per fill, centred across the axis and growing from the base
  /// to the tip: bottom-to-top in a wide pill, left-to-right in an upright one.
  static func draw(_ fills: [Double], palette: HUDPalette, orientation: HUDBarOrientation,
                   in context: inout GraphicsContext, size: CGSize) {
    for (index, fill) in fills.enumerated() {
      let length = CGFloat(HUDBarLayout.length(fill: fill))
      let across = CGFloat(HUDBarLayout.thickness)
      let origin = CGFloat(HUDBarLayout.origin(index))
      let rect: CGRect
      let base: CGPoint
      let tip: CGPoint
      switch orientation {
      case .horizontal:
        rect = CGRect(x: origin, y: (size.height - length) / 2, width: across, height: length)
        base = CGPoint(x: rect.midX, y: rect.maxY)
        tip = CGPoint(x: rect.midX, y: rect.minY)
      case .vertical:
        rect = CGRect(x: (size.width - length) / 2, y: origin, width: length, height: across)
        base = CGPoint(x: rect.minX, y: rect.midY)
        tip = CGPoint(x: rect.maxX, y: rect.midY)
      }
      let paint = HUDPaletteRamp.bar(fill: fill, in: palette)
      context.fill(Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) / 2),
                   with: .linearGradient(Gradient(colors: [paint.base.color, paint.tip.color]),
                                         startPoint: base, endPoint: tip))
    }
  }

  /// Reduce Motion: one still dot where the bars would be, in the palette's own
  /// colour (a flame for Ember, bright white for Monochrome).
  static func drawStill(palette: HUDPalette, in context: inout GraphicsContext, size: CGSize) {
    let side: CGFloat = 8
    let rect = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2,
                      width: side, height: side)
    context.fill(Path(ellipseIn: rect), with: .color(HUDPaletteRamp.barDot(in: palette).color))
  }
}

/// The palette ramp's sRGB values as the colours the bars fill with.
extension HUDBarColour {
  var color: Color { Color(.sRGB, red: red, green: green, blue: blue).opacity(opacity) }
}
