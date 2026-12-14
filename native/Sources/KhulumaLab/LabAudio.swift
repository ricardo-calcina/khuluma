@preconcurrency import AVFoundation
import Foundation
import KhulumaCore

enum LabAudioError: LocalizedError {
  case format, conversion, interrupted, tooLong, tooShort, permission, playback
  var errorDescription: String? {
    switch self {
    case .format: "No usable audio input. Select a working microphone or open an audio file."
    case .conversion: "Couldn’t read the audio. Try a mono WAV or another recording."
    case .interrupted: "The microphone stopped. Check your input device and record again."
    case .tooLong: "Choose a recording of ten minutes or less."
    case .tooShort: "Record at least half a second of speech."
    case .permission: "Allow Khuluma Lab in System Settings → Privacy & Security → Microphone, or open audio."
    case .playback: "Couldn’t play this passage. Check your audio output."
    }
  }
}

/// The file and the microphone use the same bounded, in-memory converter.
/// After the last block drain the sample-rate converter's delayed frames.
final class LabAudio {
  static let rate = 16_000
  static let maximum = 600 * rate
  static let pad = [Float](repeating: 0, count: 8_000)

  /// A saved take can already contain the recorder's exact digital pad.
  static func padded(_ samples: [Float]) -> [Float] {
    samples.count >= pad.count && samples.suffix(pad.count).allSatisfy({ $0 == 0 }) ? samples : samples + pad
  }

  private let converter: AVAudioConverter
  private let input: AVAudioPCMBuffer
  private let output: AVAudioPCMBuffer
  private(set) var samples = [Float]()

  init(format: AVAudioFormat) throws {
    guard (8_000...384_000).contains(format.sampleRate), (1...32).contains(format.channelCount),
          let mono = AVAudioFormat(standardFormatWithSampleRate: Double(Self.rate), channels: 1),
          let converter = AVAudioConverter(from: format, to: mono),
          let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096),
          let output = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 16_384) else {
      throw LabAudioError.format
    }
    self.input = input
    self.output = output
    self.converter = converter
  }

  static func load(_ url: URL) throws -> [Float] {
    try ObjCException.catching {
      let file = try AVAudioFile(forReading: url)
      let audio = try LabAudio(format: file.processingFormat)
      guard Double(file.length) <= file.processingFormat.sampleRate * 600 else { throw LabAudioError.tooLong }
      while file.framePosition < file.length {
        try Task.checkCancellation()
        try file.read(into: audio.input)
        guard audio.input.frameLength > 0 else { break }
        try audio.convert()
      }
      try audio.convert(final: true)
      guard audio.samples.count >= 8000 else { throw LabAudioError.tooShort }
      return audio.samples
    }
  }

  func drain(_ ring: CaptureRing, final: Bool = false) throws {
    guard ring.fault == nil else { throw LabAudioError.interrupted }
    while ring.read(into: input) > 0 { try convert() }
    if final { try convert(final: true) }
  }

  private func convert(final: Bool = false) throws {
    var supplied = final
    var error: NSError?
    let input = input
    repeat {
      output.frameLength = 0
      let status = converter.convert(to: output, error: &error) { _, status in
        guard !supplied else {
          status.pointee = final ? .endOfStream : .noDataNow
          return nil
        }
        supplied = true
        status.pointee = .haveData
        return input
      }
      guard error == nil, status != .error, let floats = output.floatChannelData?[0] else {
        throw LabAudioError.conversion
      }
      guard samples.count + Int(output.frameLength) <= Self.maximum else { throw LabAudioError.tooLong }
      let block = UnsafeBufferPointer(start: floats, count: Int(output.frameLength))
      guard block.allSatisfy(\.isFinite) else { throw LabAudioError.conversion }
      samples.append(contentsOf: block)
      if status != .haveData || block.isEmpty { break }
    } while true
  }

  static func envelope(_ samples: [Float], count: Int = 180) -> [Float] {
    guard !samples.isEmpty, count > 0 else { return [] }
    let size = max(1, (samples.count + count - 1) / count)
    let energy = stride(from: 0, to: samples.count, by: size).map { start in
      let area = samples[start..<min(samples.count, start + size)]
      return area.reduce(Float.zero) { $0 + $1 * $1 } / Float(area.count)
    }
    // Unusually loud input should not flatten the entire recording.
    let peak = max(1e-6, energy.sorted()[Int(Double(energy.count - 1) * 0.98)])
    return energy.map { min(1, pow($0 / peak, 0.28)) }
  }
}

/// CaptureRing.receive is the daily recorder's allocation-free producer.
/// Only the main run loop drains it, in short blocks, even during menus.
@MainActor final class LabMic {
  private let engine = AVAudioEngine()
  private var ring: CaptureRing?
  private var stream: LabAudio?
  private var timer: Timer?
  var pcm: [Float] { stream?.samples ?? [] }

  private nonisolated static func sink(for ring: CaptureRing) -> AVAudioSinkNode {
    AVAudioSinkNode { _, count, list in
      ring.receive(list, frameCount: count)
      return noErr
    }
  }

  func start(tick: @escaping @MainActor (Error?) -> Void) throws {
    try ObjCException.catching {
      let input = engine.inputNode
      guard let format = CaptureAudioFormat.sinkConnectionFormat(for: input.outputFormat(forBus: 0)),
            let ring = CaptureRing(format: format) else { throw LabAudioError.format }
      let stream = try LabAudio(format: format)
      let sink = Self.sink(for: ring)
      engine.attach(sink)
      engine.connect(input, to: sink, format: format)
      engine.prepare()
      ring.arm()
      do { try engine.start() }
      catch { ring.disarm(); throw error }
      self.ring = ring
      self.stream = stream
    }
    let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, let stream = self.stream, let ring = self.ring else { return }
        do {
          guard self.engine.isRunning else { throw LabAudioError.interrupted }
          try stream.drain(ring)
          tick(nil)
        } catch { tick(error) }
      }
    }
    self.timer = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  func stop() throws -> [Float] {
    timer?.invalidate()
    timer = nil
    guard let ring, let stream else { return [] }
    self.ring = nil
    self.stream = nil
    ring.disarm()
    try ObjCException.catching { engine.stop() }
    try stream.drain(ring, final: true)
    return stream.samples
  }
}
