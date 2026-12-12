import KhulumaCore
import SwiftUI

struct ModelPerformanceView: View {
  let data: HistoryInsights
  private final class Selection: ObservableObject {
    @Published var transcription = false
  }
  @StateObject private var selection = Selection()
  private var transcription: Bool { selection.transcription }

  var body: some View {
    let rows = transcription ? data.transcription : data.delivery
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Model performance").font(.headline)
        Spacer()
        KhulumaSegments(label: "Timing", options: [(false, "Stop to delivery"), (true, "Transcription")],
                        selection: $selection.transcription, size: .small, compact: true)
      }
      if rows.isEmpty {
        Text("No original dictations with these timings in recent History.")
          .font(.callout).foregroundStyle(.secondary)
      } else {
        Text(transcription
          ? "Time spent transcribing after you stop. Live transcription can start earlier."
          : "Time from stopping to delivery, including cleanup and paste.")
          .font(.callout).foregroundStyle(.secondary)
        let peak = max(1, rows.map(\.medianMs).max() ?? 1)
        VStack(spacing: 9) {
          HStack(spacing: 10) {
            Ink.label("Model").frame(width: 120, alignment: .leading)
            Ink.label("Takes").frame(width: 44, alignment: .trailing)
            Ink.label("Recording").frame(width: 76, alignment: .trailing).help("Median recording length")
            Spacer()
            Ink.label("Median").frame(width: 68, alignment: .trailing)
            Ink.label("P95").frame(width: 68, alignment: .trailing)
              .help("95% of takes finished within this time.")
          }
          ForEach(rows) { row in
            let recording = duration(row.medianRecordingMs)
            let median = duration(row.medianMs)
            let tail = row.p95Ms.map { duration(Double($0)) }
            HStack(spacing: 10) {
              Text(row.id).lineLimit(1).frame(width: 120, alignment: .leading).help(row.id)
              Text(row.takes.formatted()).frame(width: 44, alignment: .trailing)
              Text(recording).foregroundStyle(.secondary).frame(width: 76, alignment: .trailing)
              GeometryReader { proxy in
                Capsule().fill(Ink.track)
                  .overlay(alignment: .leading) {
                    Capsule().fill(Ember.horizontal)
                      .frame(width: max(2, proxy.size.width * CGFloat(row.medianMs / peak)))
                  }
              }
              .frame(height: 6)
              Text(median).fontWeight(.semibold).frame(width: 68, alignment: .trailing)
              Text(tail ?? "–").frame(width: 68, alignment: .trailing)
            }
            .font(.callout).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(row.id), \(row.takes) takes, median recording \(recording), median wait \(median), 95th percentile \(tail ?? "unavailable")")
          }
        }
        .padding(12)
        .background(Surface.well, in: RoundedRectangle(cornerRadius: 10))
        Text("Recent History · Original takes only · Recording shows the median length · P95 needs 20 takes")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  private func duration(_ ms: Double) -> String {
    if ms.rounded() < 1000 { return "\(ms.rounded().formatted()) ms" }
    return "\((ms / 1000).formatted(.number.precision(.fractionLength(2)))) s"
  }
}
