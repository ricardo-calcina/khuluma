import AppKit
import KhulumaCore

/// What the stats window shows, refreshed from `usage --json` only while the
/// window is open: on open/key, on ledger changes, at midnight, on a time
/// zone change, on wake and from the Refresh button. Never polls.
/// Activity's chart. Stored by raw value, so more views can be added.
enum ActivityView: String, CaseIterable {
  case heatmap, bars, weeks, pace, hours, models

  var title: String {
    switch self {
    case .heatmap: "Heatmap"
    case .bars: "Days"
    case .weeks: "Weeks"
    case .pace: "WPM"
    case .hours: "Hours"
    case .models: "Models"
    }
  }
}

@MainActor
final class StatsModel: ObservableObject {
  /// The typing pace assumed for the time-saved estimate, read when a load
  /// starts (nil: the default, 40 words per minute).
  struct Source {
    let typingWPM: Int?
  }

  static let ranges = [30, 60, 90]
  private static let rangeKey = "KhulumaStatsRangeDays"
  private static let viewKey = "KhulumaStatsActivityView"
  private static let milestoneKey = "KhulumaStatsMilestoneSeen"

  @Published private(set) var stats: UsageStats?
  @Published private(set) var updatedAt: Date?
  /// The last refresh failed; the last good stats stay up.
  @Published private(set) var refreshFailed = false
  /// The milestone passed since the window last showed stats, celebrated
  /// once while it stays open.
  @Published private(set) var celebrating: Int?
  @Published var rangeDays: Int {
    didSet { if !fixture { AppRuntimePaths.defaults.set(rangeDays, forKey: Self.rangeKey) } }
  }

  /// Which chart Activity shows. One at a time; heatmap unless changed.
  @Published var activityView: ActivityView {
    didSet { if !fixture { AppRuntimePaths.defaults.set(activityView.rawValue, forKey: Self.viewKey) } }
  }

  private let source: @Sendable () -> Source
  let fixture: Bool
  /// Snapshots only: the Hours chart starts with Show apps on.
  let previewApps: Bool
  private let queue = DispatchQueue(label: "khuluma.stats", qos: .utility)
  private var refresh = StatsRefresh()
  private var open = false
  private var windowOpen = false
  private var menuOpen = false
  private var watcher: DispatchSourceFileSystemObject?
  private var watchGeneration = 0
  private var watchedPath: String?
  private var ledgerSignature: FileSignature?
  private var debounce: Timer?
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []

  init(source: @escaping @Sendable () -> Source) {
    self.source = source
    fixture = false
    previewApps = false
    let stored = AppRuntimePaths.defaults.integer(forKey: Self.rangeKey)
    rangeDays = Self.ranges.contains(stored) ? stored : 30
    activityView = AppRuntimePaths.defaults.string(forKey: Self.viewKey).flatMap(ActivityView.init) ?? .heatmap
  }

  /// Fixed content, for snapshots.
  init(stats: UsageStats?, updatedAt: Date?, rangeDays: Int = 30, activityView: ActivityView = .heatmap,
       celebrating: Int? = nil, refreshFailed: Bool = false, previewApps: Bool = false) {
    source = { Source(typingWPM: nil) }
    fixture = true
    self.previewApps = previewApps
    self.stats = stats
    self.updatedAt = updatedAt
    self.rangeDays = rangeDays
    self.activityView = activityView
    self.celebrating = celebrating
    self.refreshFailed = refreshFailed
  }

  // MARK: - Window lifecycle

  func windowOpened() {
    windowOpen = true
    beginObserving()
  }

  func menuOpened() {
    menuOpen = true
    beginObserving()
  }

  func menuClosed() {
    menuOpen = false
    if !windowOpen { endObserving() }
  }

