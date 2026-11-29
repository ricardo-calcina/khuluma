import Darwin
import Foundation

/// File primitives for the app's own data (history, usage, settings,
/// vocabulary, the pending spool, recovered takes): the one data lock and
/// durable writes (temp file, fsync, rename or link, directory fsync).
///
/// Every descriptor is opened `O_CLOEXEC` (a spawned daemon or helper never
/// inherits one), `open`/`write`/`fsync` retry on `EINTR`, files are created
/// with an explicit mode (0600 unless asked otherwise), and a failed write
/// never leaves its temp file behind.
public enum DataFiles {
  public struct Failure: Error, LocalizedError, Equatable, Sendable {
    public let message: String
    /// The `errno` behind a POSIX failure; nil for a logical one.
    public let code: Int32?
    public init(_ message: String, code: Int32? = nil) {
      self.message = message
      self.code = code
    }
    public var errorDescription: String? { message }
  }

  static func posix(_ what: String, _ path: String, _ code: Int32) -> Failure {
    Failure("\(what) \(path): \(String(cString: strerror(code)))", code: code)
  }

  /// Mode of every data file this type creates.
  public static let fileMode: mode_t = 0o600

  // MARK: - Lock and folders

  /// Runs `body` holding an exclusive `flock` on `lockURL` (created if
  /// missing, never unlinked), retrying without blocking for up to `timeout`.
  /// Serializes writers across processes (a second copy of the app).
  public static func withLock<T>(_ lockURL: URL, timeout: TimeInterval, _ body: () throws -> T) throws -> T {
    try ensureDirectory(lockURL.deletingLastPathComponent())
    let path = lockURL.path
    let fd = openRetrying(path, O_RDWR | O_CREAT, fileMode)
    guard fd >= 0 else {
      let code = errno
      throw posix("cannot open lock", path, code)
    }
    defer { close(fd) }
    // Monotonic: a wall-clock change must not stretch or skip the wait.
    let deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + UInt64(max(timeout, 0) * 1_000_000_000)
    while flock(fd, LOCK_EX | LOCK_NB) != 0 {
      let code = errno
      guard code == EWOULDBLOCK || code == EINTR else { throw posix("cannot lock", path, code) }
      guard clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < deadline else { throw Failure("data is locked by another process: \(path)") }
      usleep(20_000)
    }
    defer { flock(fd, LOCK_UN) }
    return try body()
  }

  public static func ensureDirectory(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
  }

  // MARK: - Descriptors

  /// `open(2)` with `O_CLOEXEC` added, retried on `EINTR`. -1 (errno set) on failure.
  static func openRetrying(_ path: String, _ flags: Int32, _ mode: mode_t = 0) -> Int32 {
    var fd: Int32
    repeat { fd = open(path, flags | O_CLOEXEC, mode) } while fd < 0 && errno == EINTR
    return fd
  }

  /// Writes all of `data` to `fd`, retrying short writes and `EINTR`.
  /// Returns the errno on failure, nil on success.
  static func writeAll(_ data: Data, to fd: Int32) -> Int32? {
    data.withUnsafeBytes { raw -> Int32? in
      var offset = 0
      while offset < raw.count {
        let n = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
        if n < 0 {
          let code = errno
          if code == EINTR { continue }
          return code
        }
        offset += n
      }
      return nil
    }
  }

  /// `fsync(2)` retried on `EINTR`. Returns the errno on failure, nil on success.
  static func fsyncRetrying(_ fd: Int32) -> Int32? {
    while fsync(fd) != 0 {
      let code = errno
      if code != EINTR { return code }
    }
    return nil
  }

  /// fsyncs an existing file or folder (to make it, or an entry in it, durable).
  static func syncPath(_ path: String, what: String = "file") throws {
    let fd = openRetrying(path, O_RDONLY)
    guard fd >= 0 else {
      let code = errno
      throw posix("cannot open \(what)", path, code)
    }
    defer { close(fd) }
    if let code = fsyncRetrying(fd) { throw posix("cannot sync \(what)", path, code) }
  }

  /// Sets `mode`, writes `data`, fsyncs and closes `fd`, a file just created
  /// at `path`; on any failure removes `path` and throws.
  private static func fill(_ fd: Int32, at path: String, with data: Data, mode: mode_t) throws {
    // fchmod: the umask must not narrow or the template widen the mode.
    guard fchmod(fd, mode) == 0 else {
      let code = errno
      close(fd)
      unlink(path)
      throw posix("cannot write", path, code)
    }
    let code = writeAll(data, to: fd) ?? fsyncRetrying(fd)
    close(fd)
    if let code {
      unlink(path)
      throw posix("cannot write", path, code)
    }
  }

