import Accelerate
import AVFoundation
import CoreAudio
import Foundation
import KhulumaCore
import os

/// Captures the chosen input device (or the system default) with
/// AVAudioEngine and converts it to 16 kHz mono Float32 in memory.
///
/// The engine is prepared at launch and started per take, so the macOS
/// mic-in-use indicator is only on while recording. When the input changes,
/// the engine is replaced by a fresh one: a stale engine raises an
/// Objective-C exception at the next start. A chosen device is set on a
/// fresh engine's input unit before prepare and read back; if it doesn't
/// hold, that engine is discarded for an untouched one on the system
/// default. Each engine has a generation, so late notices from replaced
/// engines and the notice our own selection posts are ignored
/// (`InputEnginePolicy`). Never losing a take comes first.
///
/// "Keep microphone ready" (Settings › Advanced, off by default) runs the
/// engine while idle: its buffers go only into a 500 ms `PreRollRing`, and
/// a take that starts on that running engine begins with the ring's
/// contents. Off, or whenever the idle engine isn't usable, a take starts
/// exactly as described above.
final class AudioRecorder {
  private var engine = AVAudioEngine()
  /// Bumped for every engine; configuration notices carry the one they came from.
  private var generation = 0
  /// What the current engine was built for, read back from its input unit.
  private var built = InputEngineBuild(generation: 0, unitDevice: nil, target: .followingDefault(nil),
                                                sampleRate: 0, channels: 0)
  /// The chosen device's UID when the current engine is pinned to it.
  private var pinnedUID: String?
  /// Why the current engine isn't on the chosen device, for the take log.
  private var fallbackReason: String?
  /// A chosen device that failed: takes use the system default until the
  /// choice or the device list changes. Reported to the menu.
  private var failedUID: String? {
    didSet { if failedUID != oldValue { onFallbackChange(failedUID) } }
  }
  private var configurationObserver: NSObjectProtocol?
  /// The max normalized level since `takeLevel` last drained it.
  private var level: Float = 0
  /// Guards `level` alone, so metering never lengthens the sample lock.
  private let levelLock = NSLock()
  private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
  private let lock = NSLock()
  private var samples: [Float] = []
  /// The 16 kHz converter and the buffer format it was built for. Built
  /// from the tap's format and replaced if the buffers that arrive differ
  /// (a device settling after it starts). Guarded by `lock`.
  private var converter: AVAudioConverter?
  private var converterFormat: CaptureFormat?
  /// No converter could be made mid-take: the take is being stopped.
  private var converterFailed = false
  /// Bumped per tap installation (kept when an idle tap becomes a take's),
  /// so a late converter failure only acts on the tap it came from.
  /// Guarded by `lock`.
  private var tapID = 0
  private var firstBufferAt: Double?
  /// Called once, on the audio thread, when the take's first buffer arrives.
  private var onFirstAudio: (() -> Void)?
  private(set) var isRecording = false
  private(set) var lastStopConversionFailed = false
  /// Keep the engine running between takes: the setting, while awake and
  /// not quitting. Main thread.
  private var readySetting = false
  private var asleep = false
  private var quitting = false
  private var keepReady: Bool { readySetting && !asleep && !quitting }
  /// The engine is running for the pre-roll only (no take). Main thread.
  private var idleRunning = false
  /// Buffers go to `samples` (a take) rather than `ring`. Guarded by `lock`.
  private var capturing = false
  /// Guarded by the sample lock, alongside capture state.
  private var meteringEnabled = false
  /// Idle audio, prepended to the next take. Guarded by `lock`.
  private var ring = PreRollRing()
  /// When the ring last took a non-empty buffer. Guarded by `lock`.
  private var ringFilledAt: Double?
  /// The ring is used only if it was filled this recently before the take.
  private static let prerollFreshMs = 250.0
  /// Pre-roll samples at the start of the current take (0 = none).
  private(set) var prerollSamples = 0
  /// The input changed: rebuild the engine before the next take.
  private var needsRebuild = false
  /// Called on the main queue when capture breaks mid-take (device switch).
  var onConfigurationChange: (() -> Void)?
  /// The chosen input (nil = System Default). Read on the main thread.
  var preferredInput: () -> AudioInput? = { nil }
  /// The chosen device failed (its UID) or is usable again (nil). Main thread.
  var onFallbackChange: (String?) -> Void = { _ in }
  /// The input the current take records from, for the take's start line.
  private(set) var inputName = "no input"
  /// Checked once the take ends, off the stop path.
  private var choiceChangedDuringTake = false
  /// Attached to `engine.inputNode` so buffers arrive at the hardware render
  /// quantum (~10-12 ms) instead of `installTap`'s 100 ms minimum ring.
  private var sinkNode: AVAudioSinkNode?
  private var connectedSinkFormat: CaptureFormat?
  private var sinkPool: CaptureBufferPool?
  /// Runs 16 kHz conversion and metering off CoreAudio's real-time I/O thread.
  private let convertQueue = DispatchQueue(label: "khuluma.audio-convert", qos: .userInteractive)

