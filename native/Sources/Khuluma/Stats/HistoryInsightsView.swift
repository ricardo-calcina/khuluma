import KhulumaCore
import SwiftUI

/// Recent History can cover a different period from the ledger charts.
struct HistoryInsightsView: View {
  let updatedAt: Date?
  let performance: Bool
  /// The shared chart slot. Hours fills it unless the app list needs the room.
  let chartHeight: CGFloat
  @StateObject private var model: HistoryInsightsModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// One curve for every change of this chart's layout, so the bars, the
  /// app list and the sections below it move together.
  private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.38) }

  init(updatedAt: Date?, fixture: Bool, chartHeight: CGFloat, performance: Bool = false,
       previewApps: Bool = false) {
    self.updatedAt = updatedAt
    self.performance = performance
    self.chartHeight = chartHeight
    _model = StateObject(wrappedValue: HistoryInsightsModel(fixture: fixture, previewApps: previewApps))
  }

  private struct Request: Equatable {
    let updatedAt: Date?
    let includeApps: Bool
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if performance {
        if let data = model.data, data.count > 0 {
          ModelPerformanceView(data: data)
        } else {
          Text(model.message).font(.callout).foregroundStyle(.secondary)
        }
      } else {
        activity
      }
    }
    .task(id: Request(updatedAt: updatedAt, includeApps: model.showApps)) {
      await model.reload(animation: motion)
    }
  }

  private var activity: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Time of day").font(.headline)
        Spacer()
        Toggle("Show apps", isOn: Binding(get: { model.showApps }, set: { on in
          withAnimation(motion) { model.setShowApps(on) }
        }))
          .toggleStyle(.switch).controlSize(.small).tint(Ember.accent)
          .help("Show destination names from recent History here. No separate app log is kept.")
      }
      if let data = model.data, let first = data.first, let last = data.last {
        Text(coverage(data.count, first: first, last: last))
          .font(.caption).foregroundStyle(.secondary)
          .help("Local time when entries were saved. Uses up to the latest \(HistoryInsights.fileLimit) History files, excluding failed pastes.")
        hours(data.hours)
        if model.showApps, !data.apps.isEmpty {
          destinations(data).transition(.opacity)
        }
      } else {
        Text(model.message).font(.callout).foregroundStyle(.secondary)
      }
    }
    // The bars take whatever the slot has left after the app list. A list
    // too long for the slot grows it once the bars reach their minimum.
    .frame(minHeight: model.data?.first == nil ? nil : chartHeight,
           idealHeight: model.data?.first == nil ? nil : chartHeight, alignment: .top)
    .fixedSize(horizontal: false, vertical: true)
  }

  private func coverage(_ count: Int, first: Date, last: Date) -> String {
    let start = first.formatted(date: .abbreviated, time: .omitted)
    let end = last.formatted(date: .abbreviated, time: .omitted)
    let dates = start == end ? start : "\(start) – \(end)"
    return "\(count) dictation\(count == 1 ? "" : "s") · \(dates) · Up to \(HistoryInsights.fileLimit) files"
  }

  private func hours(_ counts: [Int]) -> some View {
    let peak = max(1, counts.max() ?? 0)
    return HStack(alignment: .bottom, spacing: 4) {
      ForEach(counts.indices, id: \.self) { hour in
        let count = counts[hour]
        let label = String(format: "%02d:00", hour)
        let description = "\(label) · \(count) dictation\(count == 1 ? "" : "s")"
        VStack(spacing: 4) {
          let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
          GeometryReader { proxy in
            ZStack(alignment: .bottom) {
              shape.fill(Ink.track).frame(height: 3)
              if count > 0 {
                shape.fill(Ember.vertical)
                  .frame(height: max(4, proxy.size.height * CGFloat(count) / CGFloat(peak)))
              }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
          }
          .frame(minHeight: Self.shortestBars)
          Text(hour.isMultiple(of: 3) ? String(label.prefix(2)) : " ")
            .monospacedDigit().font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .help(description)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(description)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Dictations by hour, local time")
  }

  /// The bars never get shorter than this, however long the app list.
  private static let shortestBars: CGFloat = 48

  private func destinations(_ data: HistoryInsights) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Ink.label("By destination app")
      ForEach(data.apps.prefix(model.expanded ? data.apps.count : 4)) { app in
        let name = app.name ?? "Unknown app"
        HStack(spacing: 10) {
          Text(name).lineLimit(1).truncationMode(.tail)
            .frame(width: 148, alignment: .leading).help(name)
          GeometryReader { proxy in
            Capsule().fill(Ink.track)
              .overlay(alignment: .leading) {
                Capsule().fill(Ember.horizontal)
                  .frame(width: max(3, proxy.size.width * CGFloat(app.count) / CGFloat(data.count)))
              }
          }
          .frame(height: 6)
          Text(app.count.formatted()).monospacedDigit().frame(width: 30, alignment: .trailing)
        }
        .font(.callout)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(app.count) dictation\(app.count == 1 ? "" : "s")")
        .transition(.opacity)
      }
      if data.apps.count > 4 {
        Button(model.expanded ? "Show fewer" : "Show all \(data.apps.count) destinations") {
          withAnimation(motion) { model.expanded.toggle() }
        }
        .buttonStyle(.link).font(.caption)
      }
    }
  }
}

@MainActor
private final class HistoryInsightsModel: ObservableObject {
  private static let key = "KhulumaStatsShowApps"
  private let fixture: Bool
  @Published private(set) var data: HistoryInsights?
  @Published private(set) var showApps: Bool
  @Published private(set) var message = "Reading recent History…"
  @Published var expanded = false

  init(fixture: Bool, previewApps: Bool) {
    self.fixture = fixture
    showApps = fixture ? previewApps : AppRuntimePaths.defaults.bool(forKey: Self.key)
    if fixture { data = Self.example(includeApps: previewApps) }
  }

  func setShowApps(_ on: Bool) {
    showApps = on
    expanded = false
    if fixture {
      data = Self.example(includeApps: on)
    } else {
      AppRuntimePaths.defaults.set(on, forKey: Self.key)
      // Drop any cached app names immediately on opt-out. The hours stay,
      // so the chart doesn't blank while History is read again.
      if !on { data = data?.withoutApps }
    }
  }

  func reload(animation: Animation?) async {
    guard !fixture else { return }
    let includeApps = showApps
    let directory = AppRuntimePaths.support.appendingPathComponent("history", isDirectory: true)
    let reader = Task.detached(priority: .utility) {
      try HistoryInsights.load(directory: directory, includeApps: includeApps)
    }
    let result = await withTaskCancellationHandler(operation: { await reader.result }, onCancel: { reader.cancel() })
    guard !Task.isCancelled, includeApps == showApps else { return }
    switch result {
    case .success(let insights):
      // Only a chart already on screen animates; the first one just appears.
      withAnimation(data == nil ? nil : animation) { data = insights }
      message = "No recent dictations in History."
    case .failure:
      data = nil
      message = "Couldn’t read recent History. Refresh to try again."
    }
  }

  private static func example(includeApps: Bool) -> HistoryInsights {
    let day = CivilDate("2026-10-14")!.noon
    let counts = [0, 0, 0, 0, 0, 1, 0, 2, 4, 8, 5, 3, 1, 2, 5, 6, 9, 4, 3, 2, 1, 2, 0, 0]
    let names = ["Notes", "Safari", "Mail", "Messages"]
    var entries: [(Date, String?)] = []
    for (hour, count) in counts.enumerated() {
      let date = day.addingTimeInterval(Double(hour - 12) * 3600)
      for i in 0..<count { entries.append((date, names[i % names.count])) }
    }
    var timings: [ModelPerformance.Sample] = []
    for (name, count, base) in [("parakeet-v3", 28, 340), ("cohere", 22, 540), ("scribe-v2", 8, 1020)] {
      for i in 0..<count {
        let recording = 2500 + i * 580
        let wait = base + i * 14 + (i % 9 == 0 ? 520 : 0)
        timings.append(.init(model: name, recordingMs: recording, totalMs: recording + wait,
                             transcriptionMs: wait - 180)!)
      }
    }
    return HistoryInsights(entries: entries, includeApps: includeApps, timings: timings)
  }
}
