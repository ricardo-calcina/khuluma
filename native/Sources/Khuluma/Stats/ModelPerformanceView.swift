import KhulumaCore
import SwiftUI

struct ModelPerformanceView: View {
  let data: HistoryInsights
  let height: CGFloat
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private final class Selection: ObservableObject {
    @Published var transcription = false
  }
  @StateObject private var selection = Selection()
  private var transcription: Bool { selection.transcription }

  var body: some View {
    let rows = transcription ? data.transcription : data.delivery
    let summary = transcription
      ? "Transcribing after stop · Live can start earlier"
      : "Stop to delivery includes cleanup and paste"
    ChartSlot(height: height, summary: summary) {
      KhulumaSegments(label: "Timing", options: [(false, "Stop to delivery"), (true, "Transcription")],
                      selection: $selection.transcription, size: .small, compact: true)
    } plot: {
      if rows.isEmpty {
        Text("No original dictations with these timings in recent History.")
          .font(.callout).foregroundStyle(.secondary)
      } else {
        let peak = max(1, rows.map(\.medianMs).max() ?? 1)
        let available = height - ChartSlotMetrics.chrome
        let rowHeight = min(44, max(22, available / CGFloat(rows.count + 1)))
        VStack(spacing: 0) {
          HStack(spacing: 10) {
            Ink.label("Model").frame(width: 148, alignment: .leading)
            Spacer(minLength: 0)
            Ink.label("Takes").frame(width: 44, alignment: .trailing)
            Ink.label("Recording").frame(width: 76, alignment: .trailing).help("Median recording length")
            Ink.label("Median").frame(width: 68, alignment: .trailing)
            Ink.label("P95").frame(width: 68, alignment: .trailing)
              .help("95% of takes finished within this time.")
          }
          .frame(height: rowHeight)
          ForEach(rows) { row in
            let recording = duration(row.medianRecordingMs)
            let median = duration(row.medianMs)
            let tail = row.p95Ms.map { duration(Double($0)) }
            ChartRow(name: row.id, fraction: CGFloat(row.medianMs / peak), trackHeight: 8) {
              Text(row.takes.formatted()).frame(width: 44, alignment: .trailing)
              Text(recording).foregroundStyle(.secondary).frame(width: 76, alignment: .trailing)
              Text(median).fontWeight(.semibold).frame(width: 68, alignment: .trailing)
              Text(tail ?? "–").frame(width: 68, alignment: .trailing)
            }
            .frame(height: rowHeight)
            .minimumScaleFactor(0.8)
            .accessibilityLabel("\(row.id), \(row.takes) takes, median recording \(recording), median wait \(median), 95th percentile \(tail ?? "unavailable")")
          }
        }
      }
    } footer: {
      Text("Median wait · Original takes only · Recording shows the median length · P95 needs 20 takes")
    }
    .animation(ChartMotion.animation(reduceMotion), value: transcription)
  }

  private func duration(_ ms: Double) -> String {
    if ms.rounded() < 1000 { return "\(ms.rounded().formatted()) ms" }
    return "\((ms / 1000).formatted(.number.precision(.fractionLength(2)))) s"
  }
}