  private func beginObserving() {
    guard !fixture else { return }
    guard !open else { return reload() }
    open = true
    let centers = [NotificationCenter.default, NSWorkspace.shared.notificationCenter]
    for (center, name) in [(centers[0], Notification.Name.NSCalendarDayChanged),
                           (centers[0], Notification.Name.NSSystemTimeZoneDidChange),
                           (centers[1], NSWorkspace.didWakeNotification)] {
      let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.reload() }
      }
      observers.append((center, token))
    }
    reload()
  }

  /// Coming back to the window: fresh numbers, unless a load is already
  /// on its way (as when the window has just opened).
  func windowBecameKey() {
    guard open, !refresh.running else { return }
    reload()
  }

  func windowClosed() {
    windowOpen = false
    if !menuOpen { endObserving() }
  }

  private func endObserving() {
    open = false
    refresh.invalidate()
    debounce?.invalidate()
    debounce = nil
    stopWatching()
    for (center, token) in observers {
      center.removeObserver(token)
    }
    observers = []
    celebrating = nil
  }

  // MARK: - Loading

  func reload() {
    guard !fixture, open, let generation = refresh.request() else { return }
    load(generation)
  }

  private func load(_ generation: Int) {
    let source = self.source
    let url = Self.ledgerURL
    queue.async { [weak self] in
      let wpm = UsageReportBuilder.typingWPM(source().typingWPM)
      // The ledger as it was before the read: a write after this point is
      // seen as a change once the watcher is up.
      let before = FileSignature(path: url.path)
      let result = Result { try UsageReportBuilder.report(url: url, today: CivilDate(Date()), typingWPM: wpm) }
      // Menus track in their own run loop mode, without draining the main queue.
      RunLoop.main.perform(inModes: [.common]) { [weak self] in
        MainActor.assumeIsolated {
          self?.finished(result, generation: generation, ledger: url.path, before: before)
        }
      }
      CFRunLoopWakeUp(CFRunLoopGetMain())
    }
  }

  private func finished(_ result: Result<UsageReport, Error>, generation: Int, ledger: String,
                        before: FileSignature?) {
    let (show, again) = refresh.finished(generation: generation)
    if show {
      switch result {
      case .success(let report):
        let calendar = Calendar.current
        let stats = UsageStats(report: report, today: CivilDate(Date()), firstWeekday: calendar.firstWeekday)
        Log.write("stats: refreshed (daily \(report.daily?.status ?? "absent"), \(report.daily?.days.count ?? 0) days)")
        noteMilestone(words: stats.lifetime.words)
        self.stats = stats
        updatedAt = Date()
        refreshFailed = false
      case .failure(let error):
        Log.write("stats: refresh failed: \(error.localizedDescription)")
        refreshFailed = true
      }
      watch(ledger, baseline: before)
    }
    if let again {
      load(again)
    }
  }

  private func noteMilestone(words: Int) {
    let defaults = AppRuntimePaths.defaults
    let seen = defaults.object(forKey: Self.milestoneKey) as? Int
    if let crossed = UsageStats.milestoneCrossed(words: words, lastSeen: seen) {
      celebrating = crossed
    }
    // A milestone passed before the first look is progress, not news.
    defaults.set(UsageStats.milestone(words: words).previous, forKey: Self.milestoneKey)
  }

  // MARK: - Ledger watcher

  /// The app's own ledger, in its folder.
  nonisolated private static var ledgerURL: URL { AppRuntimePaths.support.appendingPathComponent("usage.json") }

  /// Watches the ledger's directory: the CLI replaces the file atomically, so
  /// the file itself is a new inode after each write.
  private func watch(_ path: String, baseline: FileSignature?) {
    guard open, path != watchedPath else { return }
    stopWatching()
    let directory = (path as NSString).deletingLastPathComponent
    let fd = Darwin.open(directory, O_EVTONLY)
    guard fd >= 0 else {
      Log.write("stats: cannot watch \(directory) (errno \(errno)); refresh with the button")
      return
    }
    let generation = watchGeneration
    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend, .attrib, .link], queue: queue)
    source.setEventHandler { [weak self] in
      RunLoop.main.perform(inModes: [.common]) { [weak self] in
        MainActor.assumeIsolated {
          // A canceled watcher can already have an event queued for delivery.
          guard let self, self.watchGeneration == generation else { return }
          self.ledgerEvent()
        }
      }
      CFRunLoopWakeUp(CFRunLoopGetMain())
    }
    source.setCancelHandler { close(fd) }
    watcher = source
    watchedPath = path
    ledgerSignature = baseline
    source.resume()
    // A write that landed after the read, before the watcher was up.
    ledgerEvent()
  }

  private func stopWatching() {
    watchGeneration &+= 1
    watcher?.cancel()
    watcher = nil
    watchedPath = nil
    ledgerSignature = nil
  }

  private func ledgerEvent() {
    guard open, let path = watchedPath else { return }
    let signature = FileSignature(path: path)
    // Other files in the directory change too (history, cache).
    guard signature != ledgerSignature else { return }
    ledgerSignature = signature
    let delay = refresh.delayForChange(at: ProcessInfo.processInfo.systemUptime)
    debounce?.invalidate()
    let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.debounce = nil
        self?.reload()
      }
    }
    debounce = timer
    RunLoop.main.add(timer, forMode: .common)
  }
}

/// Enough of `stat` to tell that a file changed.
struct FileSignature: Equatable, Sendable {
  let inode: UInt64
  let size: Int64
  let modified: timespec

  init?(path: String) {
    var info = stat()
    guard stat(path, &info) == 0 else { return nil }
    inode = UInt64(info.st_ino)
    size = Int64(info.st_size)
    modified = info.st_mtimespec
  }

  static func == (lhs: FileSignature, rhs: FileSignature) -> Bool {
    lhs.inode == rhs.inode && lhs.size == rhs.size
      && lhs.modified.tv_sec == rhs.modified.tv_sec && lhs.modified.tv_nsec == rhs.modified.tv_nsec
  }
}
