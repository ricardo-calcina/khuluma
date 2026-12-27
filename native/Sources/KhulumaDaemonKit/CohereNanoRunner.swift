// Adapted from FluidInference/FluidAudio, CoherePipeline.swift (Apache-2.0).
// See assets/FluidAudio-LICENSE.txt. Khuluma uses a sparse mel filterbank,
// reused Core ML buffers and synchronous greedy decoding for Nano v3.
import Accelerate
@preconcurrency import CoreML
import Darwin
@preconcurrency import FluidAudio
import Foundation

/// Vectorized FilterbankFeatures-compatible mel spectrogram for Cohere
/// Transcribe 2.0 Nano. Produces the same `[1, 128, 3500]` features as
/// FluidAudio's `CohereMelSpectrogram` (within ~1e-4 FP32 rounding) while
/// eliminating the dense triple-nested zero-heavy filterbank loop and
/// intermediate multi-megabyte buffers.
final class CohereMelFrontend {
  static let sampleRate = CohereAsrConfig.sampleRate
  static let winLength = 400
  static let hopLength = CohereAsrConfig.MelSpec.hopLength
  static let nMels = CohereAsrConfig.numMelBins
  static let nFFT = CohereAsrConfig.MelSpec.nFFT
  static let fixedFrames = 3_500
  static let preemph = CohereAsrConfig.MelSpec.preemphasis
  static let logZeroGuard: Float = 5.960_464_5e-08  // 2^-24
  static let cmvnEpsilon: Float = 1.0e-5

  private let paddedWindow: [Float]
  /// Compressed sparse rows of the 128×257 Slaney mel filterbank (~1.5% non-zero).
  private let rowStart: [Int]
  private let rowCount: [Int]
  private let rowOffset: [Int]
  private let sparseWeights: [Float]
  private let fftSetup: vDSP.FFT<DSPSplitComplex>

  /// Reusable per-frame FFT scratch buffers (owned by the serialized runner).
  private var realp: [Float]
  private var imagp: [Float]
  private var windowed: [Float]
  private var powerFrame: [Float]
  private var paddedAudio: [Float] = []

  init() {
    var hann = [Float](repeating: 0, count: Self.winLength)
    let denom = Float(Self.winLength - 1)
    for n in 0..<Self.winLength {
      hann[n] = 0.5 * (1.0 - cos(2.0 * .pi * Float(n) / denom))
    }
    var padded = [Float](repeating: 0, count: Self.nFFT)
    let padLeft = (Self.nFFT - Self.winLength) / 2
    for n in 0..<Self.winLength { padded[padLeft + n] = hann[n] }
    self.paddedWindow = padded

    let nBins = Self.nFFT / 2 + 1
    let fftFreqs = (0..<nBins).map { Float(Self.sampleRate) * Float($0) / Float(Self.nFFT) }
    let melMin = Self.hzToMelSlaney(CohereAsrConfig.MelSpec.fMin)
    let melMax = Self.hzToMelSlaney(CohereAsrConfig.MelSpec.fMax)
    let step = (melMax - melMin) / Float(Self.nMels + 1)
    let hzPoints = (0..<(Self.nMels + 2)).map { Self.melToHzSlaney(melMin + Float($0) * step) }

    var starts = [Int](repeating: 0, count: Self.nMels)
    var counts = [Int](repeating: 0, count: Self.nMels)
    var offsets = [Int](repeating: 0, count: Self.nMels)
    var weights: [Float] = []
    weights.reserveCapacity(600)

    var row = [Float](repeating: 0, count: nBins)
    for m in 0..<Self.nMels {
      let lower = hzPoints[m]
      let center = hzPoints[m + 1]
      let upper = hzPoints[m + 2]
      let leftDen = max(center - lower, 1e-10)
      let rightDen = max(upper - center, 1e-10)
      let enorm: Float = 2.0 / max(upper - lower, 1e-10)
      var first = -1
      var last = -1
      for k in 0..<nBins {
        let f = fftFreqs[k]
        if f < lower || f > upper {
          row[k] = 0
          continue
        }
        let w = ((f <= center) ? (f - lower) / leftDen : (upper - f) / rightDen) * enorm
        row[k] = w
        if w != 0 {
          if first == -1 { first = k }
          last = k
        }
      }
      offsets[m] = weights.count
      if first >= 0 {
        starts[m] = first
        counts[m] = last - first + 1
        weights.append(contentsOf: row[first...last])
      }
    }
    self.rowStart = starts
    self.rowCount = counts
    self.rowOffset = offsets
    self.sparseWeights = weights

    let log2n = vDSP_Length(Int(log2(Double(Self.nFFT))))
    guard let setup = vDSP.FFT(log2n: log2n, radix: .radix2, ofType: DSPSplitComplex.self) else {
      preconditionFailure("vDSP.FFT setup failed for n=\(Self.nFFT)")
    }
    self.fftSetup = setup

    let halfN = Self.nFFT / 2
    self.realp = [Float](repeating: 0, count: halfN)
    self.imagp = [Float](repeating: 0, count: halfN)
    self.windowed = [Float](repeating: 0, count: Self.nFFT)
    self.powerFrame = [Float](repeating: 0, count: nBins)
  }

