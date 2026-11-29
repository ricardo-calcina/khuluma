import Foundation

/// Takes that were stopped and are queued or being transcribed: until their
/// record reaches the pending spool (or another store takes the audio), they
/// exist only in memory. At Quit, `saveAll` writes each one to
/// `RecoveredTakes`, so a take Quit's drain can't finish is transcribed at
/// the next launch. A take that settles during the drain calls `finish`,
/// which deletes that copy, so it isn't transcribed twice; one that fails
/// calls `release`, which leaves the copy to be recovered.
///
/// This is the only owner of audio not on disk yet: a take whose audio
/// must outlive it (a failure once Quit has begun, a `keep` that couldn't
/// write) stays here, *held*, until `saveAll` writes it or `discardHeld`
/// gives it up. Thread-safe: takes end on the work queue while Quit saves
/// on main.
public final class InFlightTakes: @unchecked Sendable {
  public let store: RecoveredTakes
  /// Guards `takes` and `preserving` only; never held across disk I/O.
  private let lock = NSLock()
  /// Serializes disk writes (`saveAll` and `keep`) so concurrent saves never
  /// duplicate or clobber files. Always acquired before `lock`.
  private let saveLock = NSLock()
  private var takes: [String: Entry] = [:]
  /// Set by the first `saveAll` (Quit): from then on no take's audio is
  /// dropped without a copy on disk.
  private var preserving = false
  /// Overridable by tests to pause mid-write and exercise concurrent settlement.
  var writeAudio: @Sendable ([Float], String, Date) throws -> URL

  private struct Entry {
    let samples: [Float]
    /// The copy written at Quit, if any.
    var saved: URL?
    /// The take is over; its audio waits here for `saveAll`.
    var held = false
  }

  public init(store: RecoveredTakes) {
    self.store = store
    self.writeAudio = { samples, takeId, date in
      try store.save(samples: samples, takeId: takeId, at: date)
    }
  }

  /// Tracks a stopped take's audio and returns its id (its saved copy's
  /// name). This id IS the take's record id (`take_id`): a recovered copy
  /// of a take whose text is already durably saved (a history entry, or a
  /// spooled record with text or no-speech; `TakeRecorder.isRecorded`) is
  /// recognised and dropped without being transcribed again. A record that
  /// saved no text (a failed transcription) doesn't count, so its audio is
  /// still recovered.
  @discardableResult
  public func add(samples: [Float], takeId: String = UUID().uuidString.lowercased()) -> String {
    lock.withLock { takes[takeId] = Entry(samples: samples) }
    return takeId
  }

  /// Takes still running or held.
  public var count: Int {
    lock.withLock { takes.count }
  }

  /// Takes still queued or processing.
  public var activeCount: Int {
    lock.withLock { takes.values.count(where: { !$0.held }) }
  }

  /// Identifies active takes even before a concurrent Quit save registers its copy.
  public func activeIds() -> Set<String> {
    lock.withLock { Set(takes.compactMap { takeId, entry in entry.held ? nil : takeId }) }
  }

  /// Takes that are over but whose audio couldn't be written yet.
  public var held: Int {
    lock.withLock { takes.values.filter(\.held).count }
  }

  /// Copies written for takes still in flight: not leftovers yet, so a
  /// recovery pass must leave them alone.
  public func savedFiles() -> Set<URL> {
    lock.withLock { Set(takes.values.compactMap(\.saved)) }
  }

  /// Writes every take not saved yet; a held take, once written, is the
  /// store's. Returns how many were written now and how many couldn't be
  /// (those stay; calling again retries them). Snapshots entries under lock,
  /// writes WAVs outside the lock, then reconciles by take id under lock so
  /// settling takes are never blocked by disk I/O.
  @discardableResult
  public func saveAll(at date: Date = Date()) -> (saved: Int, failed: Int) {
    saveLock.withLock {
      let pending: [(takeId: String, samples: [Float])] = lock.withLock {
        preserving = true
        return takes.compactMap { takeId, entry in
          entry.saved == nil ? (takeId, entry.samples) : nil
        }
      }
      var written: [(takeId: String, url: URL?)] = []
      written.reserveCapacity(pending.count)
      for item in pending {
        let url = try? writeAudio(item.samples, item.takeId, date)
        written.append((item.takeId, url))
      }
      var saved = 0
      var failed = 0
      var orphans: [URL] = []
      lock.withLock {
        for (takeId, url) in written {
          guard let entry = takes[takeId] else {
            // Settled (`finish`) or discarded while we were writing: drop the orphan copy.
            if let url { orphans.append(url) }
            continue
          }
          guard entry.saved == nil else {
            if let url, url != entry.saved { orphans.append(url) }
            continue
          }
          if let url {
            if entry.held {
              takes.removeValue(forKey: takeId)
            } else {
              takes[takeId]?.saved = url
            }
            saved += 1
          } else {
            failed += 1
          }
        }
      }
      for url in orphans { store.remove(url) }
      return (saved, failed)
    }
  }

  /// The take is settled (its record is spooled, it had no speech, or
  /// another store holds its audio): stop tracking it and delete its copy,
  /// if one was saved.
  public func finish(_ takeId: String) {
    let saved = lock.withLock { takes.removeValue(forKey: takeId)?.saved }
    if let saved { store.remove(saved) }
  }

  /// The take ended without settling (it failed). A copy saved at Quit is
  /// left for the next launch to recover. Without one, the audio is held
  /// for `saveAll` once Quit has begun (or already by a failed `keep`);
  /// before that it goes, as for any failed take.
  public func release(_ takeId: String) {
    lock.withLock {
      guard let entry = takes[takeId], !entry.held else { return }
      if entry.saved == nil && preserving {
        takes[takeId]?.held = true
      } else {
        takes.removeValue(forKey: takeId)
      }
    }
  }

  /// Hands the take's audio to `RecoveredTakes` for good (to transcribe
  /// later): reuses the copy saved at Quit or writes one now, then stops
  /// tracking the take without deleting it. If it can't be written, the
  /// take is held for the next `saveAll`.
  public func keep(_ takeId: String, at date: Date = Date()) throws -> URL {
    try saveLock.withLock {
      enum Action {
        case missing
        case existing(URL)
        case write([Float])
      }
      let action: Action = lock.withLock {
        guard let entry = takes[takeId] else { return .missing }
        if let saved = entry.saved {
          takes.removeValue(forKey: takeId)
          return .existing(saved)
        }
        return .write(entry.samples)
      }
      switch action {
      case .missing:
        throw CocoaError(.fileNoSuchFile)
      case .existing(let url):
        return url
      case .write(let samples):
        do {
          let url = try writeAudio(samples, takeId, date)
          let kept = lock.withLock { takes.removeValue(forKey: takeId) != nil }
          if kept { return url }
          store.remove(url)
          throw CocoaError(.fileNoSuchFile)
        } catch {
          lock.withLock { takes[takeId]?.held = true }
          throw error
        }
      }
    }
  }

  /// Gives up held takes (the user chose to discard them). Returns how many.
  @discardableResult
  public func discardHeld() -> Int {
    lock.withLock {
      let held = takes.filter { $0.value.held }.map(\.key)
      held.forEach { takes.removeValue(forKey: $0) }
      return held.count
    }
  }
}