  // MARK: - Durable writes

  /// Makes a rename or link in `url` durable. A failure is an error: the
  /// write is not done until the directory entry is on disk.
  public typealias SyncDirectory = @Sendable (URL) throws -> Void

  public static let syncDirectory: SyncDirectory = { url in
    try syncPath(url.path, what: "directory")
  }

  /// Best effort, for callers that cannot act on a failure.
  static func fsyncDirectory(_ url: URL) {
    try? syncDirectory(url)
  }

  /// Writes `data` to a new uniquely named temp file
  /// (`<prefix>XXXXXX<suffix>`) in `directory`, fsynced, and returns its path.
  static func writeTemp(_ data: Data, in directory: URL, prefix: String, suffix: String = "",
                        mode: mode_t = fileMode) throws -> String {
    var template = Array(directory.appendingPathComponent(prefix + "XXXXXX" + suffix).path.utf8CString)
    let fd = mkostemps(&template, Int32(suffix.utf8.count), O_CLOEXEC)
    guard fd >= 0 else {
      let code = errno
      throw posix("cannot create temp file in", directory.path, code)
    }
    let path = String(cString: template)
    try fill(fd, at: path, with: data, mode: mode)
    return path
  }

  /// Creates `url` holding `data`, fsynced; it must not exist yet and is never
  /// followed if it is a symbolic link. The caller syncs the folder.
  static func createNew(_ data: Data, at url: URL, mode: mode_t = fileMode) throws {
    let path = url.path
    let fd = openRetrying(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
    guard fd >= 0 else {
      let code = errno
      throw posix("cannot create", path, code)
    }
    try fill(fd, at: path, with: data, mode: mode)
  }

  /// Renames `from` to `to`, refusing to replace an existing file
  /// (`renamex_np(RENAME_EXCL)`: a Failure with code `EEXIST` instead).
  static func moveExclusive(_ from: String, to: String) throws {
    guard renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 else {
      let code = errno
      throw posix("cannot move to", to, code)
    }
  }

  /// Renames a fsynced temp file into place (never over an existing file when
  /// `exclusive`), then syncs the folder. The temp file is removed if the
  /// rename fails; once it succeeded only the folder sync can fail.
  static func publish(_ temp: String, to url: URL, exclusive: Bool,
                      syncDirectory: SyncDirectory = DataFiles.syncDirectory) throws {
    let path = url.path
    do {
      if exclusive {
        try moveExclusive(temp, to: path)
      } else if rename(temp, path) != 0 {
        let code = errno
        throw posix("cannot replace", path, code)
      }
    } catch {
      unlink(temp)
      throw error
    }
    try syncDirectory(url.deletingLastPathComponent())
  }

  /// Replaces `url` atomically: readers see the old or the new document.
  static func replace(_ url: URL, with data: Data, syncDirectory: SyncDirectory = DataFiles.syncDirectory) throws {
    let temp = try writeTemp(data, in: url.deletingLastPathComponent(), prefix: url.lastPathComponent + ".tmp-")
    try publish(temp, to: url, exclusive: false, syncDirectory: syncDirectory)
  }

  /// Crash-safe write of `url`: a hidden temp file beside it
  /// (`.<name>.XXXXXX.tmp`, which no listing of its folder picks up), fsync,
  /// rename into place (with `exclusive`, never over an existing file: a
  /// Failure with code `EEXIST`), fsync the folder. Done only after the folder
  /// sync, so a caller may then delete its own copy.
  static func write(_ data: Data, to url: URL, exclusive: Bool = false,
                    syncDirectory: SyncDirectory = DataFiles.syncDirectory) throws {
    let temp = try writeTemp(data, in: url.deletingLastPathComponent(),
                             prefix: ".\(url.lastPathComponent).", suffix: ".tmp")
    try publish(temp, to: url, exclusive: exclusive, syncDirectory: syncDirectory)
  }

  /// fsyncs an existing file and its folder (before a caller deletes its own
  /// copy because this one already matches).
  static func syncExisting(_ url: URL) throws {
    try syncPath(url.path)
    try syncDirectory(url.deletingLastPathComponent())
  }
}
