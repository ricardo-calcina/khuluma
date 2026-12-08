import Darwin
import Foundation

/// "Transcribe again" for a saved history entry: the new raw/processed pair
/// replaces the old one, which moves to `versions` (newest first, at most
/// `maxVersions`, each `{raw, processed, replaced_at}`). Every other key is
/// kept, and the file's modification time is restored so retention still
/// counts from the original take. Readers that don't know `versions` ignore
/// it (they read the JSON as a dictionary).
public enum HistoryRevision {
  public static let maxVersions = 5

  /// `object` with `raw`/`processed` replaced and the previous pair pushed
  /// onto `versions`. The previous `model` travels with the archived pair; the
  /// new one replaces it when given. A nil or blank `model` keeps the entry's
  /// model when it is a usable string and removes the key when it is not
  /// (`null`, blank or a non-string), so a rewrite never leaves `"model": null`.
  public static func revised(_ object: [String: Any], raw: String, processed: String,
                             model: String? = nil, replacedAt: String) -> [String: Any] {
    var out = object
    var previous: [String: Any] = [
      "raw": object["raw"] as? String ?? "",
      "processed": object["processed"] as? String ?? "",
      "replaced_at": replacedAt,
    ]
    if let prevModel = (object["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
       !prevModel.isEmpty {
      previous["model"] = prevModel
    }
    let older = (object["versions"] as? [[String: Any]]) ?? []
    out["versions"] = Array(([previous] + older).prefix(maxVersions))
    out["raw"] = raw
    out["processed"] = processed
    if let newModel = model?.trimmingCharacters(in: .whitespacesAndNewlines), !newModel.isEmpty {
      out["model"] = newModel
    } else if let existing = out["model"] {
      // No new model: keep a usable one, trimmed, and drop anything else so a
      // rewrite never carries `"model": null` (or a blank/non-string) forward.
      if let kept = (existing as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !kept.isEmpty {
        out["model"] = kept
      } else {
        out.removeValue(forKey: "model")
      }
    }
    return out
  }

  /// Rewrites the entry at `url` atomically, under the data lock (the
  /// history folder's parent's `.data.lock`, as TakeRecorder uses). Throws,
  /// leaving the file untouched, when it is missing or not a JSON object.
  public static func replace(at url: URL, raw: String, processed: String, model: String? = nil,
                             now: Date = Date(), lockTimeout: TimeInterval = 5) throws {
    let lock = url.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".data.lock")
    try DataFiles.withLock(lock, timeout: lockTimeout) {
      let data = try Data(contentsOf: url)
      guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw DataFiles.Failure("history entry is not a JSON object: \(url.lastPathComponent)")
      }
      let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
      let revised = revised(object, raw: raw, processed: processed, model: model, replacedAt: UsageLedger.isoStamp(now))
      var out = try JSONSerialization.data(withJSONObject: revised,
                                           options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
      out.append(0x0A)
      // Staged under a dot-name (every history reader skips those), given the
      // original mtime and synced before the rename, so a crash leaves the
      // old entry or the new one with its age intact, never a second row.
      let directory = url.deletingLastPathComponent()
      let temp = try DataFiles.writeTemp(out, in: directory, prefix: "." + url.lastPathComponent + ".rev-")
      if let modified {
        do {
          try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: temp)
          try DataFiles.syncPath(temp)
        } catch {
          unlink(temp)
          throw error
        }
      }
      // The new entry is already in place once renamed: a failed directory
      // sync must not report the rewrite as failed (a retry would version it
      // twice).
      try DataFiles.publish(temp, to: url, exclusive: false, syncDirectory: { try? DataFiles.syncDirectory($0) })
    }
  }
}

/// Retention values in settings.json `history`: `retention_days` 0 (or
/// less) keeps history forever; `audio_retention_days` 0 (or less) keeps no
/// audio. Audio can't outlast history.
public enum HistoryRetention {
  public static func keepsForever(_ retentionDays: Int) -> Bool { retentionDays <= 0 }
  public static func keepsAudio(_ audioRetentionDays: Int) -> Bool { audioRetentionDays > 0 }
  /// The audio days to save given the history days.
  public static func clampedAudio(_ audioDays: Int, history: Int) -> Int {
    keepsForever(history) ? max(audioDays, 0) : min(max(audioDays, 0), history)
  }
}
