import Foundation

// khulumad's wire protocol: one newline-terminated JSON request per
// connection, one JSON response. Shared by the daemon (KhulumaDaemonKit) and
// its client (KhulumaCore's DaemonClient), so both ends read and write the
// same types. Foundation only: no engine code comes with it.

/// Version reported by `khulumad version` and in ping responses.
public enum DaemonInfo {
  public static let daemonVersion = "0.5.0"
  public static let engineName = "swift_parakeet"
  /// Reported for Cohere Transcribe 2.0 Nano takes (`cohere-2-nano`), so a
  /// log or a CLI `--format json` line names the model that actually ran.
  public static let cohereEngineName = "swift_cohere"
  /// The model version that selects Cohere Transcribe 2.0 Nano (`q8/`).
  public static let cohereModelVersion = "cohere-2-nano"
  /// Nano Fast takes the pinned speech pack directory and English audio.
  public static let fastNanoVersion = "cohere-2-nano-fast"
  public static let fastNanoName = "cohere-transcribe-2.0-nano-fast"
  public static let ultraVersion = "ultra"
  public static let speechPack = "Speech-v1"
  public static let ultraFolder = "Parakeet-Ultra"
  /// What Cohere's model is called in output: its cache folder is only `q8`.
  public static let cohereModelName = "cohere-transcribe-2.0-nano"

  /// Whether a request's model version names Cohere Transcribe 2.0 Nano.
  static func isCohere(_ version: String?) -> Bool {
    let label = version?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return label == cohereModelVersion || label == fastNanoVersion
  }

  /// The engine name a model version runs on (Parakeet unless it is Cohere's).
  public static func engineName(forModelVersion version: String?) -> String {
    isCohere(version) ? cohereEngineName : engineName
  }

  /// The model name output reports: Cohere's own name (its folder is `q8`),
  /// else the model folder's name.
  public static func modelName(forModelVersion version: String?, path: String) -> String {
    if version?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == fastNanoVersion { return fastNanoName }
    return isCohere(version) ? cohereModelName : (path as NSString).lastPathComponent
  }
}

public enum DaemonOperation: String, Codable, Sendable {
  case ping
  case warmup
  case transcribe
}

/// One newline-terminated JSON request per connection, optionally followed
/// immediately by `pcmBytes` of raw little-endian 16 kHz mono Float32 audio.
public struct DaemonRequest: Codable, Sendable {
  public let id: String
  public let op: DaemonOperation
  public let wavPath: String?
  public let language: String?
  public let flow: String?
  public let modelPath: String?
  public let modelVersion: String?
  /// Length in bytes of raw 16 kHz mono Float32 PCM following the newline,
  /// avoiding a temp WAV roundtrip when set.
  public let pcmBytes: Int?

  public init(
    id: String,
    op: DaemonOperation,
    wavPath: String? = nil,
    language: String? = nil,
    flow: String? = nil,
    modelPath: String? = nil,
    modelVersion: String? = nil,
    pcmBytes: Int? = nil
  ) {
    self.id = id
    self.op = op
    self.wavPath = wavPath
    self.language = language
    self.flow = flow
    self.modelPath = modelPath
    self.modelVersion = modelVersion
    self.pcmBytes = pcmBytes
  }

  enum CodingKeys: String, CodingKey {
    case id
    case op
    case wavPath = "wav_path"
    case language
    case flow
    case modelPath = "model_path"
    case modelVersion = "model_version"
    case pcmBytes = "pcm_bytes"
  }
}

/// One newline-terminated JSON response. Optional fields are omitted when nil,
/// so additions stay compatible with existing clients.
public struct DaemonResponse: Codable, Sendable, Equatable {
  public let id: String
  public let ok: Bool
  public let text: String?
  public let engine: String?
  public let model: String?
  public let durationMs: Int?
  public let errorCode: String?
  public let message: String?
  /// Daemon version (ping only).
  public let version: String?
  /// Warmup/transcribe requests in flight, excluding this one (ping only).
  public let activeRequests: Int?
  /// Daemon process ID (ping only), so a launcher can tell whether the
  /// daemon answering is the one it started.
  public let pid: Int?
  /// Random per-process ID (ping only): a new value means a new daemon,
  /// whose model is cold until warmed.
  public let generation: String?
  /// The model this daemon has loaded, as the request named it (ping and
  /// warmup; null in a ping before any model is loaded).
  public let modelLoaded: LoadedModel?
  /// Word spans as [startMs, endMs] in the WAV (transcribe only; since
  /// 0.4.0). Omitted when the model gave no timings.
  public let wordSpansMs: [[Int]]?
  /// Daemon's state at the instant this transcribe request arrived
  /// ("warm", "contended", or "cold"; since 0.5.0). Replaces the client's
  /// pre-flight ping socket.
  public let daemonState: String?

