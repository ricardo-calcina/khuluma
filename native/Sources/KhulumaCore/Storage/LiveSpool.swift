import Darwin
import Foundation

/// The recording on disk while it is being made ("transcribe while
/// recording"): raw little-endian PCM16 appended as capture arrives, so an
/// interrupted take can be recovered at the next launch. `<takeId>.pcm` in
/// the support folder's `live/`, 0700/0600 like the rest.
public struct LiveSpool: Sendable {
  public let directory: URL

  public static var standard: LiveSpool {
    LiveSpool(directory: AppRuntimePaths.support.appendingPathComponent("live", isDirectory: true))
  }

  public init(directory: URL) {
    self.directory = directory
  }

  public func open(takeId: String) throws -> Writer {
    try DataFiles.ensureDirectory(directory)
    let url = directory.appendingPathComponent("\(takeId).pcm")
    let path = url.path
    // A second launch can see this name before the first append. Acquire
    // the lock as part of open, before either side can truncate or recover.
    let fd = DataFiles.openRetrying(path, O_WRONLY | O_CREAT | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK,
                                    DataFiles.fileMode)
    guard fd >= 0 else {
      let code = errno
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: path])
    }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1,
          info.st_size == 0 else {
      close(fd)
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(EEXIST), userInfo: [NSFilePathErrorKey: path])
    }
    guard fchmod(fd, DataFiles.fileMode) == 0 else {
      let code = errno
      close(fd)
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: path])
    }
    return Writer(url: url, fileDescriptor: fd)
  }

  /// Names present before recording is enabled. Does not read audio.
  public func snapshotNames() -> [String] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    return names.filter { $0.hasSuffix(".pcm") }
  }

  /// Adopt only closed spool files. A failure leaves the source for the
  /// next launch. An empty file is just deleted.
  @discardableResult
  public func recoverAll(into recovered: RecoveredTakes, only names: [String]) -> Int {
    var count = 0
    for name in names where name.hasSuffix(".pcm") && !name.contains("/") {
      let url = directory.appendingPathComponent(name)
      let fd = DataFiles.openRetrying(url.path, O_RDONLY | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK)
      guard fd >= 0 else { continue }
      defer { close(fd) }
      var info = stat()
      guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1,
            info.st_size <= Int64(UInt32.max) - 36 else { continue }
      // Read the locked descriptor itself. A short read must never replace
      // the full recording with a partial WAV.
      let reader = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
      let data: Data
      do { data = try reader.readToEnd() ?? Data() } catch { continue }
      guard data.count == info.st_size else { continue }
      let usable = data.count & ~1
      if usable == 0 {
        try? FileManager.default.removeItem(at: url)
        continue
      }
      // The spool is raw LE PCM16; adopt wraps it in a WAV as recovered/.
      let pcm = data.withUnsafeBytes { bytes in
        Array(UnsafeRawBufferPointer(rebasing: bytes[..<usable]).bindMemory(to: Int16.self))
      }
      guard (try? recovered.adopt(wav: WAVEncoder.encode(pcm: pcm), takeId: String(name.dropLast(4)))) != nil
      else { continue }
      try? FileManager.default.removeItem(at: url)
      count += 1
    }
    return count
  }

  /// One open spool file. A write failure disables appends but retains
  /// ownership until settlement so another launch cannot adopt a partial take.
  public final class Writer: @unchecked Sendable {
    public let url: URL
    private let lock = NSLock()
    private var handle: FileHandle?
    private var failed = false

    init(url: URL, fileDescriptor: Int32) {
      self.url = url
      handle = FileHandle(fileDescriptor: fileDescriptor, closeOnDealloc: true)
    }

    @discardableResult
    public func append(_ samples: [Float]) -> Bool {
      lock.withLock {
        guard !failed, let handle else { return false }
        guard !samples.isEmpty else { return true }
        let pcm = WAVEncoder.pcm16(samples)
        let data = pcm.withUnsafeBytes { Data($0) }
        do {
          try handle.write(contentsOf: data)
          return true
        } catch {
          failed = true
          return false
        }
      }
    }

    public func close() {
      lock.withLock {
        try? handle?.close()
        handle = nil
      }
    }

    public func remove() {
      lock.withLock {
        guard handle != nil else { return }
        // Unlink while still holding the exclusive lock.
        try? FileManager.default.removeItem(at: url)
        try? handle?.close()
        handle = nil
      }
    }
  }
}