  /// Writes the `[128, 3500]` row-major mel features into `dest` and returns
  /// `featureLength` (the valid frame count clamped to `fixedFrames`).
  func computeInto(audio: [Float], dest: UnsafeMutablePointer<Float>) -> Int {
    let validFrames = min(max(0, audio.count) / Self.hopLength, Self.fixedFrames)
    guard validFrames > 0 else {
      memset(dest, 0, Self.nMels * Self.fixedFrames * MemoryLayout<Float>.size)
      return 0
    }

    let padSize = Self.nFFT / 2
    let paddedCount = audio.count + 2 * padSize
    if paddedAudio.count < paddedCount {
      paddedAudio = [Float](repeating: 0, count: paddedCount)
    }
    paddedAudio.withUnsafeMutableBufferPointer { dst in
      guard let base = dst.baseAddress else { return }
      memset(base, 0, padSize * MemoryLayout<Float>.size)
      memset(base + padSize + audio.count, 0, padSize * MemoryLayout<Float>.size)
      audio.withUnsafeBufferPointer { src in
        guard let sBase = src.baseAddress, !audio.isEmpty else { return }
        let p = base + padSize
        p[0] = sBase[0]
        if audio.count > 1 {
          var negPre = -Self.preemph
          vDSP_vsma(sBase, 1, &negPre, sBase + 1, 1, p + 1, 1, vDSP_Length(audio.count - 1))
        }
      }
    }

    let halfN = Self.nFFT / 2
    var scaleSquared: Float = 0.25  // (0.5)^2 matches rfft scaling

    paddedAudio.withUnsafeBufferPointer { padBuf in
      paddedWindow.withUnsafeBufferPointer { winBuf in
        realp.withUnsafeMutableBufferPointer { rBuf in
          imagp.withUnsafeMutableBufferPointer { iBuf in
            windowed.withUnsafeMutableBufferPointer { wBuf in
              powerFrame.withUnsafeMutableBufferPointer { pBuf in
                sparseWeights.withUnsafeBufferPointer { wtBuf in
                  guard let padBase = padBuf.baseAddress,
                        let winBase = winBuf.baseAddress,
                        let rBase = rBuf.baseAddress,
                        let iBase = iBuf.baseAddress,
                        let wBase = wBuf.baseAddress,
                        let pBase = pBuf.baseAddress,
                        let wtBase = wtBuf.baseAddress
                  else { return }

                  var split = DSPSplitComplex(realp: rBase, imagp: iBase)
                  let wComplex = UnsafeRawPointer(wBase).assumingMemoryBound(to: DSPComplex.self)

                  // Only compute frames 0..<validFrames; trailing frames are zeroed below.
                  for frame in 0..<validFrames {
                    vDSP_vmul(
                      padBase + frame * Self.hopLength, 1,
                      winBase, 1,
                      wBase, 1,
                      vDSP_Length(Self.nFFT))
                    vDSP_ctoz(wComplex, 2, &split, 1, vDSP_Length(halfN))
                    fftSetup.forward(input: split, output: &split)

                    let r0 = rBase[0]
                    let i0 = iBase[0]
                    pBase[0] = r0 * r0 * scaleSquared
                    pBase[halfN] = i0 * i0 * scaleSquared
                    var interior = DSPSplitComplex(realp: rBase + 1, imagp: iBase + 1)
                    vDSP_zvmags(&interior, 1, pBase + 1, 1, vDSP_Length(halfN - 1))
                    vDSP_vsmul(pBase + 1, 1, &scaleSquared, pBase + 1, 1, vDSP_Length(halfN - 1))

                    for m in 0..<Self.nMels {
                      let count = rowCount[m]
                      let start = rowStart[m]
                      let offset = rowOffset[m]
                      var sum: Float = 0
                      for j in 0..<count {
                        sum += wtBase[offset + j] * pBase[start + j]
                      }
                      dest[m * Self.fixedFrames + frame] = sum
                    }
                  }
                }
              }
            }
          }
        }
      }
    }

    var guardVal = Self.logZeroGuard
    var count32 = Int32(validFrames)
    let tailCount = Self.fixedFrames - validFrames
    for m in 0..<Self.nMels {
      let row = dest + m * Self.fixedFrames
      vDSP_vsadd(row, 1, &guardVal, row, 1, vDSP_Length(validFrames))
      vvlogf(row, row, &count32)
      if validFrames > 1 {
        var mean: Float = 0
        vDSP_meanv(row, 1, &mean, vDSP_Length(validFrames))
        var negMean = -mean
        vDSP_vsadd(row, 1, &negMean, row, 1, vDSP_Length(validFrames))
        var ssq: Float = 0
        vDSP_svesq(row, 1, &ssq, vDSP_Length(validFrames))
        var std = sqrt(ssq / Float(validFrames - 1))
        if !std.isFinite { std = 0.0 }
        var invDenom = 1.0 / (std + Self.cmvnEpsilon)
        vDSP_vsmul(row, 1, &invDenom, row, 1, vDSP_Length(validFrames))
      }
      if tailCount > 0 {
        memset(row + validFrames, 0, tailCount * MemoryLayout<Float>.size)
      }
    }

    return validFrames
  }

  private static let slaneyMinLogHz: Float = 1000.0
  private static let slaneyMinLogMel: Float = 15.0
  private static let slaneyLogStep: Float = 0.06875177742  // log(6.4) / 27