  private struct SinkDispatchState {
    var generation = 0
    var tapID = 0
    var backlog = CaptureBacklog()
    var active = false
    var pool: CaptureBufferPool?
    var conversionBuffer: ConversionBuffer?
  }

  /// Snapshot read on CoreAudio's real-time thread; never contends with `lock`.
  private let sinkState = OSAllocatedUnfairLock(initialState: SinkDispatchState())

  /// Reusable 16 kHz conversion buffer owned exclusively by one capture
  /// generation (all buffers convert serially on `convertQueue`).
  private final class ConversionBuffer: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?

    func acquire(format: AVAudioFormat, capacity: AVAudioFrameCount) -> AVAudioPCMBuffer? {
      if let buffer, buffer.frameCapacity >= capacity {
        buffer.frameLength = 0
        return buffer
      }
      let fresh = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)
      buffer = fresh
      return fresh
    }
  }

  private func observeConfiguration() {
    if let configurationObserver {
      NotificationCenter.default.removeObserver(configurationObserver)
    }
    let generation = self.generation
    configurationObserver = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
    ) { [weak self] _ in
      self?.configurationChanged(generation: generation)
    }
  }

  private func configurationChanged(generation: Int) {
    let change = InputEnginePolicy.configurationChanged(notifiedGeneration: generation, built: built,
                                                        observed: observe(), recording: isRecording || idleRunning)
    switch change {
    case .stopTake(let why) where !isRecording:
      // The idle engine counts as capturing, so a moved default is seen; with no take, it's a rebuild.
      rebuildWhenSettled(why: why)
    case .ignore(let why):
      Log.write("audio: configuration notice ignored (\(why))")
    case .stopTake(let why):
      // The take is stopped (keeping what was captured) and the engine rebuilt after it.
      needsRebuild = true
      Log.write("audio: \(why) mid-take; stopping the take")
      onConfigurationChange?()
    case .rebuild(let why):
      needsRebuild = true
      if isRecording {
        Log.write("audio: \(why) mid-take; capture continues, the engine is rebuilt after the take")
        return
      }
      rebuildWhenSettled(why: why)
    }
  }

  private func rebuildWhenSettled(why: String) {
    needsRebuild = true
    Log.write("audio: \(why) while idle")
    // Switches come in bursts (plug-in, then the default input moves):
    // rebuild once they settle. A press before then rebuilds in start().
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
      guard let self, self.needsRebuild, !self.isRecording else { return }
      self.rebuild(reason: "input changed while idle")
      self.startIdle(reason: "engine rebuilt")
    }
  }

  /// The current engine as it is now, for `InputEnginePolicy`.
  private func observe() -> InputEngineObservation {
    let engine = self.engine
    let format = try? ObjCException.catching { engine.inputNode.inputFormat(forBus: 0) }
    return InputEngineObservation(
      isRunning: engine.isRunning, unitDevice: Self.unitDevice(of: engine),
      targetAlive: built.target.device.map { AudioInputDevices.isAlive($0) } ?? true,
      wanted: intended().target, systemDefault: AudioInputDevices.defaultInputID(),
      sampleRate: format?.sampleRate ?? 0, channels: format?.channelCount ?? 0)
  }

  /// The device the next take should use: the chosen one if connected and
  /// not failed, otherwise the system default.
  private func intended() -> (target: InputTarget, uid: String?) {
    if let uid = preferredInput()?.uid, uid != failedUID, let device = AudioInputDevices.deviceID(uid: uid) {
      return (.pinned(device), uid)
    }
    return (.followingDefault(AudioInputDevices.defaultInputID()), nil)
  }

  /// The device the input unit reports (AVAudioEngine's aggregate when following the default).
  private static func unitDevice(of engine: AVAudioEngine) -> AudioDeviceID? {
    try? ObjCException.catching { () -> AudioDeviceID? in
      guard let unit = engine.inputNode.audioUnit else { return nil }
      var device = AudioDeviceID(kAudioObjectUnknown)
      var size = UInt32(MemoryLayout<AudioDeviceID>.size)
      guard AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &device, &size) == noErr, device != kAudioObjectUnknown else { return nil }
      return device
    } ?? nil
  }

  static func requestPermission(_ completion: @escaping (Bool) -> Void) {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized:
      completion(true)
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .audio) { granted in
        DispatchQueue.main.async { completion(granted) }
      }
    default:
      completion(false)
    }
  }

  func prepare() {
    if generation > 0 { retire(engine) }
    Log.write("audio: input is \(build())")
  }

  private func retire(_ old: AVAudioEngine) {
    disarmSink()
    teardown(old, reset: true, context: "retiring engine")
    retireTap()
    sinkNode = nil
    connectedSinkFormat = nil
    sinkPool = nil
  }

  /// Stop the engine (releasing its HAL I/O). An exception must not skip reset
  /// when retiring a replaced engine.
  private func teardown(_ engine: AVAudioEngine, reset: Bool = false, context: String) {
    do { try ObjCException.catching { engine.stop() } }
    catch { Log.write("audio: engine stop failed (\(context)): \(error.localizedDescription)") }
    if reset {
      do { try ObjCException.catching { engine.reset() } }
      catch { Log.write("audio: engine reset failed (\(context)): \(error.localizedDescription)") }
    }
  }

  private func disarmSink() {
    sinkState.withLock { state in
      state.active = false
      state.pool = nil
      state.conversionBuffer = nil
    }
  }

  private func makeSinkNode(generation: Int) -> AVAudioSinkNode {
    AVAudioSinkNode { [weak self] _, frameCount, inputData -> OSStatus in
      guard let self, frameCount > 0 else { return noErr }
      self.receiveAudio(generation: generation, frameCount: frameCount, inputData: inputData)
      return noErr
    }
  }

  /// Real-time I/O callback: copies raw frames into a pooled buffer and hands
  /// conversion to `convertQueue` without blocking on `lock` or `AVAudioConverter`.
  private func receiveAudio(generation: Int, frameCount: AVAudioFrameCount,
                            inputData: UnsafePointer<AudioBufferList>) {
    let snapshot: (tapID: Int, pool: CaptureBufferPool, outputBuffer: ConversionBuffer, bytes: Int)? = sinkState.withLock { state in
      guard state.active, state.generation == generation,
            let pool = state.pool, let outputBuffer = state.conversionBuffer else { return nil }
      let bytes = Int(frameCount) * Int(pool.format.channelCount) * MemoryLayout<Float>.stride
      guard state.backlog.reserve(bytes: bytes) else {
        state.active = false
        return (state.tapID, pool, outputBuffer, 0)
      }
      return (state.tapID, pool, outputBuffer, bytes)
    }
    guard let snapshot else { return }
    guard snapshot.bytes > 0, let buffer = snapshot.pool.copy(from: inputData, frameCount: frameCount) else {
      sinkState.withLock { if $0.tapID == snapshot.tapID { $0.active = false } }
      // Queue the failure behind all accepted audio so stop retains the prefix.
      convertQueue.async { [weak self] in
        if snapshot.bytes == 0 { Log.write("audio: conversion backlog exceeded capture limit") }
        self?.failConversion(CaptureFormat(snapshot.pool.format), tap: snapshot.tapID)
      }
      return
    }
    let pool = snapshot.pool
    let outputBuffer = snapshot.outputBuffer
    let tapID = snapshot.tapID
    convertQueue.async { [weak self] in
      self?.append(buffer, tap: tapID, outputBuffer: outputBuffer)
      pool.recycle(buffer)
      self?.sinkState.withLock { state in
        if state.tapID == tapID { state.backlog.release(bytes: snapshot.bytes) }
      }
    }
  }

  /// Re-prepares the stopped engine off the stop path so the next take skips
  /// AudioUnit/graph reallocation while keeping the microphone completely off.
  private func reprepareAfterStop(expectedGeneration: Int) {
    guard !isRecording, !idleRunning, !needsRebuild, !quitting, !keepReady,
          generation == expectedGeneration else { return }
    do {
      try ObjCException.catching { self.engine.prepare() }
    } catch {
      Log.write("audio: re-prepare after stop failed: \(error.localizedDescription); next take will rebuild")
      needsRebuild = true
    }
  }

  /// Invalidate queued audio before reusing or resetting a converter on
  /// a retry, idle shutdown, or device change. A worker may still be inside
  /// convert() even after the hardware has stopped.
  private func retireTap() {
    lock.withLock { tapID += 1 }
    convertQueue.sync {}
  }

  /// Replaces the engine with a fresh one for the intended input.
  private func rebuild(reason: String) {
    if idleRunning {
      idleRunning = false
      lock.withLock { clearRing() }
      Log.write("audio: idle engine stopped (rebuild)")
    }
    retire(engine)
    needsRebuild = false
    choiceChangedDuringTake = false
    Log.write("audio: \(reason); rebuilt the engine for \(build())")
  }

  /// Makes and prepares a fresh engine. A chosen device is set and read
  /// back first; if it doesn't hold, the engine is discarded and an
  /// untouched one follows the system default. Returns the input, for the log.
  private func build(useChoice: Bool = true) -> String {
    generation += 1
    let engine = AVAudioEngine()
    self.engine = engine
    observeConfiguration()
    let preferred = preferredInput()
    let intent: (target: InputTarget, uid: String?) =
      useChoice ? intended() : (.followingDefault(AudioInputDevices.defaultInputID()), nil)
    let target = intent.target
    var setStatus: Int32?
    if target.pinned, var device = target.device {
      setStatus = (try? ObjCException.catching { () -> OSStatus in
        guard let unit = engine.inputNode.audioUnit else { return OSStatus(kAudioUnitErr_Uninitialized) }
        return AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                    &device, UInt32(MemoryLayout<AudioDeviceID>.size))
      }) ?? OSStatus(kAudioUnitErr_InvalidProperty)
    }
    let requested = target.pinned ? target.device : nil
    switch InputEnginePolicy.selection(requested: requested, setStatus: setStatus, actual: Self.unitDevice(of: engine)) {
    case .fallBack(let why):
      let name = preferred?.name ?? intent.uid ?? "the chosen microphone"
      Log.write("audio: could not use \(name): \(why); discarding that engine for the system default")
      failedUID = intent.uid
      fallbackReason = why
      retire(engine)
      return build(useChoice: false)
    case .accepted:
      pinnedUID = intent.uid
      fallbackReason = nil
    case .followDefault:
      pinnedUID = nil
      if let preferred {
        if preferred.uid == failedUID { fallbackReason = fallbackReason ?? "it failed earlier" }
        else { fallbackReason = "\(preferred.name) isn't connected" }
      } else {
        fallbackReason = nil
      }
    }
    var description = describe(unit: Self.unitDevice(of: engine), target: target)
    sinkNode = nil
    connectedSinkFormat = nil
    sinkPool = nil
    do {
      let sink = makeSinkNode(generation: generation)
      let format = try ObjCException.catching { () -> AVAudioFormat in
        let input = engine.inputNode
        let hardware = input.inputFormat(forBus: 0)
        let node = input.outputFormat(forBus: 0)
        if let source = CaptureStartPolicy.tapSource(hardware: CaptureFormat(hardware), node: CaptureFormat(node)),
           let connectFormat = CaptureAudioFormat.sinkConnectionFormat(for: source == .node ? node : hardware) {
          engine.attach(sink)
          engine.connect(input, to: sink, format: connectFormat)
          self.sinkNode = sink
          self.connectedSinkFormat = CaptureFormat(connectFormat)
          self.sinkPool = CaptureBufferPool(format: connectFormat)
        }
        engine.prepare()
        return input.inputFormat(forBus: 0)
      }
      built = InputEngineBuild(generation: generation, unitDevice: Self.unitDevice(of: engine), target: target,
                               sampleRate: format.sampleRate, channels: format.channelCount)
      description += " (\(Int(format.sampleRate)) Hz, \(format.channelCount) ch)"
    } catch {
      sinkNode = nil
      connectedSinkFormat = nil
      sinkPool = nil
      built = InputEngineBuild(generation: generation, unitDevice: Self.unitDevice(of: engine), target: target,
                               sampleRate: 0, channels: 0)
      description += " (not prepared: \(error.localizedDescription))"
    }
    return description
  }

  /// The input by name: the pinned device as the unit reports it, or the
  /// default this engine follows (`defaultDevice`, read when it matters).
  private func describe(unit: AudioDeviceID?, target: InputTarget, defaultDevice: AudioDeviceID?? = nil) -> String {
    if target.pinned, let unit { return AudioInputDevices.name(of: unit) }
    let device = defaultDevice ?? target.device
    return device.map { "\(AudioInputDevices.name(of: $0)) (system default)" } ?? "no default input"
  }

  /// The chosen microphone or the connected inputs changed: retry a failed
  /// choice and rebuild while idle if the engine is on another input. A take
  /// is never touched; it ends on its device and the next one uses the choice.
  func inputChoiceChanged() {
    failedUID = nil
    guard !isRecording else { choiceChangedDuringTake = true; return }
    rebuildIfStale()
  }

  private func rebuildIfStale() {
    choiceChangedDuringTake = false
    guard InputEnginePolicy.rebuildBeforeTake(flagged: false, built: built, wanted: intended().target) else { return }
    rebuild(reason: "microphone choice changed")
    startIdle(reason: "engine rebuilt")
  }

  // MARK: Keep microphone ready

  /// Turns the idle engine on or off (the setting, sleep and wake, quit).
  func setKeepReady(_ on: Bool, reason: String) { readySetting = on; applyReady(reason: reason) }
  func setAsleep(_ on: Bool) { asleep = on; applyReady(reason: on ? "system sleep" : "wake") }
  /// Quit began (true) or was cancelled (false).
  func setQuitting(_ on: Bool) { quitting = on; applyReady(reason: on ? "quit" : "quit cancelled") }

  private func applyReady(reason: String) {
    if keepReady { startIdle(reason: reason) } else { stopIdle(reason: reason) }
  }

  private func clearRing() {
    ring.clear()
    ringFilledAt = nil
  }

  /// Starts the engine for the pre-roll if the setting is on and no take runs.
  /// A failure only logs: the next take starts the usual way.
  private func startIdle(reason: String) {
    guard keepReady, !isRecording, !idleRunning,
          AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
    if InputEnginePolicy.rebuildBeforeTake(flagged: needsRebuild, built: built, wanted: intended().target) {
      rebuild(reason: "input changed before the idle start")
    }
    do {
      _ = try startEngine(metering: false, onFirstAudio: nil, idle: true)
      idleRunning = true
      Log.write("audio: idle engine started (\(reason)); keeping \(PreRollRing.defaultCapacity / 16) ms of pre-roll")
    } catch {
      Log.write("audio: idle engine could not start (\(reason)): \(error.localizedDescription); takes start as usual")
    }
  }

  private func stopIdle(reason: String) {
    guard idleRunning else { return }
    disarmSink()
    teardown(engine, context: "stopping idle engine (\(reason))")
    retireTap()
    idleRunning = false
    lock.withLock { clearRing() }
    Log.write("audio: idle engine stopped (\(reason))")
    if !keepReady && !needsRebuild {
      let expectedGeneration = generation
      RunLoop.main.perform(inModes: [.common]) { [weak self] in
        self?.reprepareAfterStop(expectedGeneration: expectedGeneration)
      }
    }
  }

  /// A take on the already running idle engine: the ring becomes the
  /// take's first samples. Nil when that engine isn't fit for a take; the
  /// caller then stops it and starts the usual way.
  private func startOnIdleEngine(metering: Bool, onFirstAudio: (() -> Void)?) -> Bool {
    guard idleRunning, !needsRebuild, engine.isRunning, sinkState.withLock({ $0.active }),
          !InputEnginePolicy.rebuildBeforeTake(flagged: false, built: built, wanted: intended().target),
          built.target.pinned || (built.defaultAtStart != nil
                                  && AudioInputDevices.defaultInputID() == built.defaultAtStart) else { return false }
    // The input unit must still be on the device it started on (and, pinned,
    // the one chosen): a move whose notice hasn't arrived yet rebuilds first.
    let actual = Self.unitDevice(of: engine)
    guard actual != nil, actual == built.unitDevice, !built.target.pinned || actual == built.target.device else {
      needsRebuild = true
      return false
    }
    let now = monotonicMs()
    levelLock.withLock { level = 0 }
    let preroll: Int? = lock.withLock {
      guard !converterFailed, converter != nil,
            let filled = ringFilledAt, now - filled <= Self.prerollFreshMs else { return nil }
      samples = ring.drain()
      ringFilledAt = nil
      firstBufferAt = nil
      self.onFirstAudio = onFirstAudio
      meteringEnabled = metering
      capturing = true
      return samples.count
    }
    guard let preroll else { return false }
    idleRunning = false
    prerollSamples = preroll
    isRecording = true
    // The baseline stays the one verified above: re-reading the default now
    // could hide a move whose notice is still on its way.
    noteTakeInput(engine, promoted: true)
    return true
  }

  /// Starts capture. Returns how long engine start took, in ms. A failure
  /// (including an exception from AVAudioEngine) is retried on a fresh
  /// engine (`CaptureStartPolicy.recovery`): a chosen device gets one more
  /// try with its formats read again, then the take uses the system
  /// default; the default gets one fresh retry. The last failure is thrown.
  /// `onFirstAudio` runs on the audio thread when the first buffer arrives:
  /// the moment speech is really captured.
  @discardableResult
  func start(metering: Bool, onFirstAudio: (() -> Void)? = nil) throws -> Double {
    guard !isRecording else { return 0 }
    prerollSamples = 0
    if idleRunning {
      let started = monotonicMs()
      if startOnIdleEngine(metering: metering, onFirstAudio: onFirstAudio) { return monotonicMs() - started }
      stopIdle(reason: "not fit for the take")
    }
    if InputEnginePolicy.rebuildBeforeTake(flagged: needsRebuild, built: built, wanted: intended().target) {
      rebuild(reason: needsRebuild ? "input changed since the last take" : "microphone choice changed since the last take")
    }
    return try RetryWhile.run({ try startEngine(metering: metering, onFirstAudio: onFirstAudio) }, recover: { error, failures in
      let why = error.localizedDescription
      let pinned = built.target.pinned && pinnedUID != nil
      switch CaptureStartPolicy.recovery(afterFailure: failures, pinned: pinned) {
      case .sameDevice:
        Log.write("audio: could not start capture (\(why)); retrying once on a fresh engine for the same microphone")
        rebuild(reason: "start failed")
      case .systemDefault:
        // The chosen device must not cost the take.
        Log.write("audio: could not start capture on the chosen microphone again (\(why)); the retry uses the system default")
        failedUID = pinnedUID
        fallbackReason = "start failed: \(why)"
        rebuild(reason: "start failed on the chosen microphone")
      case .freshEngine:
        Log.write("audio: could not start capture (\(why)); retrying once on a fresh engine")
        rebuild(reason: "start failed")
      case nil:
        Log.write("audio: could not start capture (\(why)); giving up")
        return false
      }
      return true
    })
  }

  private func startEngine(metering: Bool, onFirstAudio: (() -> Void)?, idle: Bool = false) throws -> Double {
    let engine = self.engine
    // Read now, after pinning and prepare: the hardware format is the one
    // the tap must match, and it may have moved since the engine was built.
    let (hardware, node) = try ObjCException.catching { () -> (AVAudioFormat, AVAudioFormat) in
      (engine.inputNode.inputFormat(forBus: 0), engine.inputNode.outputFormat(forBus: 0))
    }
    let hardwareFormat = CaptureFormat(hardware), nodeFormat = CaptureFormat(node)
    guard let source = CaptureStartPolicy.tapSource(hardware: hardwareFormat, node: nodeFormat) else {
      throw NSError(domain: "Khuluma", code: 1, userInfo: [NSLocalizedDescriptionKey: "no input device available"])
    }
    // Normally the node's own format, as always; the hardware format only
    // when the node's has gone stale, normalized to standard Float32 PCM for
    // the inputNode -> AVAudioSinkNode connection.
    let chosenFormat = source == .node ? node : hardware
    guard let tapFormat = CaptureAudioFormat.sinkConnectionFormat(for: chosenFormat) else {
      throw NSError(domain: "Khuluma", code: 1, userInfo: [NSLocalizedDescriptionKey: "no input device available"])
    }
    let tap = CaptureFormat(tapFormat)
    let prepared = CaptureFormat(sampleRate: built.sampleRate, channels: built.channels)
    if source == .hardware || !tap.sameShape(prepared) {
      Log.write("audio: input format at start is \(hardwareFormat) (prepared as \(prepared), node \(nodeFormat)); capture uses the \(source == .node ? "node" : "hardware") format")
    }
    let converter: AVAudioConverter
    let existingConverter: AVAudioConverter? = lock.withLock {
      guard self.converterFormat == tap else { return nil }
      return self.converter
    }
    if let existingConverter {
      existingConverter.reset()
      converter = existingConverter
    } else {
      guard let fresh = AVAudioConverter(from: tapFormat, to: targetFormat) else {
        throw NSError(domain: "Khuluma", code: 2, userInfo: [NSLocalizedDescriptionKey: "no 16 kHz converter for \(tap)"])
      }
      converter = fresh
    }
    let tapID: Int = lock.withLock {
      self.converter = converter
      converterFormat = tap
      converterFailed = false
      self.tapID += 1
      samples.removeAll(keepingCapacity: true)
      firstBufferAt = nil
      self.onFirstAudio = onFirstAudio
      meteringEnabled = metering
      capturing = !idle
      clearRing()
      return self.tapID
    }
    levelLock.withLock { level = 0 }

    let started: Double
    do {
      if sinkNode == nil || connectedSinkFormat != tap || sinkPool == nil {
        let sink = sinkNode ?? makeSinkNode(generation: generation)
        let hadSink = sinkNode != nil
        try ObjCException.catching {
          if !hadSink {
            engine.attach(sink)
            self.sinkNode = sink
          } else {
            engine.disconnectNodeInput(sink)
            self.connectedSinkFormat = nil
          }
          engine.connect(engine.inputNode, to: sink, format: tapFormat)
        }
        connectedSinkFormat = tap
        sinkPool = CaptureBufferPool(format: tapFormat)
      }
      guard let pool = sinkPool else {
        throw NSError(domain: "Khuluma", code: 2, userInfo: [NSLocalizedDescriptionKey: "no audio capture buffers"])
      }
      let conversionBuffer = ConversionBuffer()
      let currentGeneration = generation
      sinkState.withLock { state in
        state.generation = currentGeneration
        state.tapID = tapID
        state.backlog = CaptureBacklog()
        state.active = true
        state.pool = pool
        state.conversionBuffer = conversionBuffer
      }
      started = monotonicMs()
      try ObjCException.catching { try engine.start() }
    } catch {
      disarmSink()
      teardown(engine, context: "starting engine")
      retireTap()
      throw error
    }
    if !idle { isRecording = true }
    let elapsed = monotonicMs() - started
    // Later configuration notices compare against the format really in use.
    built.sampleRate = tap.sampleRate
    built.channels = tap.channels
    noteTakeInput(engine)
    return elapsed
  }

  /// Reads back the device the take really uses and logs requested, actual
  /// and any fallback. A pin that didn't hold can't be fixed mid-take: the
  /// take goes on, and the next one uses the system default.
  private func noteTakeInput(_ engine: AVAudioEngine, promoted: Bool = false) {
    let actual = promoted ? built.unitDevice : Self.unitDevice(of: engine)
    if built.target.pinned, let pinnedUID, case .fallBack(let why) = InputEnginePolicy.selection(
      requested: built.target.device, setStatus: 0, actual: actual) {
      Log.write("audio: the chosen microphone didn't hold after start (\(why)); next take uses the system default")
      failedUID = pinnedUID
      fallbackReason = why
      needsRebuild = true
    }
    // Later notices compare against what is really capturing. Following the
    // default, that is the default input read now, after start.
    if !promoted {
      built.unitDevice = actual
      built.defaultAtStart = built.target.pinned ? nil : AudioInputDevices.defaultInputID()
    }
    inputName = describe(unit: actual, target: built.target, defaultDevice: .some(built.defaultAtStart))
    let requested = preferredInput().map(\.name) ?? "system default"
    Log.write("audio: take input requested=\(requested) actual=\(inputName) fallback=\(fallbackReason ?? "none")")
  }

  /// The take's samples from `offset` to the end (empty past the count), for
  /// the live-transcription spool. A copy under the lock, so the audio
  /// thread never waits on the caller.
  func samples(from offset: Int) -> [Float] {
    lock.withLock { offset >= samples.count ? [] : Array(samples[offset...]) }
  }

  /// Stops capture and returns the take.
  func stop() -> [Float] {
    guard isRecording else { return [] }
    // Stop first-audio chimes before draining any in-flight conversion buffer.
    lock.withLock { onFirstAudio = nil }
    teardown(engine, context: "stopping take")
    isRecording = false
    // engine.stop() waited for any in-flight CoreAudio RT callback to return;
    // disarm and drain convertQueue so the final captured buffer is kept.
    disarmSink()
    convertQueue.sync {}
    let take = lock.withLock {
      lastStopConversionFailed = converterFailed
      tapID += 1
      onFirstAudio = nil
      capturing = false
      clearRing()
      let take = samples
      samples.removeAll(keepingCapacity: false)
      return take
    }
    if lastStopConversionFailed { needsRebuild = true }
    if needsRebuild { rebuild(reason: "input changed during the take") }
    else if choiceChangedDuringTake {
      RunLoop.main.perform(inModes: [.common]) { [weak self] in
        guard let self, !self.isRecording else { return }
        self.rebuildIfStale()
      }
    }
    if keepReady {
      // Off the stop path; a fresh ring, so a cancelled take leaves nothing behind.
      RunLoop.main.perform(inModes: [.common]) { [weak self] in self?.startIdle(reason: "take ended") }
    } else if !needsRebuild {
      let expectedGeneration = generation
      RunLoop.main.perform(inModes: [.common]) { [weak self] in
        self?.reprepareAfterStop(expectedGeneration: expectedGeneration)
      }
    }
    return take
  }

  /// A malformed input block or unavailable converter must not leave the
  /// microphone running silently. Follow the device-loss recovery path once.
  private func failConversion(_ format: CaptureFormat, tap: Int) {
    let current = lock.withLock { () -> Bool in
      guard tapID == tap, !converterFailed else { return false }
      converterFailed = true
      converter = nil
      return true
    }
    guard current else { return }
    sinkState.withLock { if $0.tapID == tap { $0.active = false } }
    RunLoop.main.perform(inModes: [.common]) { [weak self] in self?.converterFailedMidTake(format, tap: tap) }
    CFRunLoopWakeUp(CFRunLoopGetMain())
  }

  /// Unusable input buffers mid-take: stop the take, keeping
  /// what was captured, by the same route as a lost device.
  private func converterFailedMidTake(_ format: CaptureFormat, tap: Int) {
    let current = lock.withLock { tapID }
    guard tap == current else { return }
    guard isRecording else {
      // Idle: the engine can't convert; drop it, and the next take starts as usual.
      if idleRunning { stopIdle(reason: "no 16 kHz converter for \(format)") }
      return
    }
    Log.write("audio: cannot convert input buffers in \(format) mid-take; stopping the take")
    needsRebuild = true
    onConfigurationChange?()
  }

  /// Monotonic time at which the first audio buffer arrived, if any.
  var firstBufferTime: Double? {
    lock.withLock { firstBufferAt }
  }

  /// The loudest normalized input level (0…1) since the previous call;
  /// drains the stored max. Called by the indicator's timer.
  func takeLevel() -> Float {
    levelLock.withLock {
      defer { level = 0 }
      return level
    }
  }

  private func append(_ buffer: AVAudioPCMBuffer, tap: Int, outputBuffer: ConversionBuffer) {
    let format = CaptureFormat(buffer.format)
    // Explicit self and types: the local `converter` below otherwise makes
    // this closure a circular reference for some Swift compilers (CI).
    let (current, builtFor, failed, take): (AVAudioConverter?, CaptureFormat?, Bool, Int) = lock.withLock {
      (self.converter, self.converterFormat, self.converterFailed, self.tapID)
    }
    // A buffer from a removed tap, or after a converter failure on this one.
    guard !failed, take == tap else { return }
    var converter = current
    if CaptureStartPolicy.needsNewConverter(builtFor: builtFor, buffer: format) {
      // Rare: the device's format moved after start. Allocated outside the lock.
      guard let fresh = AVAudioConverter(from: buffer.format, to: targetFormat) else {
        failConversion(format, tap: tap)
        return
      }
      let current = lock.withLock { () -> Bool in
        guard tapID == tap else { return false }
        self.converter = fresh
        converterFormat = format
        // The old converter's buffered frames are dropped: the ring would splice across them.
        if !capturing { clearRing() }
        return true
      }
      guard current else { return }
      converter = fresh
      let old = builtFor.map(String.init(describing:)) ?? "none"
      RunLoop.main.perform(inModes: [.common]) {
        Log.write("audio: buffers arrived as \(format), not \(old); rebuilt the 16 kHz converter (the old one's few buffered frames are dropped)")
      }
    }
    guard let converter else { return }
    let ratio = targetFormat.sampleRate / buffer.format.sampleRate
    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
    guard let output = outputBuffer.acquire(format: targetFormat, capacity: capacity) else {
      failConversion(format, tap: tap)
      return
    }

    var supplied = false
    var error: NSError?
    let status = converter.convert(to: output, error: &error) { _, status in
      if supplied {
        status.pointee = .noDataNow
        return nil
      }
      supplied = true
      status.pointee = .haveData
      return buffer
    }
    guard CaptureAudioFormat.accepts(status, error: error), let channel = output.floatChannelData?[0] else {
      failConversion(format, tap: tap)
      return
    }
    let count = Int(output.frameLength)
    guard count > 0 else { return }
    let buffer = UnsafeBufferPointer(start: channel, count: count)
    let (isTake, shouldMeter, first) = lock.withLock { () -> (Bool, Bool, (() -> Void)?) in
      // A tap removed or replaced while this buffer converted writes nothing.
      guard tapID == tap else { return (false, false, nil) }
      // Idle: the pre-roll ring only; no take, no meter, no first-audio callback.
      guard capturing else {
        ring.append(buffer)
        ringFilledAt = monotonicMs()
        return (false, false, nil)
      }
      samples.append(contentsOf: buffer)
      guard firstBufferAt == nil else { return (true, meteringEnabled, nil) }
      firstBufferAt = monotonicMs()
      defer { onFirstAudio = nil }
      return (true, meteringEnabled, onFirstAudio)
    }
    // Metered only while the on-screen indicator wants it; the fold into
    // `level` uses its own lock, outside the sample lock.
    if isTake && shouldMeter {
      var rms: Float = 0
      vDSP_rmsqv(channel, 1, &rms, vDSP_Length(count))
      let normalized = InputLevel.normalized(rms: rms)
      levelLock.withLock { level = max(level, normalized) }
    }
    first?()
  }
}

private extension CaptureFormat {
  init(_ format: AVAudioFormat) {
    self.init(sampleRate: format.sampleRate, channels: format.channelCount, commonFormat: format.commonFormat.rawValue,
              interleaved: format.isInterleaved, layoutTag: format.channelLayout?.layoutTag)
  }
}
