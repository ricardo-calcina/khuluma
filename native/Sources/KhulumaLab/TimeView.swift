import SwiftUI

/// The original reading stays in the editor throughout this check.
struct TimeView: View {
  @ObservedObject var lab: LabSession

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Time after Stop").font(.headline)
        Spacer()
        Text(lab.draft?.model.name ?? "").font(.callout).foregroundStyle(.secondary)
      }
      if let result = lab.replay {
        Text(LabSession.time(result.afterStopMs))
          .font(.system(size: 32, weight: .semibold, design: .rounded)).monospacedDigit()
        VStack(alignment: .leading, spacing: 6) {
          row("Preview passes", String(result.previewPasses))
          row("Total preview work", LabSession.time(result.previewWorkMs))
          row("Wait for unfinished work", LabSession.time(result.queuedMs))
          row("Final pass and cleanup", LabSession.time(result.afterStopMs - result.queuedMs))
        }
        Divider()
        Label(result.matches ? "Matches the unedited prompt" : "Different wording on replay",
              systemImage: result.matches ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
          .foregroundStyle(result.matches ? Color.primary : LabPalette.accent)
        Text("This estimates the wait with the model ready. Edits, voice notes, paste and send are excluded.")
          .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      } else if lab.phase == .measuring {
        if lab.preparing != nil {
          ProgressView().controlSize(.small)
          Text("Preparing the model…")
        } else {
          ProgressView(value: lab.replayProgress)
          Text("Simulating the recording locally. Your prompt stays as it is.")
            .fixedSize(horizontal: false, vertical: true)
        }
      } else {
        Text("Timing was interrupted. Your prompt is unchanged.")
      }
      HStack {
        Spacer()
        if lab.phase == .measuring {
          Button("Cancel", role: .cancel) { lab.showTiming = false }
        } else {
          Button("Run again") { lab.measure() }
          Button("Done") { lab.showTiming = false }.buttonStyle(.borderedProminent)
        }
      }
    }
    .padding(20).frame(width: 344, alignment: .leading)
    .onDisappear { lab.cancelMeasurement() }
  }

  private func row(_ title: String, _ value: String) -> some View {
    HStack {
      Text(title).foregroundStyle(.secondary)
      Spacer()
      Text(value).monospacedDigit()
    }
  }
}
