import Darwin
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
    let fd = DataFiles.openRetrying(path, O_WRONLY | O_CREAT | O_NOFOLLOW, DataFiles.fileMode)
    guard fd >= 0 else {
      let code = errno
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: path])
    }
    guard fchmod(fd, DataFiles.fileMode) == 0, ftruncate(fd, 0) == 0 else {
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

  /// Turn the listed launch spool files into recovered takes and delete
  /// it. Returns how many were recovered; a failure leaves the file for the
  /// next launch, an empty file is just deleted.
  @discardableResult
  public func recoverAll(into recovered: RecoveredTakes, only names: [String]) -> Int {
    var count = 0
    for name in names where name.hasSuffix(".pcm") {
      let url = directory.appendingPathComponent(name)
      guard let data = try? Data(contentsOf: url) else { continue }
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

  /// One open spool file. A write failure closes it and is reported by
  /// `append`; any complete samples on disk are still recoverable.
  public final class Writer: @unchecked Sendable {
    public let url: URL
    private let lock = NSLock()
    private var handle: FileHandle?

    init(url: URL, fileDescriptor: Int32) {
      self.url = url
      handle = FileHandle(fileDescriptor: fileDescriptor, closeOnDealloc: true)
    }

    @discardableResult
    public func append(_ samples: [Float]) -> Bool {
      lock.withLock {
        guard let handle else { return false }
        guard !samples.isEmpty else { return true }
        let pcm = WAVEncoder.pcm16(samples)
        let data = pcm.withUnsafeBytes { Data($0) }
        do {
          try handle.write(contentsOf: data)
          return true
        } catch {
          try? handle.close()
          self.handle = nil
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
        try? handle?.close()
        handle = nil
      }
      try? FileManager.default.removeItem(at: url)
    }
  }
}