  public struct LoadedModel: Codable, Sendable, Equatable {
    public let path: String
    public let version: String

    public init(path: String, version: String) {
      self.path = path
      self.version = version
    }
  }

  public init(
    id: String,
    ok: Bool,
    text: String? = nil,
    engine: String? = DaemonInfo.engineName,
    model: String? = nil,
    durationMs: Int? = nil,
    errorCode: String? = nil,
    message: String? = nil,
    version: String? = nil,
    activeRequests: Int? = nil,
    pid: Int? = nil,
    generation: String? = nil,
    modelLoaded: LoadedModel? = nil,
    wordSpansMs: [[Int]]? = nil,
    daemonState: String? = nil
  ) {
    self.id = id
    self.ok = ok
    self.text = text
    self.engine = engine
    self.model = model
    self.durationMs = durationMs
    self.errorCode = errorCode
    self.message = message
    self.version = version
    self.activeRequests = activeRequests
    self.pid = pid
    self.generation = generation
    self.modelLoaded = modelLoaded
    self.wordSpansMs = wordSpansMs
    self.daemonState = daemonState
  }

  /// Reads every field strictly except `word_spans_ms`: a metric only, so
  /// malformed spans read as none and the text still counts.
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(String.self, forKey: .id)
    ok = try c.decode(Bool.self, forKey: .ok)
    text = try c.decodeIfPresent(String.self, forKey: .text)
    engine = try c.decodeIfPresent(String.self, forKey: .engine)
    model = try c.decodeIfPresent(String.self, forKey: .model)
    durationMs = try c.decodeIfPresent(Int.self, forKey: .durationMs)
    errorCode = try c.decodeIfPresent(String.self, forKey: .errorCode)
    message = try c.decodeIfPresent(String.self, forKey: .message)
    version = try c.decodeIfPresent(String.self, forKey: .version)
    activeRequests = try c.decodeIfPresent(Int.self, forKey: .activeRequests)
    pid = try c.decodeIfPresent(Int.self, forKey: .pid)
    generation = try c.decodeIfPresent(String.self, forKey: .generation)
    modelLoaded = try c.decodeIfPresent(LoadedModel.self, forKey: .modelLoaded)
    wordSpansMs = (try? c.decodeIfPresent([[Int]].self, forKey: .wordSpansMs)) ?? nil
    daemonState = try c.decodeIfPresent(String.self, forKey: .daemonState)
  }

  public static func failure(id: String, code: String, message: String) -> DaemonResponse {
    DaemonResponse(id: id, ok: false, errorCode: code, message: message)
  }

  enum CodingKeys: String, CodingKey {
    case id
    case ok
    case text
    case engine
    case model
    case durationMs = "duration_ms"
    case errorCode = "error_code"
    case message
    case version
    case activeRequests = "active_requests"
    case pid
    case generation
    case modelLoaded = "model_loaded"
    case wordSpansMs = "word_spans_ms"
    case daemonState = "daemon_state"
  }
}

public enum DaemonServiceError: Error, LocalizedError, Sendable {
  case invalidRequest(String)
  case unsupportedOperation(String)
  case modelPathMissing
  case modelPathInvalid(String)
  case wavPathMissing
  case wavPathInvalid(String)
  case unsupportedModelVersion(String)

  public var errorDescription: String? {
    switch self {
    case .invalidRequest(let message):
      return message
    case .unsupportedOperation(let operation):
      return "unsupported operation: \(operation)"
    case .modelPathMissing:
      return "model path is missing"
    case .modelPathInvalid(let path):
      return "model path is invalid: \(path)"
    case .wavPathMissing:
      return "missing wav_path"
    case .wavPathInvalid(let path):
      return "wav_path is invalid: \(path)"
    case .unsupportedModelVersion(let version):
      return "unsupported model version: \(version)"
    }
  }

  public var errorCode: String {
    switch self {
    case .invalidRequest:
      return "invalid_request"
    case .unsupportedOperation:
      return "unsupported_operation"
    case .modelPathMissing:
      return "model_path_missing"
    case .modelPathInvalid:
      return "model_path_invalid"
    case .wavPathMissing:
      return "wav_path_missing"
    case .wavPathInvalid:
      return "wav_path_invalid"
    case .unsupportedModelVersion:
      return "unsupported_model_version"
    }
  }
}
