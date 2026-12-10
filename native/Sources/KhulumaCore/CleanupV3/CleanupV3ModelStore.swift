// Ported from anomalyco/hex (MIT License),
// ios/HEXMobile/CleanupV3/CleanupV3ModelStore.swift, dev @ 25604a4dbf566393253c96e5c40076bfb2849bc5.
// Copyright (c) 2026 Christopher Langton.
// Permission is hereby granted, free of charge, to any person obtaining a copy of this software
// and associated documentation files (the "Software"), to deal in the Software without
// restriction, including without limitation the rights to use, copy, modify, merge, publish,
// distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the
// Software is furnished to do so, subject to the following conditions: the above copyright
// notice and this permission notice shall be included in all copies or substantial portions of
// the Software. THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A
// PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE
// LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
// OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS
// IN THE SOFTWARE.

import CoreML
import CryptoKit
import Foundation

/// Pinned schema-3 model artifact, atomic folder installer, and content-hashed `.mlmodelc` cache
/// (`src/dictation/cleanup/model.rs`, `src/dictation/cleanup/v2/mod.rs`, `v2/runtime.rs`).
///
/// The install folder is always a parameter: the app passes
/// `~/Library/Application Support/Khuluma/models/cleanup-v3/`, and tests pass a scratch folder.
/// Nothing here reaches the network unless the caller's `fetchArchive` does, and nothing is
/// installed unless the pinned size and digest match.
public enum CleanupV3ModelStore {
  public struct Artifact: Equatable, Sendable {
    public let tag: String
    public let asset: String
    public let bytes: Int64
    public let sha256: String
    /// Top-level folder inside the zip, and the folder the app installs as.
    public let root: String
    public let name: String

    public init(tag: String, asset: String, bytes: Int64, sha256: String, root: String, name: String) {
      self.tag = tag
      self.asset = asset
      self.bytes = bytes
      self.sha256 = sha256
      self.root = root
      self.name = name
    }

    public var downloadURL: URL {
      URL(string: "https://github.com/anomalyco/hex/releases/download/\(tag)/\(asset)")!
    }

    /// The resumable download beside the install folder.
    public func partialURL(destination: URL) -> URL {
      destination.deletingLastPathComponent().appendingPathComponent("\(asset).partial", isDirectory: false)
    }
  }

  /// `HexCleanupTagger-3-macos.zip`: schema 3, Pure, Apache-2.0 weights.
  public static let pinned = Artifact(
    tag: "model-cleanup-tagger-3",
    asset: "HexCleanupTagger-3-macos.zip",
    bytes: 30_444_561,
    sha256: "7fe0c6d2d0330ad0ed7ceaf82c518cef4c04b12b28dfd12490a7dca9cdc1f603",
    root: "cleanup-v3",
    name: "HexCleanupTagger-3-macos"
  )

  static let archiveLimits = CleanupV3Archive.Limits(entries: 64, bytes: 64 << 20)
  public static let packageName = "CleanupTaggerV3.mlpackage"
  public static let precompiledName = "CleanupTaggerV3.mlmodelc"
  public static let tokenizerName = "tokenizer.json"
  public static let runtimeName = "runtime.json"
  public static let pinName = ".pin"

  public enum StoreError: Error, Equatable, LocalizedError {
    case notInstalled
    case badStatus(Int)
    case sizeMismatch(got: Int64, expected: Int64)
    case checksumMismatch
    case invalidBundle
    case compileFailed(String)

    public var errorDescription: String? {
      switch self {
      case .notInstalled:
        "the cleanup model is not installed"
      case .badStatus(let status):
        "cleanup model download failed with HTTP \(status)"
      case .sizeMismatch(let got, let expected):
        "downloaded \(got) bytes for the cleanup model, expected \(expected)"
      case .checksumMismatch:
        "checksum mismatch for the cleanup model"
      case .invalidBundle:
        "the cleanup model bundle is invalid"
      case .compileFailed(let message):
        "could not compile the cleanup model: \(message)"
      }
    }
  }

  static func pinMatches(in folder: URL, artifact: Artifact = pinned) -> Bool {
    guard let pin = try? String(contentsOf: folder.appendingPathComponent(pinName), encoding: .utf8) else {
      return false
    }
    return pin == artifact.sha256
  }

  /// Validates an installed schema-3 folder (`v2/mod.rs::is_installed`).
  public static func isInstalled(
    in folder: URL,
    requirePin: Bool = true,
    artifact: Artifact = pinned
  ) -> Bool {
    let fm = FileManager.default
    guard isRegularFile(folder.appendingPathComponent(tokenizerName), fileManager: fm) else {
      return false
    }
    if requirePin && !pinMatches(in: folder, artifact: artifact) {
      return false
    }
    guard let runtimeData = try? Data(contentsOf: folder.appendingPathComponent(runtimeName)),
          (try? CleanupV3Config.parse(runtimeData)) != nil else {
      return false
    }
    return isDirectory(folder.appendingPathComponent(packageName), fileManager: fm)
      || isDirectory(folder.appendingPathComponent(precompiledName), fileManager: fm)
  }