  private static func hzToMelSlaney(_ hz: Float) -> Float {
    let fSp: Float = 200.0 / 3.0
    if hz >= slaneyMinLogHz {
      return slaneyMinLogMel + log(hz / slaneyMinLogHz) / slaneyLogStep
    }
    return hz / fSp
  }

  private static func melToHzSlaney(_ mel: Float) -> Float {
    let fSp: Float = 200.0 / 3.0
    if mel >= slaneyMinLogMel {
      return slaneyMinLogHz * exp(slaneyLogStep * (mel - slaneyMinLogMel))
    }
    return fSp * mel
  }
}

/// Fast single-threaded execution runner for a loaded Cohere Transcribe 2.0 Nano
/// (`q8/`) model. Owned exclusively by `ASREngine` behind its `SerialGate` and
/// released whenever the daemon switches models.
final class CohereNanoRunner: @unchecked Sendable {
  private let models: CoherePipeline.LoadedModels
  private var compactModel: MLModel?
  var shortEncoder: ShortNanoEncoder?
  private(set) var shortPredictions = 0
  var hasCompactDecoder: Bool { compactModel != nil }
  private(set) var didUseCompactDecoder = false
  private let mel = CohereMelFrontend()
  private let melArray: MLMultiArray
  private let featureLengthArray: MLMultiArray
  private let encoderProvider: MLDictionaryFeatureProvider
  private let inputId: MLMultiArray
  private let positionId: MLMultiArray
  private let selfMask: MLMultiArray?
  private let initialK: [MLMultiArray]
  private let initialV: [MLMultiArray]
  private var crossMask: MLMultiArray?
  private var crossMaskSeqLen = 0
  private let neg1e4HalfBits: UInt16 = Float16(-1.0e4).bitPattern

  init(models: CoherePipeline.LoadedModels, compactModel: MLModel? = nil) throws {
    self.compactModel = compactModel
    self.models = models
    self.melArray = try MLMultiArray(
      shape: [1, NSNumber(value: CohereAsrConfig.numMelBins), NSNumber(value: CohereMelFrontend.fixedFrames)],
      dataType: .float32)
    self.featureLengthArray = try MLMultiArray(shape: [1], dataType: .int32)
    self.encoderProvider = try MLDictionaryFeatureProvider(dictionary: [
      "input_features": MLFeatureValue(multiArray: melArray),
      "feature_length": MLFeatureValue(multiArray: featureLengthArray),
    ])
    self.inputId = try MLMultiArray(shape: [1, 1], dataType: .int32)
    self.positionId = try MLMultiArray(shape: [1, 1], dataType: .int32)

    if models.decoderVariant.usesStaticSelfMask {
      self.selfMask = try MLMultiArray(
        shape: [1, 1, 1, NSNumber(value: models.cacheLength)],
        dataType: models.cacheDataType)
    } else {
      self.selfMask = nil
    }

    let cacheShape: [NSNumber] = [
      1,
      NSNumber(value: models.numKVHeads),
      NSNumber(value: models.cacheLength),
      NSNumber(value: models.headDim),
    ]
    var ks: [MLMultiArray] = []
    var vs: [MLMultiArray] = []
    ks.reserveCapacity(models.numDecoderLayers)
    vs.reserveCapacity(models.numDecoderLayers)
    for _ in 0..<models.numDecoderLayers {
      let k = try MLMultiArray(shape: cacheShape, dataType: models.cacheDataType)
      let v = try MLMultiArray(shape: cacheShape, dataType: models.cacheDataType)
      Self.zeroFill(k)
      Self.zeroFill(v)
      ks.append(k)
      vs.append(v)
    }
    self.initialK = ks
    self.initialV = vs
  }