  /// Recursive content hash across all filenames and file digests inside `CleanupTaggerV3.mlpackage`
  /// (`v2/runtime.rs::compiled_name`), so a weight-only update invalidates a stale `.mlmodelc`.
  static func compiledModelName(in folder: URL, package: String = packageName) throws -> String {
    let packageURL = folder.appendingPathComponent(package, isDirectory: true)
    var hasher = SHA256()
    try hashDirectoryContents(at: packageURL, into: &hasher)
    let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
    let stem = package.hasSuffix(".mlpackage")
      ? String(package.dropLast(".mlpackage".count))
      : package
    return "\(stem).\(digest.prefix(16)).mlmodelc"
  }

  private static func hashDirectoryContents(at directory: URL, into hasher: inout SHA256) throws {
    let fm = FileManager.default
    let urls = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])
      .sorted { $0.lastPathComponent < $1.lastPathComponent }
    for entry in urls {
      hasher.update(data: Data(entry.lastPathComponent.utf8))
      if isDirectory(entry, fileManager: fm) {
        try hashDirectoryContents(at: entry, into: &hasher)
      } else {
        let fileDigest = try sha256(of: entry)
        hasher.update(data: Data(fileDigest.utf8))
      }
    }
  }

  /// Compiles the `.mlpackage` once into a digest-named `.mlmodelc` and reuses it on later loads.
  public static func resolveCompiledModelURL(
    in folder: URL,
    compile: ((URL, URL) throws -> Void)? = nil
  ) throws -> URL {
    let fm = FileManager.default
    let compile = compile ?? compilePackage
    guard isRegularFile(folder.appendingPathComponent(tokenizerName), fileManager: fm),
          isRegularFile(folder.appendingPathComponent(runtimeName), fileManager: fm) else {
      throw StoreError.notInstalled
    }
    let precompiled = folder.appendingPathComponent(precompiledName, isDirectory: true)
    if isDirectory(precompiled, fileManager: fm) {
      return precompiled
    }
    let package = folder.appendingPathComponent(packageName, isDirectory: true)
    guard isDirectory(package, fileManager: fm) else {
      throw StoreError.notInstalled
    }

    let name: String
    do {
      name = try compiledModelName(in: folder, package: packageName)
    } catch {
      throw StoreError.compileFailed(error.localizedDescription)
    }
    let target = folder.appendingPathComponent(name, isDirectory: true)
    if isDirectory(target, fileManager: fm) {
      return target
    }

    let staging = folder.appendingPathComponent(".CleanupTaggerV3.compiling", isDirectory: true)
    try? fm.removeItem(at: staging)
    do {
      try compile(package, staging)
      if isDirectory(target, fileManager: fm) {
        try? fm.removeItem(at: staging)
      } else {
        try fm.moveItem(at: staging, to: target)
      }
    } catch {
      try? fm.removeItem(at: staging)
      throw StoreError.compileFailed(error.localizedDescription)
    }

    if let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
      for entry in entries {
        let other = entry.lastPathComponent
        if other != name && other.hasPrefix("CleanupTaggerV3.") && other.hasSuffix(".mlmodelc") {
          try? fm.removeItem(at: entry)
        }
      }
    }
    return target
  }

  /// Atomic folder installation with `.partial` resumption, SHA-256 + byte verification before
  /// extraction, safe zip unpacking, and a `.pin` receipt
  /// (`src/dictation/cleanup/model.rs::install_folder`).
  ///
  /// A failed or mismatched download leaves no install behind: the destination is only moved into
  /// place after the archive verified and the unpacked folder passed `isReady`.
  @discardableResult
  public static func install(
    artifact: Artifact = pinned,
    destination: URL,
    isReady: ((URL) -> Bool)? = nil,
    fetchArchive: (URL) async throws -> Void
  ) async throws -> URL {
    let fm = FileManager.default
    let parent = destination.deletingLastPathComponent()
    let ready = isReady ?? { isInstalled(in: $0, requirePin: true, artifact: artifact) }
    try prepareDirectory(parent)
    if pinMatches(in: destination, artifact: artifact) && ready(destination) {
      return destination
    }

    let partial = artifact.partialURL(destination: destination)
    if let existingSize = fileSize(of: partial), existingSize > artifact.bytes {
      try? fm.removeItem(at: partial)
    }

    try await fetchArchive(partial)

    do {
      try verifyArchive(at: partial, artifact: artifact)
    } catch {
      try? fm.removeItem(at: partial)
      throw error
    }

    let staging = parent.appendingPathComponent(".\(artifact.name).unpacking", isDirectory: true)
    try? fm.removeItem(at: staging)
    try fm.createDirectory(at: staging, withIntermediateDirectories: true)

    do {
      try CleanupV3Archive.unpack(
        archive: partial,
        destination: staging,
        root: artifact.root,
        limits: archiveLimits
      )
      let extracted = staging.appendingPathComponent(artifact.root, isDirectory: true)
      try Data(artifact.sha256.utf8).write(to: extracted.appendingPathComponent(pinName), options: .atomic)
      guard ready(extracted) else {
        throw StoreError.invalidBundle
      }
      if fm.fileExists(atPath: destination.path) {
        // An upgrade keeps the old install if the swap fails.
        _ = try fm.replaceItemAt(destination, withItemAt: extracted)
      } else {
        try fm.moveItem(at: extracted, to: destination)
      }
      try? fm.removeItem(at: staging)
      try? fm.removeItem(at: partial)
      return destination
    } catch {
      try? fm.removeItem(at: staging)
      try? fm.removeItem(at: partial)
      throw error
    }
  }

  /// Resumable pinned download (`bytes=<offset>-`); `URLSession` streams straight to `.partial`.
  public static func fetchArchive(
    artifact: Artifact = pinned,
    to partial: URL,
    session: URLSession = .shared
  ) async throws {
    let offset = fileSize(of: partial) ?? 0
    guard offset < artifact.bytes else { return }
    var request = URLRequest(url: artifact.downloadURL)
    if offset > 0 {
      request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range")
    }
    let writer = try CleanupArchiveWriter(url: partial, offset: offset)
    try await writer.run(request, session: session)
  }

  /// Byte size and SHA-256, both checked before anything is extracted.
  public static func verifyArchive(at archive: URL, artifact: Artifact = pinned) throws {
    let got = fileSize(of: archive) ?? 0
    guard got == artifact.bytes else {
      throw StoreError.sizeMismatch(got: got, expected: artifact.bytes)
    }
    guard try sha256(of: archive) == artifact.sha256 else {
      throw StoreError.checksumMismatch
    }
  }

  public static func sha256(of url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while try autoreleasepool(invoking: {
      guard let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty else { return false }
      hasher.update(data: chunk)
      return true
    }) {}
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  public static func fileSize(of url: URL) -> Int64? {
    (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
  }

  static func prepareDirectory(_ directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var folder = directory
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? folder.setResourceValues(values)
  }

  static func compilePackage(from source: URL, to destination: URL) throws {
    let box = CleanupCompileResultBox()
    let done = DispatchSemaphore(value: 0)
    Task.detached(priority: .utility) {
      do {
        let temporary = try await MLModel.compileModel(at: source)
        box.set(.success(temporary))
      } catch {
        box.set(.failure(error))
      }
      done.signal()
    }
    done.wait()
    let temporary = try box.get()
    do {
      try FileManager.default.moveItem(at: temporary, to: destination)
    } catch {
      try? FileManager.default.removeItem(at: temporary)
      throw error
    }
  }

  private static func isDirectory(_ url: URL, fileManager: FileManager) -> Bool {
    var isDir: ObjCBool = false
    return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
  }

  private static func isRegularFile(_ url: URL, fileManager: FileManager) -> Bool {
    var isDir: ObjCBool = false
    return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
  }
}

private final class CleanupCompileResultBox: @unchecked Sendable {
  private let lock = NSLock()
  private var result: Result<URL, Error> = .failure(
    CleanupV3ModelStore.StoreError.compileFailed("the cleanup model did not compile")
  )

  func set(_ value: Result<URL, Error>) {
    lock.withLock { result = value }
  }

  func get() throws -> URL {
    try lock.withLock { try result.get() }
  }
}

/// Streams one resumable download into the `.partial` file.
private final class CleanupArchiveWriter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let lock = NSLock()
  private let url: URL
  private let offset: Int64
  private var handle: FileHandle?
  private var failure: Error?
  private var continuation: CheckedContinuation<Void, Error>?

  init(url: URL, offset: Int64) throws {
    self.url = url
    self.offset = offset
    if !FileManager.default.fileExists(atPath: url.path) {
      FileManager.default.createFile(atPath: url.path, contents: nil)
    }
  }

  func run(_ request: URLRequest, session: URLSession) async throws {
    let task = session.dataTask(with: request)
    task.delegate = self
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
        lock.withLock { self.continuation = continuation }
        task.resume()
      }
    } onCancel: {
      task.cancel()
    }
  }

  func urlSession(
    _ session: URLSession,
    dataTask: URLSessionDataTask,
    didReceive response: URLResponse,
    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
  ) {
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    let opened: Bool = lock.withLock {
      guard status == 200 || status == 206, let handle = try? FileHandle(forWritingTo: url) else {
        failure = CleanupV3ModelStore.StoreError.badStatus(status)
        return false
      }
      let start = status == 206 ? offset : 0
      try? handle.truncate(atOffset: UInt64(start))
      _ = try? handle.seekToEnd()
      self.handle = handle
      return true
    }
    completionHandler(opened ? .allow : .cancel)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    lock.withLock {
      guard let handle else { return }
      do {
        try handle.write(contentsOf: data)
      } catch {
        failure = error
        dataTask.cancel()
      }
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let (continuation, result): (CheckedContinuation<Void, Error>?, Error?) = lock.withLock {
      try? handle?.close()
      handle = nil
      let continuation = self.continuation
      self.continuation = nil
      return (continuation, failure ?? error)
    }
    if let result {
      continuation?.resume(throwing: result)
    } else {
      continuation?.resume()
    }
  }
}