  /// Fast path for 16 kHz mono 16-bit signed LE PCM WAV files (what
  /// `NativeTranscriber` writes for every dictation take). Matches
  /// `AVAudioFile` / `AudioConverter` bit-for-bit (`Int16 / 32768.0`).
  /// Returns `nil` for any other container, sample rate, channel count, or
  /// malformed header so callers fall back to `AudioConverter`.
  static func fastReadPCM16Mono16kWAV(_ url: URL) -> [Float]? {
    guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
          data.count >= 44
    else { return nil }

    return data.withUnsafeBytes { raw -> [Float]? in
      guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return nil }
      // "RIFF" .... "WAVE"
      guard base[0] == 0x52, base[1] == 0x49, base[2] == 0x46, base[3] == 0x46,
            base[8] == 0x57, base[9] == 0x41, base[10] == 0x56, base[11] == 0x45
      else { return nil }

      @inline(__always) func u16(_ offset: Int) -> UInt16 {
        UInt16(base[offset]) | (UInt16(base[offset + 1]) << 8)
      }
      @inline(__always) func u32(_ offset: Int) -> UInt32 {
        UInt32(base[offset])
          | (UInt32(base[offset + 1]) << 8)
          | (UInt32(base[offset + 2]) << 16)
          | (UInt32(base[offset + 3]) << 24)
      }

      guard Int(u32(4)) + 8 == data.count else { return nil }
      var fmtValid = false
      var dataRange: Range<Int>?
      var offset = 12
      while offset + 8 <= data.count {
        let size = Int(u32(offset + 4))
        let payloadStart = offset + 8
        let payloadEnd = payloadStart + size
        guard size >= 0, payloadEnd <= data.count else { return nil }

        // "fmt "
        if base[offset] == 0x66, base[offset + 1] == 0x6D, base[offset + 2] == 0x74, base[offset + 3] == 0x20 {
          guard !fmtValid, size >= 16 else { return nil }
          let audioFormat = u16(payloadStart)
          let channels = u16(payloadStart + 2)
          let sampleRate = u32(payloadStart + 4)
          let blockAlign = u16(payloadStart + 12)
          let bitsPerSample = u16(payloadStart + 14)
          guard audioFormat == 1, channels == 1, sampleRate == 16_000, blockAlign == 2, bitsPerSample == 16 else {
            return nil
          }
          fmtValid = true
        } else if base[offset] == 0x64, base[offset + 1] == 0x61, base[offset + 2] == 0x74, base[offset + 3] == 0x61 {
          // "data"
          guard fmtValid, size > 0, size % 2 == 0, payloadEnd == data.count else { return nil }
          dataRange = payloadStart..<payloadEnd
          break
        }
        offset = payloadEnd + (size & 1)
      }

      guard fmtValid, let range = dataRange else { return nil }
      let count = (range.upperBound - range.lowerBound) / 2
      guard (Int(bitPattern: base) + range.lowerBound).isMultiple(of: MemoryLayout<Int16>.alignment) else { return nil }

      var samples = [Float](repeating: 0, count: count)
      let pcmPtr = UnsafeRawPointer(base + range.lowerBound).assumingMemoryBound(to: Int16.self)
      vDSP_vflt16(pcmPtr, 1, &samples, 1, vDSP_Length(count))
      var scale: Float = 1.0 / 32768.0
      vDSP_vsmul(samples, 1, &scale, &samples, 1, vDSP_Length(count))
      return samples
    }
  }

  /// Follows the chunk sizes of `CoherePipeline.transcribeLong` for `.transcribe2Nano`:
  /// single-chunk for `<= 35 s`, pause-aligned 20 s chunks for Japanese/Chinese,
  /// and 30 s hop / 5 s overlap sliding window with LCS token merge otherwise.
  func transcribeLong(
    audio: [Float],
    language: CohereAsrConfig.Language?,
    transcriptMode: CohereAsrConfig.TranscriptMode = .clean,
    maxNewTokens: Int? = nil
  ) throws -> String {
    let sr = CohereAsrConfig.sampleRate
    let chunkSamples = Int(CohereAsrConfig.maxAudioSeconds) * sr
    let hopSamples = Int(CohereAsrConfig.chunkHopSeconds) * sr

    if audio.count <= chunkSamples {
      let tokens = try transcribeChunk(
        audio: audio, language: language, transcriptMode: transcriptMode, maxNewTokens: maxNewTokens)
      return Self.convertTokensToText(tokens, vocabulary: models.vocabulary)
    }

    if let language, language.writesWithoutSpaces {
      let chunks = Self.pauseAlignedChunks(
        audio,
        maxChunkSamples: Int(CohereAsrConfig.pauseChunkSeconds * Float(sr)),
        searchSamples: Int(CohereAsrConfig.pauseSearchSeconds * Float(sr)),
        windowSamples: CohereAsrConfig.pauseEnergyWindowSamples)
      var texts: [String] = []
      texts.reserveCapacity(chunks.count)
      for range in chunks {
        let tokens = try transcribeChunk(
          audio: Array(audio[range]), language: language,
          transcriptMode: transcriptMode, maxNewTokens: maxNewTokens)
        let text = Self.convertTokensToText(tokens, vocabulary: models.vocabulary)
          .trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { texts.append(text) }
      }
      return texts.joined()
    }

    var mergedTokens: [Int] = []
    var start = 0
    var chunkIndex = 0
    while start < audio.count {
      let end = min(start + chunkSamples, audio.count)
      if chunkIndex > 0, (end - start) <= (chunkSamples - hopSamples) {
        break
      }
      let tokens = try transcribeChunk(
        audio: Array(audio[start..<end]), language: language,
        transcriptMode: transcriptMode, maxNewTokens: maxNewTokens)
      mergedTokens = Self.mergeTokenStreams(prefix: mergedTokens, suffix: tokens, vocabulary: models.vocabulary)
      chunkIndex += 1
      if end >= audio.count { break }
      start += hopSamples
    }
    return Self.convertTokensToText(mergedTokens, vocabulary: models.vocabulary)
  }

  /// One window, prompt to EOS, as token ids. Internal so the upstream parity
  /// tests can compare it with `CoherePipeline.transcribe(...).tokenIds`.
  func transcribeChunk(
    audio: [Float],
    language: CohereAsrConfig.Language?,
    transcriptMode: CohereAsrConfig.TranscriptMode,
    maxNewTokens: Int?,
    allowCompact: Bool = true
  ) throws -> [Int] {
    // Bound the lifetime of temporary Objective-C objects on long imports.
    try autoreleasepool {
      let prompt = try models.model.promptSequence(language: language, mode: transcriptMode)
      let melPtr = melArray.dataPointer.bindMemory(
        to: Float.self, capacity: CohereAsrConfig.numMelBins * CohereMelFrontend.fixedFrames)
      let featureLength = mel.computeInto(audio: audio, dest: melPtr)
      guard featureLength > 0 else {
        throw CohereAsrError.invalidInput("Audio too short to extract mel features")
      }

      guard !prompt.isEmpty else {
        throw CohereAsrError.encodingFailed("Invalid Nano prompt")
      }
      let capacity = max(0, models.cacheLength - prompt.count + 1)
      let budget = maxNewTokens.map { max(0, min($0, capacity)) } ?? capacity
      let effectiveMax = max(0, min(budget + prompt.count - 1, models.cacheLength))

      if allowCompact, let compactModel, let shortEncoder, featureLength <= ShortNanoEncoder.frames {
        do {
          let hidden = try shortEncoder.encode(melArray, valid: featureLength)
          let valid = models.model.encoderValidFrames(
            featureLength: featureLength, encoderSeqLen: CompactNanoDecoder.frames)
          let tokens = try decodeGreedy(
            decoder: compactModel, encoderHidden: hidden,
            encoderSeqLen: CompactNanoDecoder.frames, encoderValidFrames: valid,
            prompt: prompt, effectiveMax: effectiveMax)
          if shortPredictions == 0 { ShortNanoEncoder.log("active, first prediction succeeded") }
          shortPredictions += 1
          return tokens
        } catch {
          // Retry through the existing full encoder and decoder selection
          // with the untouched mel buffer and fresh token caches.
          self.shortEncoder = nil
          ShortNanoEncoder.log("short-window encode or decode failed (code \((error as NSError).code)), disabled until next load")
        }
      }

      featureLengthArray.dataPointer.bindMemory(to: Int32.self, capacity: 1)[0] = Int32(featureLength)
      let encoderOutput = try models.encoder.prediction(from: encoderProvider)
      guard let encoderHidden = encoderOutput.featureValue(for: "hidden_states")?.multiArrayValue else {
        throw CohereAsrError.encodingFailed("Encoder output missing 'hidden_states'")
      }
      guard encoderHidden.shape.count >= 2 else {
        throw CohereAsrError.encodingFailed("Invalid Nano encoder shape")
      }
      let encoderSeqLen = encoderHidden.shape[1].intValue
      let encoderValid = models.model.encoderValidFrames(
        featureLength: featureLength, encoderSeqLen: encoderSeqLen)

      if allowCompact, let compactModel,
         let prefix = CompactNanoDecoder.prefix(encoderHidden, valid: encoderValid) {
        do {
          let tokens = try decodeGreedy(
            decoder: compactModel, encoderHidden: prefix,
            encoderSeqLen: CompactNanoDecoder.frames, encoderValidFrames: encoderValid,
            prompt: prompt, effectiveMax: effectiveMax)
          if !didUseCompactDecoder {
            didUseCompactDecoder = true
            CompactNanoDecoder.log("active, first prediction succeeded")
          }
          return tokens
        } catch {
          // Reuse the untouched encoder result with fresh token caches below.
          // Avoid retrying an incompatible specialization on subsequent takes.
          CompactNanoDecoder.log("prediction failed (code \((error as NSError).code)), disabled until next load")
          self.compactModel = nil
          self.shortEncoder = nil
        }
      } else if allowCompact, compactModel != nil, encoderValid <= CompactNanoDecoder.frames {
        CompactNanoDecoder.log("incompatible encoder output, disabled until next load")
        self.compactModel = nil
        self.shortEncoder = nil
      }

      return try decodeGreedy(
        decoder: models.decoder,
        encoderHidden: encoderHidden,
        encoderSeqLen: encoderSeqLen,
        encoderValidFrames: encoderValid,
        prompt: prompt,
        effectiveMax: effectiveMax)
    }
  }

  /// Reusable Core ML input provider for `decodeGreedy`: avoids allocating a
  /// dictionary, interpolated cache keys, `MLFeatureValue` wrappers and an
  /// `MLDictionaryFeatureProvider` on every autoregressive token step.
  private final class GreedyDecoderInputs: NSObject, MLFeatureProvider {
    let featureNames: Set<String>
    let inputId: MLFeatureValue
    let positionId: MLFeatureValue
    let encoderHidden: MLFeatureValue
    let crossMask: MLFeatureValue
    var attentionMask: MLFeatureValue
    var kCaches: [MLFeatureValue]
    var vCaches: [MLFeatureValue]
    private let cacheIndices: [String: (isKey: Bool, layer: Int)]

    init(
      inputId: MLFeatureValue,
      positionId: MLFeatureValue,
      encoderHidden: MLFeatureValue,
      crossMask: MLFeatureValue,
      attentionMask: MLFeatureValue,
      kCaches: [MLFeatureValue],
      vCaches: [MLFeatureValue]
    ) {
      self.inputId = inputId
      self.positionId = positionId
      self.encoderHidden = encoderHidden
      self.crossMask = crossMask
      self.attentionMask = attentionMask
      self.kCaches = kCaches
      self.vCaches = vCaches
      var names: Set<String> = [
        "input_id", "position_id", "encoder_hidden_states", "cross_attention_mask", "attention_mask",
      ]
      var indices: [String: (isKey: Bool, layer: Int)] = [:]
      indices.reserveCapacity(kCaches.count * 2)
      for i in 0..<kCaches.count {
        let kName = "k_cache_\(i)"
        let vName = "v_cache_\(i)"
        names.insert(kName)
        names.insert(vName)
        indices[kName] = (true, i)
        indices[vName] = (false, i)
      }
      self.featureNames = names
      self.cacheIndices = indices
    }

    func featureValue(for featureName: String) -> MLFeatureValue? {
      switch featureName {
      case "input_id": return inputId
      case "position_id": return positionId
      case "encoder_hidden_states": return encoderHidden
      case "cross_attention_mask": return crossMask
      case "attention_mask": return attentionMask
      default:
        guard let slot = cacheIndices[featureName] else { return nil }
        return slot.isKey ? kCaches[slot.layer] : vCaches[slot.layer]
      }
    }
  }

  private func decodeGreedy(
    decoder: MLModel,
    encoderHidden: MLMultiArray,
    encoderSeqLen: Int,
    encoderValidFrames: Int,
    prompt: [Int],
    effectiveMax: Int
  ) throws -> [Int] {
    let crossMask = try preparedCrossAttentionMask(
      encoderSeqLen: encoderSeqLen, encoderValid: encoderValidFrames)
    let numLayers = models.numDecoderLayers
    let dtype = models.cacheDataType

    // Static self-attention mask starts fully masked (-1e4); each step unmasks
    // only slot `step` to 0 in O(1).
    if let selfMask {
      Self.fill(selfMask, value: -1.0e4, halfBits: neg1e4HalfBits)
    }

    let inPtr = inputId.dataPointer.bindMemory(to: Int32.self, capacity: 1)
    let posPtr = positionId.dataPointer.bindMemory(to: Int32.self, capacity: 1)

    let inputIdValue = MLFeatureValue(multiArray: inputId)
    let posIdValue = MLFeatureValue(multiArray: positionId)
    let hiddenValue = MLFeatureValue(multiArray: encoderHidden)
    let crossMaskValue = MLFeatureValue(multiArray: crossMask)
    let staticSelfMaskValue = selfMask.map { MLFeatureValue(multiArray: $0) }
    let initialSelfMask = staticSelfMaskValue ?? crossMaskValue

    let provider = GreedyDecoderInputs(
      inputId: inputIdValue,
      positionId: posIdValue,
      encoderHidden: hiddenValue,
      crossMask: crossMaskValue,
      attentionMask: initialSelfMask,
      kCaches: initialK.map { MLFeatureValue(multiArray: $0) },
      vCaches: initialV.map { MLFeatureValue(multiArray: $0) }
    )
    let kOutNames = (0..<numLayers).map { "k_cache_\($0)_out" }
    let vOutNames = (0..<numLayers).map { "v_cache_\($0)_out" }

    var outputTokens: [Int] = []
    outputTokens.reserveCapacity(min(effectiveMax, 128))
    var currentToken = prompt[0]

    for step in 0..<effectiveMax {
      if step < prompt.count { currentToken = prompt[step] }
      inPtr[0] = Int32(currentToken)
      posPtr[0] = Int32(step)

      let finished: Bool = try autoreleasepool {
        if let selfMask, let staticSelfMaskValue {
          Self.clearMaskSlot(selfMask, at: step)
          provider.attentionMask = staticSelfMaskValue
        } else {
          let dyn = try MLMultiArray(shape: [1, 1, 1, NSNumber(value: step + 1)], dataType: dtype)
          Self.zeroFill(dyn)
          provider.attentionMask = MLFeatureValue(multiArray: dyn)
        }

        let out = try decoder.prediction(from: provider)

        // Prompt-feeding steps before the last prompt token discard logits;
        // only advance the KV caches.
        if step < prompt.count - 1 {
          try updateCaches(from: out, kOutNames: kOutNames, vOutNames: vOutNames, provider: provider)
          currentToken = prompt[step + 1]
          return false
        }

        guard let logits = out.featureValue(for: "logits")?.multiArrayValue else {
          throw CohereAsrError.decodingFailed("Decoder output missing 'logits'")
        }
        let nextToken = Self.argmax(logits)
        if nextToken == CohereAsrConfig.SpecialTokens.eosToken {
          return true
        }
        outputTokens.append(nextToken)

        try updateCaches(from: out, kOutNames: kOutNames, vOutNames: vOutNames, provider: provider)
        currentToken = nextToken
        return false
      }
      if finished { break }
    }

    return outputTokens
  }

  private func updateCaches(
    from output: MLFeatureProvider,
    kOutNames: [String],
    vOutNames: [String],
    provider: GreedyDecoderInputs
  ) throws {
    for i in 0..<kOutNames.count {
      guard let kOut = output.featureValue(for: kOutNames[i]),
            let vOut = output.featureValue(for: vOutNames[i]),
            kOut.multiArrayValue != nil,
            vOut.multiArrayValue != nil
      else {
        throw CohereAsrError.decodingFailed("Missing updated cache for layer \(i)")
      }
      provider.kCaches[i] = kOut
      provider.vCaches[i] = vOut
    }
  }

  private func preparedCrossAttentionMask(encoderSeqLen: Int, encoderValid: Int) throws -> MLMultiArray {
    let mask: MLMultiArray
    if let existing = crossMask, crossMaskSeqLen == encoderSeqLen {
      mask = existing
    } else {
      let fresh = try MLMultiArray(
        shape: [1, 1, 1, NSNumber(value: encoderSeqLen)], dataType: models.cacheDataType)
      crossMask = fresh
      crossMaskSeqLen = encoderSeqLen
      mask = fresh
    }

    let valid = max(0, min(encoderValid, encoderSeqLen))
    switch mask.dataType {
    case .float16:
      let ptr = mask.dataPointer.bindMemory(to: UInt16.self, capacity: encoderSeqLen)
      if valid > 0 { memset(ptr, 0, valid * MemoryLayout<UInt16>.size) }
      if valid < encoderSeqLen {
        for i in valid..<encoderSeqLen { ptr[i] = neg1e4HalfBits }
      }
    case .float32:
      let ptr = mask.dataPointer.bindMemory(to: Float.self, capacity: encoderSeqLen)
      if valid > 0 { memset(ptr, 0, valid * MemoryLayout<Float>.size) }
      if valid < encoderSeqLen {
        for i in valid..<encoderSeqLen { ptr[i] = -1.0e4 }
      }
    default:
      Self.zeroFill(mask)
      if valid < encoderSeqLen {
        for i in valid..<encoderSeqLen {
          mask[[0, 0, 0, NSNumber(value: i)] as [NSNumber]] = NSNumber(value: -1.0e4)
        }
      }
    }
    return mask
  }

  private static func fill(_ array: MLMultiArray, value: Float, halfBits: UInt16) {
    let count = array.count
    switch array.dataType {
    case .float16:
      let ptr = array.dataPointer.bindMemory(to: UInt16.self, capacity: count)
      for i in 0..<count { ptr[i] = halfBits }
    case .float32:
      let ptr = array.dataPointer.bindMemory(to: Float.self, capacity: count)
      var v = value
      vDSP_vfill(&v, ptr, 1, vDSP_Length(count))
    default:
      let n = NSNumber(value: value)
      for i in 0..<count { array[i] = n }
    }
  }

  private static func clearMaskSlot(_ array: MLMultiArray, at index: Int) {
    switch array.dataType {
    case .float16:
      array.dataPointer.bindMemory(to: UInt16.self, capacity: array.count)[index] = 0
    case .float32:
      array.dataPointer.bindMemory(to: Float.self, capacity: array.count)[index] = 0
    default:
      array[[0, 0, 0, NSNumber(value: index)] as [NSNumber]] = 0
    }
  }

  private static func zeroFill(_ array: MLMultiArray) {
    let count = array.count
    switch array.dataType {
    case .float32:
      memset(array.dataPointer, 0, count * MemoryLayout<Float>.size)
    case .float16:
      memset(array.dataPointer, 0, count * MemoryLayout<UInt16>.size)
    case .int32:
      memset(array.dataPointer, 0, count * MemoryLayout<Int32>.size)
    default:
      for i in 0..<count { array[i] = 0 }
    }
  }

  static func argmax(_ logits: MLMultiArray) -> Int {
    let count = logits.count
    guard count > 0 else { return 0 }
    switch logits.dataType {
    case .float32:
      let ptr = logits.dataPointer.bindMemory(to: Float.self, capacity: count)
      var maxIdx: vDSP_Length = 0
      var maxVal: Float = 0
      vDSP_maxvi(ptr, 1, &maxVal, &maxIdx, vDSP_Length(count))
      return Int(maxIdx)
    case .float16:
      let ptr = logits.dataPointer.bindMemory(to: Float16.self, capacity: count)
      let first = ptr[0]
      if count < 16 || first.isNaN {
        var bestIdx = 0
        var bestVal = first
        for i in 1..<count {
          let v = ptr[i]
          if v > bestVal {
            bestVal = v
            bestIdx = i
          }
        }
        return bestIdx
      }
      let raw = UnsafeRawPointer(ptr)
      let vecCount = count / 8
      var vecMax = SIMD8<Float16>(repeating: first)
      for v in 0..<vecCount {
        let chunk = raw.loadUnaligned(fromByteOffset: v * 16, as: SIMD8<Float16>.self)
        vecMax.replace(with: chunk, where: chunk .> vecMax)
      }
      var bestVal = vecMax.max()
      let tailStart = vecCount * 8
      for i in tailStart..<count {
        let v = ptr[i]
        if v > bestVal { bestVal = v }
      }
      let target = SIMD8<Float16>(repeating: bestVal)
      for v in 0..<vecCount {
        let chunk = raw.loadUnaligned(fromByteOffset: v * 16, as: SIMD8<Float16>.self)
        if any(chunk .== target) {
          let base = v * 8
          for lane in 0..<8 where chunk[lane] == bestVal {
            return base + lane
          }
        }
      }
      for i in tailStart..<count where ptr[i] == bestVal {
        return i
      }
      return 0
    default:
      var bestIdx = 0
      var bestVal = logits[0].floatValue
      for i in 1..<count {
        let v = logits[i].floatValue
        if v > bestVal {
          bestVal = v
          bestIdx = i
        }
      }
      return bestIdx
    }
  }

  // MARK: - Long-form chunking, token merge, and detokenization

  static func pauseAlignedChunks(
    _ audio: [Float], maxChunkSamples: Int, searchSamples: Int, windowSamples: Int
  ) -> [Range<Int>] {
    guard audio.count > maxChunkSamples, maxChunkSamples > 0 else {
      return audio.isEmpty ? [] : [0..<audio.count]
    }
    var chunks: [Range<Int>] = []
    var start = 0
    while start < audio.count {
      let limit = start + maxChunkSamples
      if limit >= audio.count {
        chunks.append(start..<audio.count)
        break
      }
      let cut = quietestWindowStart(
        audio, from: max(start, limit - searchSamples), to: limit, windowSamples: windowSamples)
      let end = max(start + 1, cut)
      chunks.append(start..<end)
      start = end
    }
    return chunks
  }

  static func quietestWindowStart(
    _ audio: [Float], from: Int, to: Int, windowSamples: Int
  ) -> Int {
    guard to - from > windowSamples, windowSamples > 0 else { return (from + to) / 2 }
    var quietest = from
    var lowest = Float.infinity
    audio.withUnsafeBufferPointer { samples in
      guard let base = samples.baseAddress else { return }
      var offset = from
      while offset + windowSamples < to {
        var energy: Float = 0
        vDSP_svesq(base + offset, 1, &energy, vDSP_Length(windowSamples))
        if energy < lowest {
          lowest = energy
          quietest = offset
        }
        offset += windowSamples
      }
    }
    return quietest
  }

  static func mergeTokenStreams(
    prefix: [Int], suffix: [Int], vocabulary: [Int: String] = [:], windowTokens: Int = 48, minMatch: Int = 4
  ) -> [Int] {
    if prefix.isEmpty { return suffix }
    if suffix.isEmpty { return prefix }

    let pTail = Array(prefix.suffix(windowTokens))
    let sHead = Array(suffix.prefix(windowTokens))
    let m = pTail.count
    let n = sHead.count
    if m == 0 || n == 0 { return prefix + suffix }

    var dp = [Int](repeating: 0, count: n + 1)
    var bestLen = 0
    var bestPEnd = 0
    var bestSEnd = 0
    for i in 1...m {
      var prev = 0
      for j in 1...n {
        let temp = dp[j]
        if pTail[i - 1] == sHead[j - 1] {
          dp[j] = prev + 1
          if dp[j] > bestLen || (dp[j] == bestLen && i > bestPEnd) {
            bestLen = dp[j]
            bestPEnd = i
            bestSEnd = j
          }
        } else {
          dp[j] = 0
        }
        prev = temp
      }
    }

    guard bestLen >= minMatch else { return prefix + suffix }
    let prefixDrop = m - bestPEnd
    guard prefixDrop + bestSEnd <= windowTokens else {
      // Repeated sentences can produce a longer match outside the overlap.
      // Only join on a verified boundary when that match is unusable.
      for length in stride(from: min(m, n), through: minMatch, by: -1) {
        if pTail.suffix(length).elementsEqual(sHead.prefix(length)) {
          return prefix + suffix.dropFirst(length)
        }
      }
      // A chunk can capitalize its first word and split it differently.
      // Compare only complete decoded boundaries with at least four words.
      if !vocabulary.isEmpty {
        var endings = Set<String>()
        for length in stride(from: m, through: minMatch, by: -1) {
          guard length == prefix.count || vocabulary[pTail[m - length]]?.hasPrefix("▁") == true else { continue }
          let text = convertTokensToText(Array(pTail.suffix(length)), vocabulary: vocabulary)
          if text.split(separator: " ").count < 4 { break }
          endings.insert(text.lowercased())
        }
        for length in stride(from: n, through: minMatch, by: -1) {
          guard length == suffix.count || vocabulary[suffix[length]]?.hasPrefix("▁") == true else { continue }
          let text = convertTokensToText(Array(sHead.prefix(length)), vocabulary: vocabulary)
          if endings.contains(text.lowercased()) { return prefix + suffix.dropFirst(length) }
        }
      }
      return prefix + suffix
    }
    return Array(prefix.prefix(prefix.count - prefixDrop)) + Array(suffix.dropFirst(bestSEnd))
  }

  static func convertTokensToText(_ tokenIds: [Int], vocabulary: [Int: String]) -> String {
    guard !tokenIds.isEmpty else { return "" }
    var out = ""
    var byteBuf: [UInt8] = []

    @inline(__always) func flushBytes() {
      if !byteBuf.isEmpty {
        out.append(String(decoding: byteBuf, as: UTF8.self))
        byteBuf.removeAll(keepingCapacity: true)
      }
    }

    for tokenId in tokenIds {
      if tokenId <= 4 || tokenId == CohereAsrConfig.SpecialTokens.eosToken { continue }
      guard let piece = vocabulary[tokenId], !piece.isEmpty else { continue }
      if piece.hasPrefix("<|") { continue }
      if let b = parseByteFallback(piece) {
        byteBuf.append(b)
        continue
      }
      flushBytes()
      out.append(piece)
    }
    flushBytes()
    return out.replacingOccurrences(of: "\u{2581}", with: " ")
      .trimmingCharacters(in: .whitespaces)
  }

  private static func parseByteFallback(_ piece: String) -> UInt8? {
    guard piece.count == 6, piece.hasPrefix("<0x"), piece.hasSuffix(">") else { return nil }
    let start = piece.index(piece.startIndex, offsetBy: 3)
    let end = piece.index(piece.endIndex, offsetBy: -1)
    return UInt8(piece[start..<end], radix: 16)
  }
}
